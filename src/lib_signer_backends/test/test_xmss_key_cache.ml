(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Signer backends
    Invocation:   dune exec src/lib_signer_backends/test/main.exe -- --file test_xmss_key_cache.ml
    Subject:      The on-disk cache of reconstructed XMSS secret keys.
*)

open Error_monad
open Tezos_crypto

(* Small enough that the rebuild this test does several times stays quick; the
   cache's behaviour does not depend on the range. *)
let slot_end = 255l

let fresh_key ?(seed = Bytes.make 32 '\042') () =
  let _pkh, _pk, sk =
    Signature.Xmss.generate_key ~seed ~slot_start:0l ~slot_end ()
  in
  sk

let parts sk =
  match
    Signature.Xmss.Secret_key.parts_of_bytes_opt
      (Data_encoding.Binary.to_bytes_exn Signature.Xmss.Secret_key.encoding sk)
  with
  | Some parts -> parts
  | None -> Test.fail "a freshly generated key must split into its two halves"

let with_cache_dir f =
  let dir = Filename.temp_file "xmss_cache_test" "" in
  Sys.remove dir ;
  Unix.mkdir dir 0o700 ;
  Xmss_key_cache.set_directory dir ;
  Fun.protect
    ~finally:(fun () ->
      Xmss_key_cache.disable () ;
      (* Remove the cached files, which are secret key material; the empty
         directories are left in place. *)
      let cache = Filename.concat dir "xmss_keys" in
      if Sys.file_exists cache then
        Array.iter
          (fun f -> Sys.remove (Filename.concat cache f))
          (Sys.readdir cache))
    (fun () -> f dir)

let signs_the_same expected sk =
  let message = Bytes.of_string "a message to sign" in
  Bytes.equal
    (Signature.Xmss.sign ~slot:0l expected message)
    (Signature.Xmss.sign ~slot:0l sk message)

(* A hit must return a key indistinguishable from the rebuilt one, and it must
   come from the cache rather than from a rebuild the test cannot see: the
   reconstruct callback counts its own calls. *)
let test_hit_avoids_the_rebuild () =
  with_cache_dir @@ fun _dir ->
  let key = fresh_key () in
  let compact, expected_public_key = parts key in
  let rebuilds = ref 0 in
  let reconstruct () =
    incr rebuilds ;
    Lwt_result.return key
  in
  let open Lwt_result_syntax in
  let* first =
    Xmss_key_cache.load_xmss ~compact ~expected_public_key ~reconstruct
  in
  Check.((!rebuilds = 1) int ~__LOC__ ~error_msg:"first load must rebuild: %L") ;
  let* second =
    Xmss_key_cache.load_xmss ~compact ~expected_public_key ~reconstruct
  in
  Check.(
    (!rebuilds = 1) int ~__LOC__ ~error_msg:"second load must not rebuild: %L") ;
  Check.(
    (signs_the_same first second = true)
      bool
      ~__LOC__
      ~error_msg:"the cached key must sign exactly as the rebuilt one") ;
  return_unit

(* Another key's cache entry must not satisfy this one: the key is rebuilt
   instead. Cache files are named after a hash of the key, so the other key's
   blob lives under a different name and is never even read here; this checks
   that naming, not the content checks of [of_expanded_bytes], which a blob
   copied onto this key's file name would exercise. *)
let test_foreign_blob_is_refused () =
  with_cache_dir @@ fun _dir ->
  let open Lwt_result_syntax in
  let mine = fresh_key () in
  let theirs = fresh_key ~seed:(Bytes.make 32 '\007') () in
  let my_compact, my_pk = parts mine in
  let their_compact, their_pk = parts theirs in
  (* Fill the cache for the other key. *)
  let* _ =
    Xmss_key_cache.load_xmss
      ~compact:their_compact
      ~expected_public_key:their_pk
      ~reconstruct:(fun () -> Lwt_result.return theirs)
  in
  (* Ask for mine: their entry must not satisfy it. *)
  let rebuilds = ref 0 in
  let* loaded =
    Xmss_key_cache.load_xmss
      ~compact:my_compact
      ~expected_public_key:my_pk
      ~reconstruct:(fun () ->
        incr rebuilds ;
        Lwt_result.return mine)
  in
  Check.(
    (!rebuilds = 1)
      int
      ~__LOC__
      ~error_msg:"a foreign cache entry must not satisfy another key: %L") ;
  Check.(
    (signs_the_same mine loaded = true)
      bool
      ~__LOC__
      ~error_msg:"the rebuilt key must be this key, not the cached one") ;
  return_unit

(* A corrupted blob must be refused for the same reason, and cost only a
   rebuild. *)
let test_corrupted_blob_is_refused () =
  with_cache_dir @@ fun dir ->
  let open Lwt_result_syntax in
  let key = fresh_key () in
  let compact, expected_public_key = parts key in
  let* _ =
    Xmss_key_cache.load_xmss
      ~compact
      ~expected_public_key
      ~reconstruct:(fun () -> Lwt_result.return key)
  in
  let cache = Filename.concat dir "xmss_keys" in
  Array.iter
    (fun f ->
      let path = Filename.concat cache f in
      let oc = open_out_bin path in
      output_string oc "not an expanded XMSS secret key" ;
      close_out oc)
    (Sys.readdir cache) ;
  let rebuilds = ref 0 in
  let* loaded =
    Xmss_key_cache.load_xmss
      ~compact
      ~expected_public_key
      ~reconstruct:(fun () ->
        incr rebuilds ;
        Lwt_result.return key)
  in
  Check.(
    (!rebuilds = 1)
      int
      ~__LOC__
      ~error_msg:"a corrupted cache entry must be refused: %L") ;
  Check.(
    (signs_the_same key loaded = true)
      bool
      ~__LOC__
      ~error_msg:"the rebuilt key must still be the right one") ;
  return_unit

(* A blob that still parses and still carries the right root, but whose tree
   was altered below it, must be refused too: the public-key check alone only
   covers the root, and signing with such a tree fails at every slot. *)
let test_tampered_tree_is_refused () =
  with_cache_dir @@ fun dir ->
  let open Lwt_result_syntax in
  let key = fresh_key () in
  let compact, expected_public_key = parts key in
  let* _ =
    Xmss_key_cache.load_xmss
      ~compact
      ~expected_public_key
      ~reconstruct:(fun () -> Lwt_result.return key)
  in
  let cache = Filename.concat dir "xmss_keys" in
  Array.iter
    (fun f ->
      let path = Filename.concat cache f in
      let ic = open_in_bin path in
      let blob =
        Bytes.of_string (really_input_string ic (in_channel_length ic))
      in
      close_in ic ;
      (* The middle of the blob is inside the tree layers, well away from the
         root, which is serialised last. *)
      let i = Bytes.length blob / 2 in
      Bytes.set_uint8 blob i (Bytes.get_uint8 blob i lxor 0x01) ;
      let oc = open_out_bin path in
      output_bytes oc blob ;
      close_out oc)
    (Sys.readdir cache) ;
  let rebuilds = ref 0 in
  let* loaded =
    Xmss_key_cache.load_xmss
      ~compact
      ~expected_public_key
      ~reconstruct:(fun () ->
        incr rebuilds ;
        Lwt_result.return key)
  in
  Check.(
    (!rebuilds = 1)
      int
      ~__LOC__
      ~error_msg:"a cache entry with a tampered tree must be refused: %L") ;
  Check.(
    (signs_the_same key loaded = true)
      bool
      ~__LOC__
      ~error_msg:"the rebuilt key must still be the right one") ;
  return_unit

(* With no directory set the cache is off, which is what a process that never
   configured one should get. *)
let test_disabled_always_rebuilds () =
  Xmss_key_cache.disable () ;
  let open Lwt_result_syntax in
  let key = fresh_key () in
  let compact, expected_public_key = parts key in
  let rebuilds = ref 0 in
  let load () =
    Xmss_key_cache.load_xmss
      ~compact
      ~expected_public_key
      ~reconstruct:(fun () ->
        incr rebuilds ;
        Lwt_result.return key)
  in
  let* _ = load () in
  let* _ = load () in
  Check.(
    (!rebuilds = 2)
      int
      ~__LOC__
      ~error_msg:"a disabled cache must rebuild every time: %L") ;
  return_unit

let wrap (name, f) =
  Alcotest_lwt.test_case name `Quick (fun _sw () ->
      let open Lwt_syntax in
      let* r = f () in
      match r with
      | Ok () -> Lwt.return_unit
      | Error e -> Test.fail "%a" Error_monad.pp_print_trace e)

let tests =
  List.map
    wrap
    [
      ("cache hit avoids the rebuild", test_hit_avoids_the_rebuild);
      ("a foreign blob is refused", test_foreign_blob_is_refused);
      ("a corrupted blob is refused", test_corrupted_blob_is_refused);
      ("a tampered tree is refused", test_tampered_tree_is_refused);
      ("a disabled cache always rebuilds", test_disabled_always_rebuilds);
    ]

let () =
  Alcotest_lwt.run ~__FILE__ "tezos-signer-backends" [("xmss_key_cache", tests)]
  |> Lwt_main.run
