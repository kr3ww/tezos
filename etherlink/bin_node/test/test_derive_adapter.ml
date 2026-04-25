(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Bin_evm_node
    Invocation:   cd etherlink/bin_node/test/ ; \
                  dune exec ./test_derive_adapter.exe
    Subject:      Tests for the CRAC adapter deriver.
*)

open Evm_node_lib_dev

(* Write [content] to a fresh temp file and return its path. *)
let write_tmp ~suffix content =
  let path =
    Filename.temp_file
      ~temp_dir:(Filename.get_temp_dir_name ())
      "derive_"
      suffix
  in
  let oc = open_out path in
  output_string oc content ;
  close_out oc ;
  path

(* Invoke the deriver synchronously on [source] and return the raw
   [tzresult]. *)
let derive source =
  let path = write_tmp ~suffix:".tz" source in
  Lwt_main.run (Derive_adapter.generate ~endpoint:None ~target:path ())

let derive_ok source =
  match derive source with
  | Ok out -> out
  | Error _ -> Test.fail "Expected derivation to succeed but it failed"

let derive_fails source =
  match derive source with
  | Ok out ->
      Test.fail
        "Expected derivation to fail but it succeeded with output:\n%s"
        out
  | Error _ -> ()

(* Plain substring check — avoids a Str dependency. *)
let contains ~sub s =
  let sl = String.length s and subl = String.length sub in
  let rec loop i =
    if i + subl > sl then false
    else if String.sub s i subl = sub then true
    else loop (i + 1)
  in
  loop 0

let count_occurrences ~sub s =
  let sl = String.length s and subl = String.length sub in
  let rec loop i count =
    if i + subl > sl then count
    else if String.sub s i subl = sub then loop (i + subl) (count + 1)
    else loop (i + 1) count
  in
  loop 0 0

let check_contains ~msg ~sub s =
  Check.is_true
    (contains ~sub s)
    ~error_msg:(Printf.sprintf "%s: expected output to contain %S" msg sub)

let check_not_contains ~msg ~sub s =
  Check.is_false
    (contains ~sub s)
    ~error_msg:(Printf.sprintf "%s: expected output to NOT contain %S" msg sub)

(* --- Tests ---------------------------------------------------------------- *)

let set_value_target =
  "parameter (int %set_value) ; storage int ; code { CAR ; NIL operation ; \
   PAIR }"

let get_value_target =
  "parameter (contract %get_value nat) ; storage nat ; code { UNPAIR ; SWAP ; \
   DUP ; DUG 2 ; PUSH mutez 0 ; SWAP ; TRANSFER_TOKENS ; NIL operation ; SWAP \
   ; CONS ; PAIR }"

let multi_callback_target =
  "parameter (pair %quote_and_confirm (contract %quote nat) (contract %confirm \
   string)) ; storage unit ; code { CDR ; NIL operation ; PAIR }"

let fa2_balance_of_like =
  "parameter (or (pair %balance_of (list %requests (pair (address %owner) (nat \
   %token_id))) (contract %callback (list (pair (pair %request (address \
   %owner) (nat %token_id)) (nat %balance))))) (nat %mint)) ; storage unit ; \
   code { CDR ; NIL operation ; PAIR }"

(* Exercises the [list (contract T)] reconstruct branch, which emits a
   MAP over the element.  Distinct from [fa2_balance_of_like], where
   the [list] only appears *inside* the [contract T]'s type parameter
   and is therefore not visited by [gen_reconstruct]. *)
let list_of_contract_target =
  "parameter (list %foo (contract nat)) ; storage unit ; code { CDR ; NIL \
   operation ; PAIR }"

let option_callback_target =
  "parameter (option %foo (contract nat)) ; storage unit ; code { CDR ; NIL \
   operation ; PAIR }"

let big_map_target =
  "parameter (big_map %store nat string) ; storage unit ; code { CDR ; NIL \
   operation ; PAIR }"

let name_collision_target =
  "parameter (pair %foo (contract %cb nat) (contract %cb string)) ; storage \
   unit ; code { CDR ; NIL operation ; PAIR }"

(* Forwarding-only entrypoint:
   - parameter carries only the forwarding [bytes]
   - storage is a bare address
   - none of the %collect_result / %clear_pending / %evm_callback
     machinery appears
   - the %call_evm entrypoint of the gateway is not invoked *)
let test_no_callback_shape () =
  let out = derive_ok set_value_target in
  check_contains ~msg:"forwarding entrypoint" ~sub:"(bytes %set_value)" out ;
  check_contains ~msg:"bare storage" ~sub:"storage address" out ;
  check_not_contains ~msg:"no collect_result" ~sub:"%collect_result" out ;
  check_not_contains ~msg:"no clear_pending" ~sub:"%clear_pending" out ;
  check_not_contains ~msg:"no evm_callback" ~sub:"%evm_callback" out ;
  check_not_contains ~msg:"no call_evm" ~sub:"%call_evm" out

(* Single-callback entrypoint:
   - forwarding carries [bytes] (no evm_callback pair)
   - one callback entrypoint named %<ep>_callback of the right inner type
   - the callback body deposits the result via %collect_result
   - pre-pivot primitives (%clear_pending, %evm_callback, %call_evm) are
     all absent *)
