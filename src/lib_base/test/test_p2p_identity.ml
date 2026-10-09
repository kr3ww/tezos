(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    P2P identities
    Invocation:   dune exec src/lib_base/test/main.exe -- --file test_p2p_identity.ml
    Subject:      Persistent hybrid identities and legacy migration.
*)

module Identity_file = Tezos_base_p2p_identity_file.Identity_file
module Crypto_box = Tezos_crypto.Crypto_box

let register title test =
  Test.register
    ~__FILE__
    ~title:("p2p identity: " ^ title)
    ~tags:["p2p"; "identity"]
    (fun () ->
      let open Lwt.Syntax in
      let* result =
        test (Filename.concat (Tezt.Temp.dir "identity") "identity.json")
      in
      match result with
      | Ok () -> Lwt.return_unit
      | Error trace -> Test.fail "%a" Error_monad.pp_print_trace trace)

let check_data_dir ~data_dir:_ = Lwt.return_ok ()

let contents file = Lwt_io.with_file ~mode:Lwt_io.Input file Lwt_io.read

let overwrite file text =
  Lwt_io.with_file ~mode:Lwt_io.Output file (fun channel ->
      Lwt_io.write channel text)

let same_id expected actual =
  Check.is_true
    (P2p_peer.Id.equal expected actual)
    ~error_msg:"Persistent peer identity changed"

let rejected = function
  | Error _ -> ()
  | Ok _ -> Test.fail "Invalid identity was accepted"

let () =
  register "upgrade preserves legacy file and persists hybrid keys" (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let legacy =
        {
          (P2p_identity.generate_with_pow_target_0 ()) with
          authentication = None;
        }
      in
      let* () = Identity_file.write ~check_data_dir file legacy in
      let*! before = contents file in
      let* upgraded =
        Identity_file.init ~check_data_dir ~identity_file:file ~expected_pow:0.
      in
      let*! after = contents file in
      Check.(before = after)
        Check.string
        ~error_msg:"Legacy identity file changed: %L <> %R" ;
      same_id legacy.peer_id upgraded.peer_id ;
      Check.is_false
        (P2p_peer.Id.equal
           legacy.peer_id
           (P2p_identity.authenticated_peer_id upgraded))
        ~error_msg:"Hybrid identity does not commit to the additional key" ;
      let*! stat = Lwt_unix.stat (file ^ ".pq") in
      Check.(stat.Unix.st_perm = 0o600)
        Check.int
        ~error_msg:"Authentication key permissions: %L instead of %R" ;
      let* reloaded = Identity_file.read ~expected_pow:0. file in
      let* restarted =
        Identity_file.init ~check_data_dir ~identity_file:file ~expected_pow:0.
      in
      same_id
        (P2p_identity.authenticated_peer_id upgraded)
        (P2p_identity.authenticated_peer_id reloaded) ;
      same_id
        (P2p_identity.authenticated_peer_id upgraded)
        (P2p_identity.authenticated_peer_id restarted) ;
      return_unit) ;
  register "reject corrupt authentication file without replacement" (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let identity = P2p_identity.generate_with_pow_target_0 () in
      let* () = Identity_file.write ~check_data_dir file identity in
      let*! () = overwrite (file ^ ".pq") "{}" in
      let*! result =
        Identity_file.init ~check_data_dir ~identity_file:file ~expected_pow:0.
      in
      rejected result ;
      let*! text = contents (file ^ ".pq") in
      Check.(text = "{}")
        Check.string
        ~error_msg:"Corrupt file was replaced: %L <> %R" ;
      return_unit) ;
  register
    "reject authentication file belonging to another identity"
    (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let other = file ^ ".other" in
      let* () =
        Identity_file.write
          ~check_data_dir
          file
          (P2p_identity.generate_with_pow_target_0 ())
      in
      let* () =
        Identity_file.write
          ~check_data_dir
          other
          (P2p_identity.generate_with_pow_target_0 ())
      in
      let*! text = contents (other ^ ".pq") in
      let*! () = overwrite (file ^ ".pq") text in
      let*! result = Identity_file.read file in
      rejected result ;
      return_unit) ;
  register "refuse to overwrite persistent authentication keys" (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let* () =
        Identity_file.write
          ~check_data_dir
          file
          (P2p_identity.generate_with_pow_target_0 ())
      in
      let*! before = contents (file ^ ".pq") in
      let*! result =
        Identity_file.write
          ~check_data_dir
          file
          (P2p_identity.generate_with_pow_target_0 ())
      in
      rejected result ;
      let*! after = contents (file ^ ".pq") in
      Check.(before = after)
        Check.string
        ~error_msg:"Secret file overwritten: %L <> %R" ;
      return_unit) ;
  register "refuse to replace orphaned authentication keys" (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let* () =
        Identity_file.write
          ~check_data_dir
          file
          (P2p_identity.generate_with_pow_target_0 ())
      in
      let*! before = contents (file ^ ".pq") in
      let*! () = Lwt_unix.unlink file in
      let*! result =
        Identity_file.write
          ~check_data_dir
          file
          (P2p_identity.generate_with_pow_target_0 ())
      in
      rejected result ;
      let*! after = contents (file ^ ".pq") in
      Check.(before = after)
        Check.string
        ~error_msg:"Orphaned secret file overwritten: %L <> %R" ;
      Check.(Array.length (Sys.readdir (Filename.dirname file)) = 2)
        Check.int
        ~error_msg:"Temporary identity file was not removed: %L entries" ;
      return_unit) ;
  register "check hybrid proof of work on reload" (fun file ->
      let open Error_monad.Lwt_result_syntax in
      let target = Crypto_box.make_pow_target 8. in
      let*! identity = P2p_identity.generate target in
      let* () = Identity_file.write ~check_data_dir file identity in
      let* _ = Identity_file.read ~expected_pow:8. file in
      let*? auth =
        Option.to_result
          ~none:[Error_monad.Exn (Failure "Missing authentication")]
          identity.authentication
      in
      let context = P2p_identity.Authentication.context auth.public_key in
      let rec invalid_stamp nonce =
        if
          Crypto_box.check_proof_of_work
            ~context
            identity.public_key
            nonce
            target
        then invalid_stamp (Crypto_box.increment_nonce nonce)
        else nonce
      in
      let auth =
        {auth with proof_of_work_stamp = invalid_stamp Crypto_box.zero_nonce}
      in
      let json =
        Data_encoding.Json.construct
          Data_encoding.(
            obj3
              (req "legacy_peer_id" P2p_peer.Id.encoding)
              (req "peer_id" P2p_peer.Id.encoding)
              (req "authentication" P2p_identity.Authentication.encoding))
          (identity.peer_id, P2p_identity.authenticated_peer_id identity, auth)
      in
      let*! () = overwrite (file ^ ".pq") (Data_encoding.Json.to_string json) in
      let*! result = Identity_file.read ~expected_pow:8. file in
      rejected result ;
      return_unit)
