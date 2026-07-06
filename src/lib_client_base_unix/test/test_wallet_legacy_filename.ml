(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Client base unix wallet
    Invocation:   dune exec src/lib_client_base_unix/test/main.exe \
                  -- --file test_wallet_legacy_filename.ml
    Subject:      The implicit-account alias file was renamed from
                  [public_key_hashs] to [implicit_account_reprs]. Check that a
                  wallet still stored under the legacy filename is loaded, and
                  that writing to it migrates it to the current filename.
*)

open Tezos_stdlib_unix
open Tezos_client_base
open Tezos_client_base_unix

let legacy_filename = "public_key_hashs"

let current_filename = "implicit_account_reprs"

let testable_pkh =
  Alcotest.testable
    Tezos_crypto.Signature.Public_key_hash.pp
    Tezos_crypto.Signature.Public_key_hash.equal

let pkh_of_b58 s =
  WithExceptions.Option.get ~loc:__LOC__
  @@ Tezos_crypto.Signature.Public_key_hash.of_b58check_opt s

(* bootstrap1 and bootstrap2 public key hashes. *)
let pkh1 = pkh_of_b58 "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx"

let pkh2 = pkh_of_b58 "tz1gjaF81ZRRvdzjobyfVNsAeSC6PScjfQwN"

(* Create, in [base_dir], an implicit-account file under the legacy name
   [public_key_hashs] holding [entries]. The file is produced by a throwaway
   wallet so that its on-disk format matches exactly what the client writes,
   then relocated to the legacy filename. *)
let make_legacy_wallet base_dir entries =
  let open Lwt_result_syntax in
  Lwt_utils_unix.with_tempdir "test_wallet_seed" (fun seed_dir ->
      let seed_wallet =
        new Client_context_unix.unix_wallet
          ~base_dir:seed_dir
          ~password_filename:None
      in
      let* () = Client_keys.Public_key_hash.add_many seed_wallet entries in
      let* json =
        Lwt_utils_unix.Json.read_file
          (Filename.concat seed_dir current_filename)
      in
      Lwt_utils_unix.Json.write_file
        (Filename.concat base_dir legacy_filename)
        json)

let test_loads_legacy_filename =
  Tztest.tztest
    "a wallet stored under the legacy [public_key_hashs] filename is loaded"
    `Quick
    (fun () ->
      let open Lwt_result_syntax in
      Lwt_utils_unix.with_tempdir "test_wallet_legacy" (fun base_dir ->
          let* () = make_legacy_wallet base_dir [("alice", pkh1)] in
          let wallet =
            new Client_context_unix.unix_wallet
              ~base_dir
              ~password_filename:None
          in
          let* found = Client_keys.Public_key_hash.find_opt wallet "alice" in
          Alcotest.(check (option testable_pkh))
            "alice resolves to the expected pkh via the legacy file"
            (Some pkh1)
            found ;
          return_unit))

let test_write_migrates_to_current_filename =
  Tztest.tztest
    "writing to a legacy wallet migrates it to the [implicit_account_reprs] \
     filename"
    `Quick
    (fun () ->
      let open Lwt_result_syntax in
      Lwt_utils_unix.with_tempdir "test_wallet_legacy" (fun base_dir ->
          let* () = make_legacy_wallet base_dir [("alice", pkh1)] in
          let wallet =
            new Client_context_unix.unix_wallet
              ~base_dir
              ~password_filename:None
          in
          let* () =
            Client_keys.Public_key_hash.add ~force:true wallet "bob" pkh2
          in
          Alcotest.(check bool)
            "the current filename is created on write"
            true
            (Sys.file_exists (Filename.concat base_dir current_filename)) ;
          let* aliases = Client_keys.Public_key_hash.load wallet in
          let names = List.map fst aliases in
          Alcotest.(check bool)
            "alice is preserved after migration"
            true
            (List.exists (String.equal "alice") names) ;
          Alcotest.(check bool)
            "bob is present after migration"
            true
            (List.exists (String.equal "bob") names) ;
          return_unit))

let () =
  Alcotest_lwt.run
    ~__FILE__
    "tezos-client-base-unix"
    [
      ( "wallet_legacy_filename",
        [test_loads_legacy_filename; test_write_migrates_to_current_filename] );
    ]
  |> Lwt_main.run
