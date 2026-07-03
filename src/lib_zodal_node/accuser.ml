(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** ZODA trap-denunciation accuser — candidate enumeration (HLP step 12, part
    5b). Sibling of [lib_dal_node/accuser.ml], but reshaped for ZODA's
    line-keyed topology.

    In the KZG node, topics are keyed by [pkh], so a trap is detected per
    (delegate, shard) at gossip time and stored in a per-delegate trap store; the
    accuser just reads it. Under ZODA, topics drop [pkh] (design §4): a received
    line carries no delegate and is held by ~k delegates, so there is no
    per-delegate trap store. The (delegate, trap line) association is instead
    reconstructed here, per block: for each delegate that DAL-attested a
    dimension, intersect its committee-assigned lines (the protocol's
    {!L1_tracker.get_line_assignment}) with the lines the node holds, and test
    each for trap-ness against that delegate.

    This module produces the injectable candidates; forging and injecting the
    entrapment evidence, the self-accusation guard, and wiring into the block
    loop are parts 5c/5d. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Trap = Tezos_crypto_zodal.Trap

(* An injectable trap denunciation: delegate [delegate] attested slot
   [slot_index] (at [lag_index], via the attestation [attestation_op] whose
   Tenderbake slot is [tb_slot]) while holding the trap [line] the node also
   holds. The line carries its Merkle path, so it is self-contained for the
   protocol's [verify_line] / [line_is_trap] re-checks (step 12 validation). *)
type candidate = {
  delegate : Signature.Public_key_hash.t;
  published_level : int32;
  slot_index : int;
  line : Cryptobox.line;
  lag_index : int;
  tb_slot : int;
  attestation_op : Data_encoding.json;
}

(* The [(bitset dimension, line kind)] pairs, in a fixed order. The two are
   distinct types (the decoupled bitset reader vs. the cryptobox) that both mean
   rows/columns of [Z]. *)
let dimensions =
  [
    (Dal_attestation_bitset.Row, Cryptobox.Row);
    (Dal_attestation_bitset.Col, Cryptobox.Col);
  ]

(* The physical line indices assigned to [delegate] for this slot, from the
   committee line assignment (empty if the delegate holds none). *)
let assigned_indices line_assignment delegate =
  match
    List.find_opt
      (fun (a : L1_tracker.topic_assignment) ->
        Signature.Public_key_hash.equal a.delegate delegate)
      line_assignment
  with
  | Some {topics; _} -> topics
  | None -> []

(** [candidate_of_attester store ~slot_id ~lag_index ~number_of_slots
    ~number_of_lags ~traps_fraction ~line_assignment attester] returns
    [Some candidate] iff [attester]'s delegate vouched a dimension of
    [slot_id]'s slot while the node holds one of its assigned lines that is a
    trap for it. Returns the first such trap line (one denunciation per delegate
    and slot is enough). [None] if the delegate did not DAL-attest, holds no
    assigned trap line the node has, or its bitset is unparsable.

    A line whose trap preimage cannot be built is skipped (unlike the abstention
    path, which fails closed): a denunciation the protocol cannot re-check is
    rejected anyway, so injecting it would only be noise. *)
let candidate_of_attester store ~slot_id ~lag_index ~number_of_slots
    ~number_of_lags ~traps_fraction
    (line_assignment : L1_tracker.topic_assignment list)
    (attester : L1_tracker.dal_attester) =
  let open Lwt_result_syntax in
  match attester.dal_attestation with
  | None -> return None
  | Some bitset_str -> (
      match Dal_attestation_bitset.of_string bitset_str with
      | None -> return None
      | Some z ->
          let slot_index = slot_id.Store.slot_index in
          let indices = assigned_indices line_assignment attester.delegate in
          (* Dimensions the delegate vouched for this slot. *)
          let vouched_kinds =
            List.filter_map
              (fun (bit_dim, kind) ->
                if
                  Dal_attestation_bitset.is_attested
                    z
                    ~number_of_slots
                    ~number_of_lags
                    ~lag_index
                    ~dimension:bit_dim
                    slot_index
                then Some kind
                else None)
              dimensions
          in
          (* First held, assigned, trap line among the vouched dimensions. *)
          let rec scan_kinds = function
            | [] -> return None
            | kind :: other_kinds ->
                let rec scan_indices = function
                  | [] -> scan_kinds other_kinds
                  | index :: more -> (
                      let* line_opt = Store.find store slot_id ~kind ~index in
                      match line_opt with
                      | None -> scan_indices more
                      | Some line -> (
                          match
                            Trap.line_is_trap
                              attester.delegate
                              line
                              ~traps_fraction
                          with
                          | Ok true ->
                              return
                                (Some
                                   {
                                     delegate = attester.delegate;
                                     published_level =
                                       slot_id.Store.published_level;
                                     slot_index;
                                     line;
                                     lag_index;
                                     tb_slot = attester.tb_slot;
                                     attestation_op = attester.attestation_op;
                                   })
                          | Ok false | Error _ -> scan_indices more))
                in
                scan_indices indices
          in
          scan_kinds vouched_kinds)

(** [candidates store ~slot_id ~lag_index ~number_of_slots ~number_of_lags
    ~traps_fraction ~line_assignment ~attesters] runs
    {!candidate_of_attester} over every [attester] and returns the resulting
    denunciations. At most one per (delegate, slot). *)
let candidates store ~slot_id ~lag_index ~number_of_slots ~number_of_lags
    ~traps_fraction ~line_assignment ~attesters =
  let open Lwt_result_syntax in
  let* candidates =
    List.map_es
      (fun attester ->
        candidate_of_attester
          store
          ~slot_id
          ~lag_index
          ~number_of_slots
          ~number_of_lags
          ~traps_fraction
          line_assignment
          attester)
      attesters
  in
  return (List.filter_map Fun.id candidates)

(* ── Forge + inject (part 5c) ─────────────────────────────────────────────────

   A [Dal_entrapment_evidence] is an anonymous-pass operation with no manager /
   signer: it is injected with a zero signature (self-authenticating via the
   embedded, already-signed attestation), exactly as the KZG node does. Staying
   decoupled from [proto_alpha], the node forges through the L1
   [helpers/forge/operations] RPC (JSON in, hex bytes out) rather than replicating
   the operation encoding — reusing the attestation JSON kept verbatim in part
   5a. *)

let forge_operations_service =
  Tezos_rpc.Service.post_service
    ~description:"Forge an operation (raw JSON in, hex bytes out)."
    ~query:Tezos_rpc.Query.empty
    ~input:Data_encoding.json
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "helpers" / "forge" / "operations")

(* The observed attestation operation JSON [{branch; contents:[c]; signature}]
   as the inlined form the evidence embeds: [{branch; operations:c; signature}]
   (attestations — standalone or aggregate — carry a single content). Preserves
   the attestation's own branch and signature verbatim (its signature is over
   them). [None] on an unexpected shape. *)
