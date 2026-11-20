(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 David                                         *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component: Store
    Invocation: dune exec src/lib_store/unix/test/main.exe -- --file test_store_close.ml
    Subject: Lock descriptor ownership and merge synchronization at close.
*)

open Test_utils

let owned_lock_descriptors root =
  let canonical_root = Unix.realpath root ^ Filename.dir_sep in
  Sys.readdir "/proc/self/fd"
  |> Array.to_list
  |> List.filter_map (fun name ->
         let path = Filename.concat "/proc/self/fd" name in
         match Unix.readlink path with
         | target
           when String.starts_with ~prefix:canonical_root target
                && List.mem
                     ~equal:String.equal
                     (Filename.basename target)
                     ["lock"; "lockblock"; "stored_data_lock"] ->
             Some target
         | _ -> None
         | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None)

(** Linux-only ownership regression: count descriptors for this fresh store,
   not the process-wide descriptor total, which can include unrelated tests. *)
let test_close_releases_owned_lock_descriptors () =
  let open Lwt_result_syntax in
  Lwt_utils_unix.with_tempdir "tezos_store_close_locks_" (fun root ->
      let store_dir = Filename.concat root "store" in
      let rec roundtrip remaining =
        if remaining = 0 then return_unit
        else
          let* store =
            Store.init
              ~patch_context:dummy_patch_context
              ~store_dir
              ~data_dir:root
              ~allow_testchains:false
              genesis
          in
          let* () =
            Lwt.finalize
              (fun () ->
                Alcotest.(check bool)
                  "initialized store exposes its owned lock descriptors"
                  true
                  (List.length (owned_lock_descriptors root) >= 4) ;
                return_unit)
              (fun () -> Store.close_store store)
          in
          Alcotest.(check int)
            "normal store close releases every owned lock descriptor"
            0
            (List.length (owned_lock_descriptors root)) ;
          roundtrip (remaining - 1)
      in
      (* Exercise both initial creation and loading the same closed store. *)
      roundtrip 2)

let () =
  if Sys.file_exists "/proc/self/fd" then
    Tezt.Test.register
      ~__FILE__
      ~title:"tezos-store: normal close releases owned lock descriptors (Linux)"
      ~tags:["store"; "linux"; "fd"]
      (fun () ->
        let open Lwt_syntax in
        let* result = test_close_releases_owned_lock_descriptors () in
        match result with
        | Ok () -> Lwt.return_unit
        | Error trace ->
            Tezt.Test.fail "store close failed: %a" pp_print_trace trace)

(* POSIX record locks are process-owned. Keep this lock in a separate process
   until the parent closes its end of the socket. *)
let with_child_lockfile path f =
  let open Lwt_syntax in
  let parent, child =
    Unix.socketpair ~cloexec:true Unix.PF_UNIX Unix.SOCK_STREAM 0
  in
  match Lwt_unix.fork () with
  | 0 ->
      let status =
        try
          Unix.close parent ;
          let fd = Unix.openfile path [Unix.O_WRONLY] 0 in
          Unix.lockf fd Unix.F_TLOCK 0 ;
          let signal = Bytes.make 1 'r' in
          let (_ : int) = Unix.write child signal 0 1 in
          let (_ : int) = Unix.read child signal 0 1 in
          0
        with Unix.Unix_error _ -> 1
      in
      Unix._exit status
  | pid ->
      Unix.close child ;
      let socket = Lwt_unix.of_unix_file_descr ~blocking:false parent in
      Lwt.finalize
        (fun () ->
          let* n =
            Lwt_unix.with_timeout 10. (fun () ->
                Lwt_unix.read socket (Bytes.create 1) 0 1)
          in
          Alcotest.(check int) "child acquired the stored-data lock" 1 n ;
          f ())
        (fun () ->
          let* () = Lwt_unix.close socket in
          let* _, status = Lwt_unix.waitpid [] pid in
          match status with
          | Unix.WEXITED 0 -> Lwt.return_unit
          | _ -> Tezt.Test.fail "Stored-data lock child failed")
  | exception (Unix.Unix_error _ as exn) ->
      Unix.close parent ;
      Unix.close child ;
      Lwt.fail exn

