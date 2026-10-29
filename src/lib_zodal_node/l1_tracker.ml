(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Reads the ZODA DAL slot headers published on Layer 1, and forges the L1
    operations the node writes back ({!forge_operation}).

    To stay decoupled from the protocol libraries, the node does {b not} link
    [proto_alpha]; instead it reconstructs the protocol RPC
    [GET /chains/main/blocks/<block>/context/dal/published_slot_headers] and a
    binary-compatible decoder for its output. The header wire format mirrors
    [Zodal_slot_repr.Header.encoding] exactly; the e2e tezt guards against
    drift. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type published_header = {
  published_level : int32;
  slot_index : int;
  commitment : Cryptobox.commitment;
}

(* Binary-compatible replica of proto_alpha's [Dal.Slot.Header.encoding]:
   [union [Tag 0 -> merge_objs (version "0") (merge_objs (level,index) commitment)]].
   The commitment carries both Merkle roots ([row_root] and [col_root]), so we
   reuse the cryptobox commitment encoding. *)
let published_header_encoding =
  let open Data_encoding in
  union
    [
      case
        ~title:"v0"
        (Tag 0)
        (merge_objs
           (obj1 (req "version" (constant "0")))
           (merge_objs
              (obj2 (req "level" int32) (req "index" uint8))
              (obj1 (req "commitment" Cryptobox.Commitment.encoding))))
        (fun {published_level; slot_index; commitment} ->
          Some ((), ((published_level, slot_index), commitment)))
        (fun ((), ((published_level, slot_index), commitment)) ->
          {published_level; slot_index; commitment});
    ]

let level_query =
  let open Tezos_rpc.Query in
  query (fun level -> level)
  |+ opt_field "level" Tezos_rpc.Arg.int32 (fun l -> l)
  |> seal

let published_slot_headers_service =
  Tezos_rpc.Service.get_service
    ~description:"ZODA DAL slot headers published at a given level."
    ~query:level_query
    ~output:(Data_encoding.list published_header_encoding)
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "dal" / "published_slot_headers")

(** [get_published_slot_headers cctxt ~level] returns the slot headers published
    at [level], read from the context of the block at that level. *)
let get_published_slot_headers (cctxt : Tezos_rpc.Context.generic) ~level =
  let block = Int32.to_string level in
  cctxt#call_service published_slot_headers_service ((), block) None ()

(* The per-cycle ZODA line-topic assignment (step 9-a / HLP step 9-c). Like the
   header replica above, the node reconstructs the protocol RPC
   [GET /chains/main/blocks/<block>/context/dal/topic_assignment] rather than
   linking [proto_alpha]. The query and output mirror the plugin's [Dal]
   [topic_assignment] (query [{level; delegates}], output [{delegate; topics}]
   with [topics] a [list int31]); the protocol's [Raw_level.rpc_arg] and the
   node's [Tezos_rpc.Arg.int32] agree on the wire (a decimal level). *)
type topic_assignment = {
  delegate : Signature.Public_key_hash.t;
  topics : int list;
}

let topic_assignment_encoding =
  let open Data_encoding in
  conv
    (fun {delegate; topics} -> (delegate, topics))
    (fun (delegate, topics) -> {delegate; topics})
    (obj2
       (req "delegate" Signature.Public_key_hash.encoding)
       (* [int31] to match the protocol RPC's encoding
          ([Plugin.RPC.Dal.S.topic_assignment_encoding] /
          [Dal_committee_repr.assignment_encoding]): a topic/line index ranges
          over [\[0, number_of_topics)], which can exceed 65535 for large slot
          geometries. *)
       (req "topics" (list int31)))

type topic_assignment_query = {
  level : int32 option;
  delegates : Signature.Public_key_hash.t list;
}

let topic_assignment_query =
  let open Tezos_rpc.Query in
  query (fun level delegates -> {level; delegates})
  |+ opt_field "level" Tezos_rpc.Arg.int32 (fun q -> q.level)
  |+ multi_field "delegates" Signature.Public_key_hash.rpc_arg (fun q ->
         q.delegates)
  |> seal

let topic_assignment_service =
  Tezos_rpc.Service.get_service
    ~description:"ZODA per-cycle line-topic assignment for the given delegates."
    ~query:topic_assignment_query
    ~output:(Data_encoding.list topic_assignment_encoding)
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "dal" / "topic_assignment")

