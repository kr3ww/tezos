(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (interpretation) / Michelson UNPACK / Micheline decode
    Invocation:   dune exec \
                  src/proto_alpha/lib_protocol/test/integration/michelson/main.exe \
                  -- --file test_unpack_deep.ml
    Subject:      Binary decoding of a deeply-nested Micheline expression (as
                  reached by the Michelson UNPACK instruction) must reject
                  over-deep input with a clean decode failure instead of
                  recursing until the native OCaml stack overflows (L2-1767),
                  while in-bound and well-formed values are handled unchanged.
*)

open Protocol
open Alpha_context

let test_context () =
  let open Lwt_result_syntax in
  let* b, _cs = Context.init3 () in
  let* v = Incremental.begin_construction b in
  return (Incremental.alpha_ctxt v)

(* Single opcode byte of a valid unary primitive, used as the head of each
   "Prim, 1 arg, no annots" node when building a deep chain by hand. *)
let some_byte =
  Bytes.get_uint8
    (Data_encoding.Binary.to_bytes_exn
       Michelson_v1_primitives.prim_encoding
       Michelson_v1_primitives.D_Some)
    0

(* Raw binary Micheline of a [depth]-deep chain [Some (Some (... (Int 0)))],
   built directly because the binary *writer* recurses just as unboundedly as
   the reader. Layout:
     depth * [ 0x05 (Prim,1-arg,no-annots) ; some_byte ] ++ [ 0x00 (Int) ; 0x00 ]
   The nesting depth (recursive [Mu] unfoldings) is [depth]. This is a perfectly
   well-formed Micheline expression: the raw decoder accepts it unless bounded. *)
let micheline_chain depth =
  let b = Bytes.create ((2 * depth) + 2) in
  for i = 0 to depth - 1 do
    Bytes.set_uint8 b (2 * i) 0x05 ;
    Bytes.set_uint8 b ((2 * i) + 1) some_byte
  done ;
  Bytes.set_uint8 b (2 * depth) 0x00 (* Int *) ;
  Bytes.set_uint8 b ((2 * depth) + 1) 0x00 (* Zarith 0 *) ;
  b

(* The same value in PACKed form (leading 0x05 tag), as UNPACK expects. *)
let packed depth = Bytes.cat (Bytes.of_string "\x05") (micheline_chain depth)

(* Depths straddling the accepted bound (50_000). Chosen well clear of it, and
   both far below any native-stack overflow threshold, so the assertions observe
   the L2-1767 depth guard deterministically rather than a stack overflow (which
   is machine-stack-size dependent). *)
let within_bound = 40_000

let over_bound = 60_000

(* Decode a raw Micheline expression through the protocol's own encoding — the
   very decode UNPACK performs at [script_interpreter_defs.ml] before any
   typechecking. *)
let decode_expr depth =
  Data_encoding.Binary.of_string_opt
    Script.expr_encoding
    (Bytes.to_string (micheline_chain depth))

(* Regression sentinel (fails without the L2-1767 guard): an over-deep Prim
   chain is valid Micheline that the unbounded decoder builds happily (-> Some);
   the guard is exactly what turns it into a clean decode failure (-> None). An
   in-bound value still decodes. Deterministic: both depths are far below any
   native stack limit, so no stack overflow is involved either way. *)
let test_expr_decode_depth_guard () =
  let open Lwt_result_syntax in
  if decode_expr within_bound = None then
    Alcotest.failf "a %d-deep value (within bound) should decode" within_bound ;
  if decode_expr over_bound <> None then
    Alcotest.failf
      "a %d-deep value (over bound) must be rejected by the decode guard \
       (L2-1767)"
      over_bound ;
  return_unit

(* Run [UNPACK nat] on [packed_bytes] and return the resulting storage.
   Gas is set to unlimited so the decoder is genuinely exercised rather than
   short-circuited by the UNPACK gas gate: L2-1767 is about the decoder itself,
   not the metering around it. *)
let run_unpack ctx packed_bytes =
  let open Lwt_result_wrap_syntax in
  let code =
    Expr.toplevel_from_string
      "{ parameter bytes ; storage (option nat) ; code { CAR ; UNPACK nat ; \
       NIL operation ; PAIR } }"
  in
  let init = Expr.from_string "None" in
  let script = Script.{code = lazy_expr code; storage = lazy_expr init} in
  let parameter =
    Micheline.strip_locations (Micheline.Bytes (0, packed_bytes))
  in
  let ctx = Gas.set_unlimited ctx in
  let*@ {storage; _}, _ctxt =
    Script_interpreter.execute
      ctx
      Readable
      Contract_helpers.default_step_constants
      ~script:(Script.Script script)
      ~cached_script:None
      ~entrypoint:Entrypoint.default
      ~parameter
      ~internal:false
  in
  return storage