(** Close retains its lock descriptors until the merge has persisted idle status. *)
let test_close_waits_for_merge_idle_status () =
  let open Lwt_result_syntax in
  let* () =
    if Mock_sink.is_activated () then return_unit
    else (
      Internal_event.All_sinks.register (module Mock_sink) ;
      Internal_event.All_sinks.activate (Uri.of_string "mock-log://"))
  in
  Lwt_utils_unix.with_tempdir "tezos_store_close_merge_" (fun root ->
      let* store =
        Store.init
          ~history_mode:Archive
          ~patch_context:dummy_patch_context
          ~store_dir:(Filename.concat root "store")
          ~data_dir:root
          ~allow_testchains:false
          genesis
      in
      let chain_store = Store.main_chain_store store in
      let block_store = Store.Unsafe.get_block_store chain_store in
      let chain_directory = Store.Chain.chain_dir chain_store in
      let status_file = Naming.block_store_status_file chain_directory in
      let at_finalizer, signal_finalizer = Lwt.wait () in
      let finish_finalizer, release_finalizer = Lwt.wait () in
      let resume_merge () =
        if Lwt.is_sleeping finish_finalizer then
          Lwt.wakeup_later release_finalizer (Ok ())
      in
      let close_promise = ref None in
      let merge_error = ref None in
      let rec wait_for_merge_tail () =
        let open Lwt_syntax in
        match Block_store.get_merge_status block_store with
        | Block_store.Not_running -> Lwt.return_unit
        | Running ->
            let* () = Lwt.pause () in
            wait_for_merge_tail ()
        | Merge_failed trace ->
            Tezt.Test.fail "Merge failed: %a" pp_print_trace trace
      in
      Lwt.finalize
        (fun () ->
          let* _, first = append_blocks chain_store 1 in
          (* Advancing the LPBL to one on its successor closes [0, 1]. *)
          let* _, head =
            append_blocks
              ~root:(Store.Block.descriptor first)
              ~min_lpbl:1l
              chain_store
              1
          in
          let new_head = Store.Unsafe.repr_of_block head in
          let new_head_metadata =
            Block_repr.metadata new_head
            |> WithExceptions.Option.get ~loc:__LOC__
          in
          let* () =
            Block_store.merge_stores
              block_store
              ~on_error:(fun trace ->
                merge_error := Some trace ;
                if Lwt.is_sleeping at_finalizer then
                  Lwt.wakeup_later signal_finalizer (Error trace) ;
                Lwt.return_error trace)
              ~finalizer:(fun level ->
                Lwt.wakeup_later signal_finalizer (Ok level) ;
                finish_finalizer)
              ~history_mode:Archive
              ~new_head
              ~new_head_metadata
              ~cementing_highwatermark:0l
              ~disable_context_pruning:true
          in
          let* level = Lwt_unix.with_timeout 10. (fun () -> at_finalizer) in
          Alcotest.(check int32) "merge reached level one" 1l level ;
          let lockfile =
            Naming.(file_path (stored_data_lockfile chain_directory))
          in
          let* closing =
            with_child_lockfile lockfile (fun () ->
                resume_merge () ;
                let*! () = Lwt_unix.with_timeout 10. wait_for_merge_tail in
                let* status = Stored_data.load status_file in
                let*! status = Stored_data.get status in
                Alcotest.(check bool)
                  "merge still needs to write idle status"
                  true
                  (Store_types.Block_store_status.is_merging status) ;
                let count_before_close =
                  List.length (owned_lock_descriptors root)
                in
                Alcotest.(check bool)
                  "the store holds its lock descriptors"
                  true
                  (count_before_close >= 4) ;
                Mock_sink.clear_events () ;
                let closing = Store.close_store store in
                close_promise := Some closing ;
                let*! () = Lwt.pause () in
                Alcotest.(check bool)
                  "close is pending before the lock is released"
                  true
                  (Lwt.is_sleeping closing) ;
                Alcotest.(check int)
                  "close retains the lock descriptors during the merge"
                  count_before_close
                  (List.length (owned_lock_descriptors root)) ;
                Mock_sink.assert_has_event
                  "close waits while the idle-status write is blocked"
                  ~strict:false
                  {
                    level = None;
                    section = None;
                    name = "try_waiting_for_merge_termination";
                  } ;
                return closing)
          in
          let*! () = closing in
          (match !merge_error with
          | None -> ()
          | Some trace -> Tezt.Test.fail "Merge failed: %a" pp_print_trace trace) ;
          let* status = Stored_data.load status_file in
          let*! status = Stored_data.get status in
          Alcotest.(check bool)
            "merge persisted idle status before close completed"
            true
            (Store_types.Block_store_status.is_idle status) ;
          Alcotest.(check int)
            "close released all store lock descriptors"
            0
            (List.length (owned_lock_descriptors root)) ;
          return_unit)
        (fun () ->
          let open Lwt_syntax in
          resume_merge () ;
          let* () =
            Lwt_unix.with_timeout 10. (fun () ->
                Block_store.await_merging block_store)
          in
          match !close_promise with
          | None -> Store.close_store store
          | Some closing -> closing))

let () =
  if Sys.file_exists "/proc/self/fd" then
    Tezt.Test.register
      ~__FILE__
      ~title:"tezos-store: close waits for the merge idle status (Linux)"
      ~tags:["store"; "linux"; "fd"]
      (fun () ->
        let open Lwt_syntax in
        let* result = test_close_waits_for_merge_idle_status () in
        match result with
        | Ok () -> Lwt.return_unit
        | Error trace ->
            Tezt.Test.fail "store close failed: %a" pp_print_trace trace)