(** [get_topic_assignment cctxt ~level ~delegates] returns the per-cycle
    line-topic assignment [T_A] of each delegate in [delegates] (all delegates
    if empty) for [level]'s cycle (HLP step 9-c).

    The [level] is passed as the RPC's query parameter against the chain [head]
    — {b not} as the block — so it also resolves {e future} levels (up to
    [consensus_rights_delay] cycles ahead, whose selected stake is already
    determined). This is what lets the node pre-subscribe to the next cycle's
    topics before a cycle boundary (see {!Daemon.reconcile_subscription}); a
    [block = <future level>] read would 404 since that block does not exist yet. *)
let get_topic_assignment (cctxt : Tezos_rpc.Context.generic) ~level ~delegates =
  cctxt#call_service
    topic_assignment_service
    ((), "head")
    {level = Some level; delegates}
    ()

(* Per-slot physical line assignment (step 9-b): the delegate's per-cycle topics
   mapped through the slot's commitment permutation [π]. Reuses the
   [topic_assignment] wire shape ([{delegate; topics}], [topics] now the physical
   line indices) and query. The trap accuser (step 12, part 5b) fetches this
   rather than recomputing [π(topics)] locally, so its notion of "delegate D is
   assigned line i" is exactly the protocol's [Dal.Committee.line_assignment] —
   the same source the denunciation validator checks against (no divergence). *)
let line_assignment_service =
  Tezos_rpc.Service.get_service
    ~description:
      "ZODA per-slot physical line assignment for the given delegates."
    ~query:topic_assignment_query
    ~output:(Data_encoding.list topic_assignment_encoding)
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "dal" / "line_assignment" /: Tezos_rpc.Arg.int)

(** [get_line_assignment cctxt ~level ~slot_index ~delegates] returns, for each
    delegate in [delegates] (all if empty), the physical line indices it is
    assigned for the slot published at [(level, slot_index)] — its [topics] are
    line indices here. Empty if no slot is published there. *)
let get_line_assignment (cctxt : Tezos_rpc.Context.generic) ~level ~slot_index
    ~delegates =
  cctxt#call_service
    line_assignment_service
    (((), "head"), slot_index)
    {level = Some level; delegates}
    ()

(* The full publication bundle [{commitment; col_root; proof_digest}] is carried
   by the [dal_publish_commitment] manager operation and is {b not} kept in
   durable storage — the header (and the [published_slot_headers] RPC above)
   retains only the row-root [commitment]. To verify received lines (ZODA step
   8) a node needs [col_root] and [proof_digest], so it recovers the publication bundle by
   reading the block's manager-operation pass. Staying decoupled from
   [proto_alpha] (cf. the header replica above), the operations are read as raw
   JSON — the L1 node decodes the protocol operations for us — and only the
   [publication_commitment] field is decoded, with the cryptobox encoding. *)

(* The manager-operation validation pass index in the shell block structure. *)
let manager_operation_pass = 3

(* [GET /chains/main/blocks/<block>/operations/<pass>] with a raw-JSON output:
   we walk the tree by hand rather than replicate the whole operation union.
   Requires a JSON-media-type context (see {!Rpc_context.make_json}) so the L1
   node answers in JSON, not its native binary operation encoding. *)
let block_operations_service =
  Tezos_rpc.Service.get_service
    ~description:"Operations in a block's validation pass (raw JSON)."
    ~query:Tezos_rpc.Query.empty
    ~output:Data_encoding.(list json)
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "operations" /: Tezos_rpc.Arg.int)