let inline_attestation op =
  match
    ( L1_tracker.json_field "branch" op,
      L1_tracker.json_field "contents" op,
      L1_tracker.json_field "signature" op )
  with
  | Some branch, Some (`A (content :: _)), Some signature ->
      Some
        (`O
           [
             ("branch", branch);
             ("operations", content);
             ("signature", signature);
           ])
  | _ -> None

(* The unsigned [{branch; contents:[dal_entrapment_evidence]}] JSON the forge RPC
   consumes. The [line] is serialised with the cryptobox line encoding — the same
   wire format as the protocol's [Dal_zodal.line_encoding] the operation expects.
   [None] if the attestation JSON cannot be inlined. *)
let build_entrapment_json ~branch candidate =
  match inline_attestation candidate.attestation_op with
  | None -> None
  | Some inlined ->
      let line_json =
        Data_encoding.Json.construct Cryptobox.line_encoding candidate.line
      in
      let content =
        `O
          [
            ("kind", `String "dal_entrapment_evidence");
            ("attestation", inlined);
            ("consensus_slot", `Float (float_of_int candidate.tb_slot));
            ("slot_index", `Float (float_of_int candidate.slot_index));
            ("lag_index", `Float (float_of_int candidate.lag_index));
            ("line", line_json);
          ]
      in
      Some (`O [("branch", `String branch); ("contents", `A [content])])