(* End-to-end sanity: a well-formed packed value still unpacks to [Some]. *)
let test_unpack_valid () =
  let open Lwt_result_syntax in
  let* ctx = test_context () in
  let valid =
    Bytes.cat
      (Bytes.of_string "\x05")
      (Data_encoding.Binary.to_bytes_exn
         Script.expr_encoding
         (Expr.from_string "42"))
  in
  let* storage = run_unpack ctx valid in
  if storage = Expr.from_string "(Some 42)" then return_unit
  else Alcotest.fail "UNPACK of a valid packed value did not yield (Some 42)"

(* End-to-end: UNPACK of an over-deep value yields [None] through the actual
   interpreter path — cleanly, with no crash. *)
let test_unpack_over_bound () =
  let open Lwt_result_syntax in
  let* ctx = test_context () in
  let* storage = run_unpack ctx (packed over_bound) in
  if storage = Expr.from_string "None" then return_unit
  else Alcotest.fail "UNPACK of an over-deep value should yield None"

(* The deepest values any protocol actually accepts are bounded well below the
   50_000 decode guard, so the guard never rejects a legitimate value:
     - nested *data* (option/pair/list/or): the type grows with the value, so
       [michelson_maximum_type_size = 2_001] caps depth at ~2_000;
     - *lambda* code: the type stays fixed while the code nests, so the
       [parse_instr] recursion limit ([stack_depth > 10_000]) caps it at ~10_000.
   This checks the data regime end to end: a 1_000-deep nested-option value
   (encoding well under 50_000, type well under 2_001) UNPACKs to [Some],
   confirming the guard leaves ample headroom. See the exploration harness in
   the accompanying handoff note to map the exact ceilings / the lambda regime. *)
let test_deep_typecheckable_value () =
  let open Lwt_result_wrap_syntax in
  let depth = 1_000 in
  (* [Some (Some (... (Int 42)))] : [option (option (... int))]. *)
  let rec nested_some n =
    if n <= 0 then Micheline.Int (0, Z.of_int 42)
    else
      Micheline.Prim
        (0, Michelson_v1_primitives.D_Some, [nested_some (n - 1)], [])
  in
  let value = Micheline.strip_locations (nested_some depth) in
  let packed_value =
    Bytes.cat
      (Bytes.of_string "\x05")
      (Data_encoding.Binary.to_bytes_exn Script.expr_encoding value)
  in
  let option_ty =
    let b = Buffer.create ((8 * depth) + 8) in
    for _ = 1 to depth do
      Buffer.add_string b "(option "
    done ;
    Buffer.add_string b "int" ;
    for _ = 1 to depth do
      Buffer.add_char b ')'
    done ;
    Buffer.contents b
  in
  let* ctx = test_context () in
  let code =
    Expr.toplevel_from_string
      (Printf.sprintf
         "{ parameter bytes ; storage (option %s) ; code { CAR ; UNPACK %s ; \
          NIL operation ; PAIR } }"
         option_ty
         option_ty)
  in
  let init = Expr.from_string "None" in
  let script = Script.{code = lazy_expr code; storage = lazy_expr init} in
  let parameter =
    Micheline.strip_locations (Micheline.Bytes (0, packed_value))
  in
  let ctx = Gas.set_unlimited ctx in
  let*@ {storage; _}, _ctxt =
    Script_interpreter.execute
      ctx
      Readable
      Contract_helpers.default_step_constants
      ~script:(Script.Script script)
      ~cached_script:None
      ~entrypoint:Entrypoint.default
      ~parameter
      ~internal:false
  in
  match Micheline.root storage with
  | Prim (_, Michelson_v1_primitives.D_Some, _, _) -> return_unit
  | _ ->
      Alcotest.fail
        "a 1_000-deep but typecheckable value should UNPACK to Some (the \
         decode guard must leave headroom for legitimate values)"

let tests =
  [
    Tztest.tztest
      "over-deep Micheline expression is rejected by the decode guard"
      `Quick
      test_expr_decode_depth_guard;
    Tztest.tztest
      "deep but typecheckable value still unpacks"
      `Quick
      test_deep_typecheckable_value;
    Tztest.tztest
      "UNPACK of a valid packed value succeeds"
      `Quick
      test_unpack_valid;
    Tztest.tztest
      "UNPACK of an over-deep value yields None"
      `Quick
      test_unpack_over_bound;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("unpack deep micheline", tests)]
  |> Lwt_main.run