let json_field name : Data_encoding.json -> Data_encoding.json option = function
  | `O fields -> List.assoc_opt ~equal:String.equal name fields
  | _ -> None

(* ── Forge (write path) via the L1 [helpers/forge/operations] RPC ──────────── *)

(* [POST /chains/main/blocks/head/helpers/forge/operations]: an unsigned
   [{branch; contents}] operation as JSON in, its binary encoding (hex) out.
   Forging server-side keeps the node decoupled from the protocol's operation
   encoding — just as the reads above avoid replicating it — so callers build the
   operation as JSON and attach the signature themselves. *)
let forge_operations_service =
  Tezos_rpc.Service.post_service
    ~description:"Forge an operation (raw JSON in, hex bytes out)."
    ~query:Tezos_rpc.Query.empty
    ~input:Data_encoding.json
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "helpers" / "forge" / "operations")

type error += Unexpected_forge_output

let () =
  register_error_kind
    `Temporary
    ~id:"zodal.l1.unexpected_forge_output"
    ~title:"Unexpected forge RPC output"
    ~description:"The forge RPC did not return a hex string."
    ~pp:(fun ppf () -> Format.fprintf ppf "unexpected forge RPC output")
    Data_encoding.unit
    (function Unexpected_forge_output -> Some () | _ -> None)
    (fun () -> Unexpected_forge_output)

(** [forge_operation cctxt op_json] forges the unsigned operation described by
    [op_json] (an unsigned [{branch; contents}] object) through the L1
    [helpers/forge/operations] RPC and returns its binary encoding; the caller
    attaches the signature. [cctxt] must use the JSON media type (see
    {!Rpc_context.make_json}): the L1 node reads [op_json] with its self-describing
    operation encoding, which it only serves over JSON. *)
let forge_operation (cctxt : Tezos_rpc.Context.generic) op_json =
  let open Lwt_result_syntax in
  let* forged =
    cctxt#call_service forge_operations_service ((), "head") () op_json
  in
  match forged with
  | `String hex -> (
      match Hex.to_bytes (`Hex hex) with
      | Some b -> return b
      | None -> tzfail Unexpected_forge_output)
  | _ -> tzfail Unexpected_forge_output

(* Decode a [publication_commitment] JSON object with the cryptobox encoding;
   [None] on an unexpected shape (drift is guarded by the e2e tezt). *)
let publication_commitment_of_json json =
  try
    Some
      (Data_encoding.Json.destruct
         Cryptobox.publication_commitment_encoding
         json)
  with Json_encoding.Cannot_destruct _ -> None