let test_single_callback_shape () =
  let out = derive_ok get_value_target in
  check_contains ~msg:"forwarding entrypoint" ~sub:"(bytes %get_value)" out ;
  check_contains ~msg:"callback entrypoint" ~sub:"(nat %get_value_callback)" out ;
  check_contains ~msg:"bare storage" ~sub:"storage address" out ;
  check_contains ~msg:"collect_result" ~sub:"%collect_result bytes" out ;
  check_not_contains ~msg:"no clear_pending" ~sub:"%clear_pending" out ;
  check_not_contains ~msg:"no evm_callback" ~sub:"%evm_callback" out ;
  check_not_contains ~msg:"no call_evm" ~sub:"%call_evm" out

(* Multi-[contract] entrypoint:
   - one callback entrypoint per [contract T] slot (named
     ep_<annot> when the contract carries a field annotation)
   - each callback independently deposits via %collect_result (so two
     deposits in the same frame self-revert via the kernel's
     once-per-frame invariant) *)
let test_multi_callback_emits_one_per_contract () =
  let out = derive_ok multi_callback_target in
  check_contains ~msg:"forwarding" ~sub:"(bytes %quote_and_confirm)" out ;
  check_contains ~msg:"first callback" ~sub:"(nat %quote_and_confirm_quote)" out ;
  check_contains
    ~msg:"second callback"
    ~sub:"(string %quote_and_confirm_confirm)"
    out ;
  Check.(
    (count_occurrences ~sub:"%collect_result bytes" out = 2)
      int
      ~error_msg:
        "expected two %collect_result occurrences (one per callback), got %L")

(* FA2 [balance_of] shape exercises nested-pair reconstruction with
   a field annotation on the callback: the target's [contract] is
   the right component of a pair carrying [%callback], and the
   entrypoint co-exists with a non-callback entrypoint (%mint). *)
let test_fa2_balance_of_like () =
  let out = derive_ok fa2_balance_of_like in
  check_contains ~msg:"balance_of forwarding" ~sub:"(bytes %balance_of)" out ;
  check_contains ~msg:"mint forwarding (non-callback)" ~sub:"(bytes %mint)" out ;
  check_contains
    ~msg:"callback (derived from %callback field annot)"
    ~sub:"%balance_of_callback"
    out ;
  check_contains ~msg:"collect_result" ~sub:"%collect_result bytes" out

(* [list (contract T)]: gen_reconstruct emits a [MAP] that runs the
   [contract T] reconstruction on each element.  Distinct from
   [fa2_balance_of_like], where the [list] lives *inside* the
   callback's type parameter and is therefore not visited. *)
let test_list_of_contract () =
  let out = derive_ok list_of_contract_target in
  check_contains ~msg:"forwarding" ~sub:"(bytes %foo)" out ;
  check_contains ~msg:"callback" ~sub:"(nat %foo_callback)" out ;
  check_contains ~msg:"MAP over list elements" ~sub:"MAP" out

(* [option (contract T)] reconstruction emits an IF_NONE with NONE
   and SOME in the branches.  Verify the callback is generated and
   that the SOME branch shows up in the forwarding code. *)
let test_option_callback () =
  let out = derive_ok option_callback_target in
  check_contains ~msg:"forwarding" ~sub:"(bytes %foo)" out ;
  check_contains ~msg:"callback (default name)" ~sub:"(nat %foo_callback)" out ;
  check_contains ~msg:"option reconstruct: SOME" ~sub:"SOME" out

(* Non-packable primitives (big_map / ticket / operation / …) cannot
   round-trip through PACK/UNPACK and are rejected at validation
   time. *)
let test_non_packable_rejected () = derive_fails big_map_target

(* Two [contract %cb T] fields inside the same entrypoint resolve to
   the same adapter-side callback name (`foo_cb`). The deriver must
   detect the collision and reject the target. *)
let test_callback_name_collision () = derive_fails name_collision_target

(* File-not-found surfaces as an error rather than a crash. *)
let test_missing_file () =
  match
    Lwt_main.run
      (Derive_adapter.generate
         ~endpoint:None
         ~target:"/nonexistent/path/deadbeef.tz"
         ())
  with
  | Ok _ -> Test.fail "Expected file-not-found error"
  | Error _ -> ()

let tests =
  [
    ( "Derive adapter",
      [
        ("no-callback shape", `Quick, test_no_callback_shape);
        ("single callback shape", `Quick, test_single_callback_shape);
        ( "multi callback emits one per contract",
          `Quick,
          test_multi_callback_emits_one_per_contract );
        ( "FA2 balance_of-like (nested pair + field annot)",
          `Quick,
          test_fa2_balance_of_like );
        ("list (contract T) emits MAP", `Quick, test_list_of_contract);
        ("option (contract T) reconstruct", `Quick, test_option_callback);
        ("non-packable parameter rejected", `Quick, test_non_packable_rejected);
        ( "callback name collision rejected",
          `Quick,
          test_callback_name_collision );
        ("missing file surfaces error", `Quick, test_missing_file);
      ] );
  ]

let () = Alcotest.run ~__FILE__ "Test derive adapter" tests

let () = Test.run ()