type error += Cannot_forge_entrapment | Unexpected_forge_output

let () =
  register_error_kind
    `Temporary
    ~id:"zodal.accuser.cannot_forge_entrapment"
    ~title:"Cannot build the trap denunciation operation"
    ~description:"The observed attestation JSON could not be inlined."
    ~pp:(fun ppf () ->
      Format.fprintf ppf "cannot build the trap denunciation operation")
    Data_encoding.unit
    (function Cannot_forge_entrapment -> Some () | _ -> None)
    (fun () -> Cannot_forge_entrapment) ;
  register_error_kind
    `Temporary
    ~id:"zodal.accuser.unexpected_forge_output"
    ~title:"Unexpected forge RPC output"
    ~description:"The forge RPC did not return a hex string."
    ~pp:(fun ppf () -> Format.fprintf ppf "unexpected forge RPC output")
    Data_encoding.unit
    (function Unexpected_forge_output -> Some () | _ -> None)
    (fun () -> Unexpected_forge_output)

(* Forge, zero-sign and inject one candidate; returns the injected op hash. *)
let forge_and_inject (cctxt : Tezos_rpc.Context.generic) candidate =
  let open Lwt_result_syntax in
  let* branch =
    Shell_services.Blocks.hash cctxt ~chain:`Main ~block:(`Head 0) ()
  in
  let*? op_json =
    match
      build_entrapment_json ~branch:(Block_hash.to_b58check branch) candidate
    with
    | Some j -> Ok j
    | None -> Result_syntax.tzfail Cannot_forge_entrapment
  in
  let* forged =
    cctxt#call_service forge_operations_service ((), "head") () op_json
  in
  let*? unsigned =
    match forged with
    | `String hex -> (
        match Hex.to_bytes (`Hex hex) with
        | Some b -> Ok b
        | None -> Result_syntax.tzfail Unexpected_forge_output)
    | _ -> Result_syntax.tzfail Unexpected_forge_output
  in
  (* Denunciations carry no signature; a zero signature is appended, as the KZG
     node does. *)
  let signed = Signature.concat unsigned Signature.zero in
  Shell_services.Injection.operation cctxt ~chain:`Main signed

(** [inject cctxt ~own_delegates candidates] forges and injects a denunciation
    for each candidate, except against the node's own registered attesters in
    [own_delegates] (surfaced at Notice, left to other nodes). Injection failures
    are logged, not raised, so one bad candidate does not stop the rest. *)
let inject (cctxt : Tezos_rpc.Context.generic) ~own_delegates candidates =
  let open Lwt_result_syntax in
  List.iter_es
    (fun candidate ->
      if Signature.Public_key_hash.Set.mem candidate.delegate own_delegates then
        let*! () =
          Event.emit
            Event.own_attester_attested_trap
            (candidate.delegate, candidate.slot_index)
        in
        return_unit
      else
        let*! res = forge_and_inject cctxt candidate in
        match res with
        | Ok op_hash ->
            let*! () =
              Event.emit
                Event.trap_denunciation_injected
                ( candidate.delegate,
                  candidate.slot_index,
                  candidate.published_level,
                  op_hash )
            in
            return_unit
        | Error error ->
            let*! () =
              Event.emit
                Event.trap_denunciation_failed
                (candidate.delegate, candidate.slot_index, error)
            in
            return_unit)
    candidates