(* The (slot_index, publication_commitment) pairs of every
   [dal_publish_commitment] content in one operation's JSON. *)
let publish_commitments_of_operation op =
  match json_field "contents" op with
  | Some (`A contents) ->
      List.filter_map
        (fun content ->
          match json_field "kind" content with
          | Some (`String "dal_publish_commitment") -> (
              (* [slot_index] and [publication_commitment] are nested under the
                 operation's [slot_header] field (see [operation_repr]'s
                 [dal_publish_commitment_case] / [Dal_operations_repr
                 .Publish_commitment.encoding]), not at the content's top
                 level. *)
              match json_field "slot_header" content with
              | Some slot_header -> (
                  match
                    ( json_field "slot_index" slot_header,
                      json_field "publication_commitment" slot_header )
                  with
                  | Some (`Float slot_index), Some pc_json ->
                      Option.map
                        (fun pc -> (int_of_float slot_index, pc))
                        (publication_commitment_of_json pc_json)
                  | _ -> None)
              | None -> None)
          | _ -> None)
        contents
  | _ -> []

(** [get_published_commitments cctxt ~level] reads the manager operations of the
    block at [level] and returns, for every [dal_publish_commitment] it carries,
    its slot index paired with the full ZODA publication bundle (row-root,
    col-root and proof-digest). The transient [col_root]/[proof_digest] are what
    {!Tezos_crypto_zodal.Cryptobox.verify_line} needs; they are only available
    during the attestation window. [cctxt] must use the JSON media type (see
    {!Rpc_context.make_json}). *)
let get_published_commitments (cctxt : Tezos_rpc.Context.generic) ~level =
  let open Lwt_result_syntax in
  let block = Int32.to_string level in
  let* operations =
    cctxt#call_service
      block_operations_service
      (((), block), manager_operation_pass)
      ()
      ()
  in
  return (List.concat_map publish_commitments_of_operation operations)

(* ── ZODA accuser input: on-chain attestations (HLP step 12, part 5a) ─────────

   The trap-denunciation accuser (step 12) observes, at a finalized block, which
   delegates DAL-attested which slots, so it can later denounce any that vouched
   a dimension while holding a trap line. This is the decoupled analogue of the
   KZG node's [Plugin.get_attestations] + [get_committees] ([lib_dal_node
   /accuser.ml] + [block_handler.ml]): attestations are read from the consensus
   operation pass as raw JSON, and the Tenderbake-slot -> delegate mapping from
   the [attestation_rights] RPC.

   Divergence from the KZG node (forced by design §4 dropping [pkh] from topics):
   a received line carries no delegate, so the node cannot pre-compute a
   per-delegate trap store at gossip time (the KZG [maybe_register_trap] /
   [Store.Traps]). The (delegate, trap line) association is reconstructed at
   denunciation time (part 5b) from the committee line assignment and the lines
   the node holds. This function only produces the raw per-delegate attestation
   view. *)

(* The consensus-operation validation pass index (attestations/preattestations),
   as opposed to the manager pass ([manager_operation_pass = 3]) read above. *)
let consensus_operation_pass = 0

module Tb_slot_map = Map.Make (Compare.Int)

(* One committee member's DAL attestation at a finalized block: the delegate that
   signed it, its Tenderbake slot, the on-chain DAL bitset (kept as the raw
   string; decoded per dimension/lag/slot at part 5b), and the full operation
   JSON kept verbatim for re-inclusion in the entrapment evidence (part 5c). *)
type dal_attester = {
  delegate : Signature.Public_key_hash.t;
  tb_slot : int;
  dal_attestation : string option;
  attestation_op : Data_encoding.json;
}

(* [GET /chains/main/blocks/<block>/helpers/attestation_rights?level=<l>], raw
   JSON. A Tenderbake attestation is signed with its delegate's smallest ("first")
   slot, so an attestation's [slot] field equals some delegate's [first_slot];
   the returned [delegates] list is thus the tb_slot -> delegate map. *)
let attestation_rights_service =
  Tezos_rpc.Service.get_service
    ~description:"Attestation rights at a level (raw JSON)."
    ~query:level_query
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "helpers" / "attestation_rights")

(* first_slot -> delegate, from the [attestation_rights] JSON
   [ { "level": _; "delegates": [ { "delegate": "tz1…"; "first_slot": n; … } ] } ]
   (a single-element list, one level queried). Entries with an unparsable pkh are
   dropped (drift is guarded by the e2e tezt). *)
let first_slot_to_delegate_of_json json =
  let delegates =
    match json with
    | `A (level_obj :: _) -> (
        match json_field "delegates" level_obj with
        | Some (`A delegates) -> delegates
        | _ -> [])
    | _ -> []
  in
  List.fold_left
    (fun map d ->
      match (json_field "delegate" d, json_field "first_slot" d) with
      | Some (`String pkh), Some (`Float first_slot) -> (
          match Signature.Public_key_hash.of_b58check_opt pkh with
          | Some pkh -> Tb_slot_map.add (int_of_float first_slot) pkh map
          | None -> map)
      | _ -> map)
    Tb_slot_map.empty
    delegates

(* The (tb_slot, dal_attestation, op) entries of one consensus operation's JSON.
   A standalone [attestation]/[attestation_with_dal] yields one; an
   [attestations_aggregate] yields one per committee member. Preattestations and
   other kinds are skipped. The delegate is resolved by the caller from the
   tb_slot. *)
let attesters_of_operation op =
  let dal_of content =
    match json_field "dal_attestation" content with
    | Some (`String s) -> Some s
    | _ -> None
  in
  match json_field "contents" op with
  | Some (`A contents) ->
      List.concat_map
        (fun content ->
          match json_field "kind" content with
          | Some (`String ("attestation" | "attestation_with_dal")) -> (
              match json_field "slot" content with
              | Some (`Float slot) -> [(int_of_float slot, dal_of content, op)]
              | _ -> [])
          | Some (`String "attestations_aggregate") -> (
              match json_field "committee" content with
              | Some (`A members) ->
                  List.filter_map
                    (fun m ->
                      match json_field "slot" m with
                      | Some (`Float slot) ->
                          Some (int_of_float slot, dal_of m, op)
                      | _ -> None)
                    members
              | _ -> [])
          | _ -> [])
        contents
  | _ -> []

(** [get_dal_attesters cctxt ~attested_level] reads the consensus operations of
    the block at [attested_level] and returns, for every committee member that
    included a DAL attestation, a {!dal_attester}. The committee is resolved at
    [attested_level - 1] (the level the block's attestations are for), mirroring
    the KZG [block_handler]'s [committee_level = pred block_level]. Attesters
    whose Tenderbake slot has no delegate in the committee, or that carry no DAL
    attestation, are dropped. [cctxt] must use the JSON media type. *)
let get_dal_attesters (cctxt : Tezos_rpc.Context.generic) ~attested_level =
  let open Lwt_result_syntax in
  let block = Int32.to_string attested_level in
  let* operations =
    cctxt#call_service
      block_operations_service
      (((), block), consensus_operation_pass)
      ()
      ()
  in
  let committee_level = Int32.pred attested_level in
  let* rights_json =
    cctxt#call_service
      attestation_rights_service
      ((), block)
      (Some committee_level)
      ()
  in
  let first_slot_to_delegate = first_slot_to_delegate_of_json rights_json in
  List.concat_map attesters_of_operation operations
  |> List.filter_map (fun (tb_slot, dal_attestation, attestation_op) ->
         match Tb_slot_map.find tb_slot first_slot_to_delegate with
         | None ->
             (* tb_slot not a committee member's first slot (e.g. a
                preattestation slot, or committee drift). *)
             None
         | Some delegate ->
             Some {delegate; tb_slot; dal_attestation; attestation_op})
  |> return

(* Protocol constants, fetched as raw JSON so the node need not replica-decode
   the whole (large, evolving) constants encoding — it only reads the three DAL
   cryptobox fields, which sit flat under [dal_parametric] (the cryptobox
   parameters are merged into the [dal] constants object). *)
let constants_service =
  Tezos_rpc.Service.get_service
    ~description:"Protocol constants (raw JSON)."
    ~query:Tezos_rpc.Query.empty
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "constants")

let json_int_field json name =
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:String.equal name fields with
      | Some (`Float f) -> Some (int_of_float f)
      | _ -> None)
  | _ -> None

let json_bool_field json name =
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:String.equal name fields with
      | Some (`Bool b) -> Some b
      | _ -> None)
  | _ -> None

let json_int_list_field json name =
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:String.equal name fields with
      | Some (`A items) ->
          Some
            (List.filter_map
               (function `Float f -> Some (int_of_float f) | _ -> None)
               items)
      | _ -> None)
  | _ -> None

