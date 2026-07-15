(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Shell / Distributed_db_message
    Invocation:   dune exec src/lib_shell/test/main.exe \
                  -- --file test_distributed_db_message.ml
    Subject:      Per-operation size cap of the [Operations_for_blocks] P2P
                  message, as configured by default in [Distributed_db_message].

                  XMSS (pre)attestation aggregates carry a STARK proof of up to
                  ~300kB (capped at 512kB by the protocol) and only ever appear
                  inside blocks. A peer therefore obtains them over the
                  [Operations_for_blocks] message, whose encoding bounds each
                  operation at [operation_list_operation_max_size]. If that bound
                  is too small, a block carrying an aggregate is built and
                  validated locally but cannot be fetched by any peer, so it
                  fails to propagate.

                  These tests exercise the component through its real wire
                  encoding with its default caps in effect (no knob-poking), and
                  bracket the configured per-operation bound: a realistically
                  large aggregate must round-trip, while a payload above the
                  512kB cap must be rejected. This pins the default at the exact
                  layer a peer relies on. *)

(* The real wire encoding of shell P2P messages, with the default caps
   [Distributed_db_message] installs: exactly what it hands to the P2P layer
   (see [raw_encoding] there). No cap is overridden, so what is tested is the
   component's own configuration, not a bound made up by the test. *)
let message_encoding = P2p_message.encoding Distributed_db_message.encoding

(* An operation whose serialised protocol data is [size] bytes. The
   [Operations_for_blocks] encoding is protocol-agnostic and only bounds the
   byte length, so an opaque payload of the right size is a faithful stand-in
   for a real XMSS aggregate as far as the cap is concerned. *)
let make_operation ~size =
  assert (size >= 1) ;
  Operation.{shell = {branch = Block_hash.zero}; proto = Bytes.make size '\000'}

(* An [Operations_for_blocks] message carrying [ops] in the consensus pass
   (pass 0), where XMSS aggregates live. The Merkle [path] is irrelevant to the
   size caps, so the empty path [Op] is used. *)
let operations_for_block_message ops =
  P2p_message.Message
    (Distributed_db_message.Operations_for_block
       (Block_hash.zero, 0, ops, Operation_list_list_hash.Op))

let encode_opt = Data_encoding.Binary.to_bytes_opt message_encoding

let decode_opt = Data_encoding.Binary.of_bytes_opt message_encoding

(* A single operation carried in the consensus pass of an [Operations_for_blocks]
   message, round-tripped through the default encoding. *)
let roundtrip ~size =
  let msg = operations_for_block_message [make_operation ~size] in
  Option.bind (encode_opt msg) decode_opt

(* A >400kB aggregate (below the 512kB per-operation cap) survives a full
   encode/decode of the [Operations_for_blocks] message with the default caps,
   i.e. such a block can be served to and fetched by a peer. *)
let test_large_aggregate_roundtrips () =
  let size = 450 * 1024 in
  match roundtrip ~size with
  | Some
      (P2p_message.Message
         (Distributed_db_message.Operations_for_block (_, _, [op'], _))) ->
      Alcotest.(check int)
        "decoded operation size is preserved"
        size
        (Bytes.length op'.Operation.proto)
  | Some _ -> Alcotest.fail "decoded an unexpected message shape"
  | None ->
      Alcotest.failf
        "encode/decode of a %d-byte aggregate message failed under the default \
         caps"
        size

(* An operation above the 512kB per-operation cap is rejected by the default
   encoding. Together with [test_large_aggregate_roundtrips] this brackets the
   configured per-operation bound within (450kB, 600kB), so the default cannot
   silently regress to a value too small to carry an aggregate without failing
   one of the two tests. *)
let test_oversized_operation_rejected () =
  let size = 600 * 1024 in
  match roundtrip ~size with
  | None -> ()
  | Some _ ->
      Alcotest.failf
        "a %d-byte operation (above the 512kB per-operation cap) was accepted \
         by the default encoding"
        size

let () =
  Alcotest.run
    ~__FILE__
    "Distributed_db_message"
    [
      ( "Operations_for_blocks per-operation cap",
        [
          Alcotest.test_case
            "large XMSS aggregate round-trips"
            `Quick
            test_large_aggregate_roundtrips;
          Alcotest.test_case
            "operation above the 512kB cap is rejected"
            `Quick
            test_oversized_operation_rejected;
        ] );
    ]
