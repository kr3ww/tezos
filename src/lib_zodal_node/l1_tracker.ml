(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Reads the ZODA DAL slot headers published on Layer 1.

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
   with [topics] a [list uint16]); the protocol's [Raw_level.rpc_arg] and the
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
       (req "topics" (list uint16)))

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

(* The full publication bundle [{commitment; col_root; proof_digest}] is carried
   by the [dal_publish_commitment] manager operation and is {b not} kept in
   durable storage — the header (and the [published_slot_headers] RPC above)
   retains only the row-root [commitment]. To verify received lines (ZODA step
   8) a node needs [col_root] and [proof_digest], so it recovers the bundle by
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
  incentives_enable : bool;
  traps_fraction : Q.t;
  minimal_block_delay : int option;
      (* Seconds per block ([minimal_block_delay]); [None] if unreadable. Used
         only for a best-effort startup sanity check (see {!Daemon.run}), never
         on a hot path, so its absence must not block startup. *)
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
              return
                {
                  parameters =
                    Cryptobox.{redundancy_factor; page_size; slot_size};
                  number_of_slots;
                  attestation_lag;
                  incentives_enable;
                  traps_fraction;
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