(* [traps_fraction] is encoded as a rational object {numerator; denominator}
   with string-encoded integers (see [Data_encoding]'s [Q.t] encoding). *)
let json_q_field json name =
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:String.equal name fields with
      | Some (`O q) -> (
          let string_field f =
            match List.assoc_opt ~equal:String.equal f q with
            | Some (`String s) -> Some s
            | _ -> None
          in
          match (string_field "numerator", string_field "denominator") with
          | Some num, Some den -> (
              try Some (Q.make (Z.of_string num) (Z.of_string den))
              with _ -> None)
          | _ -> None)
      | _ -> None)
  | _ -> None

(* [Period_repr]-encoded constants (e.g. [minimal_block_delay]) appear as a JSON
   string of seconds (e.g. ["6"]), not a number. *)
let json_seconds_field json name =
  match json with
  | `O fields -> (
      match List.assoc_opt ~equal:String.equal name fields with
      | Some (`String s) -> int_of_string_opt s
      | _ -> None)
  | _ -> None

(* The nested JSON object under [name], for reading fields grouped under a
   sub-record (e.g. [smart_rollup_reveal_activation_level]). *)
let json_obj_field json name =
  match json with
  | `O fields -> List.assoc_opt ~equal:String.equal name fields
  | _ -> None

(** The DAL constants the node reads from L1 at startup: the cryptobox
    [parameters] (so the node's square geometry matches the protocol's),
    [number_of_slots] (the range of slot indices it serves, HLP step 9-c),
    [attestation_lag] (to align a slot's verdict to its committee level
    [published_level + attestation_lag - 1]), [incentives_enable] (whether the
    trap mechanism is active) and [traps_fraction] (the per-line trap
    probability, HLP step 11). *)
type dal_constants = {
  parameters : Cryptobox.parameters;
  number_of_slots : int;
  attestation_lag : int;
  attestation_lags : int list;
      (* The dynamic-lag values [\[1; …; attestation_lag\]]: a slot published at
         [P] may be attested at any [P + lag]. The trap accuser (HLP step 12)
         iterates them to find, per attested block, the published levels whose
         attestations it can denounce, and their [lag_index]. Defaults to the
         single [\[attestation_lag\]] if the list is absent. *)
  incentives_enable : bool;
  traps_fraction : Q.t;
  minimal_block_delay : int option;
      (* Seconds per block ([minimal_block_delay]); [None] if unreadable. Used
         only for a best-effort startup sanity check (see {!Daemon.run}), never
         on a hot path, so its absence must not block startup. *)
  refutation_game_period : int option;
      (* How many levels back a DAL-page refutation can reach:
         [smart_rollup_challenge_window_in_blocks + commitment_period_in_blocks +
         dal_attested_slots_validity_lag] (the KZG node's [get_refutation_game_
         period], src/lib_dal_node/profile_manager.ml). An operator sizes its slot
         retention from this (HLP steps 14-15, {!Window.slot_payload_retention}).
         Best-effort like [minimal_block_delay]: [None] if any smart-rollup
         constant is unreadable, in which case retention falls back to the flat
         non-operator floor rather than blocking startup. *)
}

(** [get_dal_constants cctxt] reads all of {!type:dal_constants} from L1's
    protocol constants in a {e single} RPC. The on-chain DAL constants are
    KZG-shaped (they also carry [number_of_shards]); ZODA ignores that field. *)
let get_dal_constants (cctxt : Tezos_rpc.Context.generic) =
  let open Lwt_result_syntax in
  let* json = cctxt#call_service constants_service ((), "head") () () in
  (* Best-effort, top-level (not under [dal_parametric]); kept out of the
     required-field match below so an unreadable value never blocks startup. *)
  let minimal_block_delay = json_seconds_field json "minimal_block_delay" in
  (* Smart-rollup constants determining how far back a DAL-page refutation reaches
     (see {!type:dal_constants}). [challenge_window] and [commitment_period] are
     top-level [smart_rollup_*] fields; [dal_attested_slots_validity_lag] is nested
     under [smart_rollup_reveal_activation_level]. Best-effort: [None] if any is
     unreadable. *)
  let refutation_game_period =
    let validity_lag =
      match json_obj_field json "smart_rollup_reveal_activation_level" with
      | Some obj -> json_int_field obj "dal_attested_slots_validity_lag"
      | None -> None
    in
    match
      ( json_int_field json "smart_rollup_challenge_window_in_blocks",
        json_int_field json "smart_rollup_commitment_period_in_blocks",
        validity_lag )
    with
    | Some challenge_window, Some commitment_period, Some validity_lag ->
        Some (challenge_window + commitment_period + validity_lag)
    | _ -> None
  in
  let dal =
    match json with
    | `O fields -> List.assoc_opt ~equal:String.equal "dal_parametric" fields
    | _ -> None
  in
  match dal with
  | None -> failwith "L1 constants: missing [dal_parametric]"
  | Some dal -> (
      let field = json_int_field dal in
      match
        ( field "redundancy_factor",
          field "page_size",
          field "slot_size",
          field "number_of_slots",
          field "attestation_lag" )
      with
      | ( Some redundancy_factor,
          Some page_size,
          Some slot_size,
          Some number_of_slots,
          Some attestation_lag ) -> (
          (* [incentives_enable] gates the trap mechanism (HLP step 11) and
             [traps_fraction] is the per-line trap probability the node feeds to
             {!Tezos_crypto_zodal.Trap}. *)
          match
            ( json_bool_field dal "incentives_enable",
              json_q_field dal "traps_fraction" )
          with
          | Some incentives_enable, Some traps_fraction ->
              let attestation_lags =
                match json_int_list_field dal "attestation_lags" with
                | Some (_ :: _ as lags) -> lags
                | _ -> [attestation_lag]
              in
              return
                {
                  parameters =
                    Cryptobox.{redundancy_factor; page_size; slot_size};
                  number_of_slots;
                  attestation_lag;
                  attestation_lags;
                  incentives_enable;
                  traps_fraction;
                  refutation_game_period;
                  minimal_block_delay;
                }
          | _ ->
              failwith
                "L1 constants: [dal_parametric] is missing [incentives_enable] \
                 or [traps_fraction]")
      | _ ->
          failwith
            "L1 constants: [dal_parametric] is missing a required field \
             (redundancy_factor / page_size / slot_size / number_of_slots / \
             attestation_lag)")

