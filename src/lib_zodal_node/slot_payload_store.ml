(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type t = {root_dir : string}

type error += Cannot_prune_slot_payload of {path : string; msg : string}

let () =
  register_error_kind
    `Permanent
    ~id:"zodal_node.slot_payload_store.cannot_prune"
    ~title:"Cannot prune a ZODA slot payload"
    ~description:"A slot payload file could not be removed during store GC."
    ~pp:(fun ppf (path, msg) ->
      Format.fprintf ppf "Cannot prune slot payload %s: %s." path msg)
    Data_encoding.(obj2 (req "path" string) (req "msg" string))
    (function
      | Cannot_prune_slot_payload {path; msg} -> Some (path, msg) | _ -> None)
    (fun (path, msg) -> Cannot_prune_slot_payload {path; msg})

(* One flat file per slot, named [{published_level}_{slot_index}] (mirrors the
   line store's slot-dir naming, so {!gc} recovers the level the same way). *)
let slot_path t ~published_level ~slot_index =
  Filename.concat
    t.root_dir
    (Format.asprintf "%ld_%d" published_level slot_index)

let init ~root_dir =
  let open Lwt_result_syntax in
  let*! () = Lwt_utils_unix.create_dir root_dir in
  return {root_dir}

let root_dir t = t.root_dir

let save t ~published_level ~slot_index (slot : Cryptobox.slot) =
  let open Lwt_result_syntax in
  let path = slot_path t ~published_level ~slot_index in
  (* Write through a temporary file in the same directory then rename, so a
     concurrent reader never sees a half-written payload. *)
  let*! res =
    Lwt_utils_unix.with_atomic_open_out path ~temp_dir:t.root_dir (fun fd ->
        Lwt_utils_unix.write_bytes fd slot)
  in
  match res with
  | Ok () -> return_unit
  | Error io_error -> Lwt.return (Lwt_utils_unix.tzfail_of_io_error io_error)

let find t ~published_level ~slot_index =
  let open Lwt_result_syntax in
  let path = slot_path t ~published_level ~slot_index in
  if not (Sys.file_exists path) then return_none
  else
    let*! content = Lwt_utils_unix.read_file path in
    return_some (Bytes.of_string content)

(* Recover the published level a payload file name encodes. Names are
   [{published_level}_{slot_index}] (see [slot_path]); an entry that does not
   parse (e.g. a stray temp file from an atomic write) is ignored by [gc]. *)
let level_of_name name =
  match String.split_on_char '_' name with
  | level :: _ -> Int32.of_string_opt level
  | [] -> None

let gc t ~below_level =
  let open Lwt_syntax in
  if not (Sys.file_exists t.root_dir && Sys.is_directory t.root_dir) then
    Lwt_result_syntax.return (0, [])
  else
    (* Non-raising like [Store.gc]: a failed [unlink] (e.g. a concurrent write) is
       reported as a [tztrace] and retried next head, not raised into the head
       loop. The [slot_payload_retention] floor makes such a race practically
       impossible; this keeps it non-fatal if it ever happens. *)
    let rec loop removed failures = function
      | [] -> Lwt_result_syntax.return (removed, List.rev failures)
      | name :: rest -> (
          match level_of_name name with
          | Some level when Compare.Int32.(level < below_level) ->
              let path = Filename.concat t.root_dir name in
              Lwt.catch
                (fun () ->
                  let* () = Lwt_unix.unlink path in
                  loop (removed + 1) failures rest)
                (fun exn ->
                  let failure =
                    TzTrace.make
                      (Cannot_prune_slot_payload
                         {path; msg = Printexc.to_string exn})
                  in
                  loop removed (failure :: failures) rest)
          | Some _ | None -> loop removed failures rest)
    in
    loop 0 [] (Array.to_list (Sys.readdir t.root_dir))