(* ── DAL skip-list cells (HLP step 15, Gap 1a) ────────────────────────────────

   A smart-rollup node producing a DAL-page refutation proof walks the protocol's
   confirmed-slots skip list, requesting each cell {e by its [Pointer_hash]} from
   the DAL node (see [refutation_game_helpers.ml]'s [get_cell_from_hash]). To serve
   that walk, the ZODA node tracks — at each finalized block — the cells the
   protocol pushed into the skip list, read here from L1's [skip_list_cells_of_level]
   RPC and cached by {!Skip_list_cell_store}.

   Staying decoupled from [proto_alpha] (cf. the header/constants replicas above),
   the RPC is read as raw JSON. Its protocol output is
   [list (tup2 Pointer_hash.encoding Slots_history.encoding)], i.e. a JSON array of
   [[hash_b58, cell_obj]] pairs (a data-encoding tuple is a JSON array, and a
   [Pointer_hash] is a b58check string in JSON). The node keeps each [cell_obj]
   verbatim, keyed by its [hash_b58] — precisely the JSON the rollup's
   [Dal_proto_client] decodes back with [Slots_history.encoding]. The cell is never
   decoded here (opaque JSON), per the 1a strategy in
   [dal-pq-notes/step-15-refutation-game.md]. *)
let skip_list_cells_of_level_service =
  Tezos_rpc.Service.get_service
    ~description:
      "ZODA DAL confirmed-slots skip-list cells constructed at a given block \
       (raw JSON)."
    ~query:Tezos_rpc.Query.empty
    ~output:Data_encoding.json
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "dal" / "skip_list_cells_of_level")

(* Extract the [(hash_b58, cell_json)] of one [[hash, cell]] JSON tuple; [None] on
   an unexpected shape (a [Pointer_hash] renders as a JSON string — drift from that
   is guarded by the e2e tezt, like the other replicas above). *)
let cell_pair_of_json = function
  | `A [`String hash; cell] -> Some (hash, cell)
  | _ -> None

(** [get_skip_list_cells cctxt ~level] reads the DAL confirmed-slots skip-list
    cells constructed at the block at [level] and returns, for each, its
    [Pointer_hash] (b58check string) paired with the cell's opaque JSON. Empty if
    the level has no cells (DAL not active yet / the context bucket is not
    initialised). [cctxt] must use the JSON media type (see
    {!Rpc_context.make_json}). *)
let get_skip_list_cells (cctxt : Tezos_rpc.Context.generic) ~level =
  let open Lwt_result_syntax in
  let block = Int32.to_string level in
  let* json =
    cctxt#call_service skip_list_cells_of_level_service ((), block) () ()
  in
  match json with
  | `A pairs -> return (List.filter_map cell_pair_of_json pairs)
  | _ -> return []
