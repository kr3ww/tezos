(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Gossip data model of the post-quantum (ZODA) DAL node.

    This is the ZODA sibling of {!Tezos_dal_node_lib}'s [Types]: the
    {!Topic}/{!Message_id}/{!Message} (plus {!Peer}/{!Point}/{!Span}/{!Time} and
    P2P metadata) over which the gossipsub worker and the P2P transport are
    instantiated. The taxonomy is fixed from day one (HLP hard constraint #2):

    - a topic is [(slot_index, topic_nb)] where [topic_nb] is abstract — either a
      {e line} ([Row]/[Col] of a given index) or the per-slot {e proof vectors}
      object — so the design's later {e bucketing} ([index] = bucket) needs no
      key change;
    - the wire {!Message} is either the slot's proof vectors [(u, u')] or a whole
      {!Tezos_crypto_zodal.Cryptobox.line}. At step 6b only [Proof_vecs] is
      actually broadcast; lines land in step 7. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type level = int32

type slot_index = int

(* [Cryptobox.line_kind = Row | Col] is a public variant; we add the
   serialisation/ordering glue the gossip layer needs. *)
let line_kind_encoding : Cryptobox.line_kind Data_encoding.t =
  Data_encoding.string_enum [("row", Cryptobox.Row); ("col", Cryptobox.Col)]

let compare_line_kind (a : Cryptobox.line_kind) (b : Cryptobox.line_kind) =
  let rank = function Cryptobox.Row -> 0 | Cryptobox.Col -> 1 in
  Int.compare (rank a) (rank b)

let pp_line_kind fmt (k : Cryptobox.line_kind) =
  Format.pp_print_string
    fmt
    (match k with Cryptobox.Row -> "row" | Col -> "col")

module Topic = struct
  type topic_nb =
    | Line of {kind : Cryptobox.line_kind; index : int}
    | Proof_vecs

  type t = {slot_index : int; topic_nb : topic_nb}

  type topic = t

  let compare_topic_nb a b =
    match (a, b) with
    | Proof_vecs, Proof_vecs -> 0
    | Proof_vecs, Line _ -> -1
    | Line _, Proof_vecs -> 1
    | Line a, Line b ->
        let c = compare_line_kind a.kind b.kind in
        if c <> 0 then c else Int.compare a.index b.index

  let compare t1 t2 =
    let c = Int.compare t1.slot_index t2.slot_index in
    if c <> 0 then c else compare_topic_nb t1.topic_nb t2.topic_nb

  module Cmp = struct
    type nonrec t = t

    let compare = compare
  end

  include Compare.Make (Cmp)
  module Set = Set.Make (Cmp)
  module Map = Map.Make (Cmp)

  let pp fmt {slot_index; topic_nb} =
    match topic_nb with
    | Proof_vecs ->
        Format.fprintf fmt "{ slot_index=%d; proof_vecs }" slot_index
    | Line {kind; index} ->
        Format.fprintf
          fmt
          "{ slot_index=%d; line=%a:%d }"
          slot_index
          pp_line_kind
          kind
          index

  let topic_nb_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"line"
          (Tag 0)
          (obj2 (req "kind" line_kind_encoding) (req "index" int31))
          (function Line {kind; index} -> Some (kind, index) | _ -> None)
          (fun (kind, index) -> Line {kind; index});
        case
          ~title:"proof_vecs"
          (Tag 1)
          unit
          (function Proof_vecs -> Some () | _ -> None)
          (fun () -> Proof_vecs);
      ]

  let encoding : t Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {slot_index; topic_nb} -> (slot_index, topic_nb))
      (fun (slot_index, topic_nb) -> {slot_index; topic_nb})
      (obj2 (req "slot_index" uint8) (req "topic_nb" topic_nb_encoding))
end

module Message_id = struct
  type content =
    | Line_id of {kind : Cryptobox.line_kind; index : int}
    | Proof_vecs_id

  type t = {
    commitment : Cryptobox.commitment;
    level : int32;
    slot_index : int;
    content : content;
  }

  let compare_content a b =
    match (a, b) with
    | Proof_vecs_id, Proof_vecs_id -> 0
    | Proof_vecs_id, Line_id _ -> -1
    | Line_id _, Proof_vecs_id -> 1
    | Line_id a, Line_id b ->
        let c = compare_line_kind a.kind b.kind in
        if c <> 0 then c else Int.compare a.index b.index

  let compare id1 id2 =
    (* Lower level first (older publications handled first), then within a slot. *)
    let c = Int32.compare id1.level id2.level in
    if c <> 0 then c
    else
      let c = Int.compare id1.slot_index id2.slot_index in
      if c <> 0 then c
      else
        let c = compare_content id1.content id2.content in
        if c <> 0 then c
        else Cryptobox.Commitment.compare id1.commitment id2.commitment

  module Cmp = struct
    type nonrec t = t

    let compare = compare
  end

  include Compare.Make (Cmp)
  module Set = Set.Make (Cmp)
  module Map = Map.Make (Cmp)

  let content_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"line"
          (Tag 0)
          (obj2 (req "kind" line_kind_encoding) (req "index" int31))
          (function Line_id {kind; index} -> Some (kind, index) | _ -> None)
          (fun (kind, index) -> Line_id {kind; index});
        case
          ~title:"proof_vecs"
          (Tag 1)
          unit
          (function Proof_vecs_id -> Some () | _ -> None)
          (fun () -> Proof_vecs_id);
      ]

  let encoding : t Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {commitment; level; slot_index; content} ->
        (commitment, level, slot_index, content))
      (fun (commitment, level, slot_index, content) ->
        {commitment; level; slot_index; content})
      (obj4
         (req "commitment" Cryptobox.Commitment.encoding)
         (req "level" int32)
         (req "slot_index" uint8)
         (req "content" content_encoding))

  let pp fmt {commitment; level; slot_index; content} =
    let topic_nb_pp fmt = function
      | Line_id {kind; index} ->
          Format.fprintf fmt "line=%a:%d" pp_line_kind kind index
      | Proof_vecs_id -> Format.pp_print_string fmt "proof_vecs"
    in
    Format.fprintf
      fmt
      "{ level=%ld; slot_index=%d; %a; commitment=%a }"
      level
      slot_index
      topic_nb_pp
      content
      Cryptobox.Commitment.pp
      commitment

  let get_topic {slot_index; content; _} =
    let topic_nb =
      match content with
      | Line_id {kind; index} -> Topic.Line {kind; index}
      | Proof_vecs_id -> Topic.Proof_vecs
    in
    Topic.{slot_index; topic_nb}
end

module Message = struct
  type t = Proof_vecs of Cryptobox.proof_vectors | Line of Cryptobox.line

  let encoding : t Data_encoding.t =
    let open Data_encoding in
    union
      [
        case
          ~title:"proof_vecs"
          (Tag 0)
          Cryptobox.proof_vectors_encoding
          (function Proof_vecs pv -> Some pv | _ -> None)
          (fun pv -> Proof_vecs pv);
        case
          ~title:"line"
          (Tag 1)
          Cryptobox.line_encoding
          (function Line line -> Some line | _ -> None)
          (fun line -> Line line);
      ]

  let pp fmt = function
    | Proof_vecs _ -> Format.pp_print_string fmt "proof_vecs"
    | Line line ->
        Format.fprintf
          fmt
          "line(%a:%d)"
          pp_line_kind
          (Cryptobox.line_kind line)
          (Cryptobox.line_index line)

  module Cmp = struct
    type nonrec t = t

    (* The gossipsub automaton dedups by {!Message_id}; messages only need a
       total order, so we compare their canonical serialisation. *)
    let compare a b =
      Bytes.compare
        (Data_encoding.Binary.to_bytes_exn encoding a)
        (Data_encoding.Binary.to_bytes_exn encoding b)
  end

  include Compare.Make (Cmp)
end

module Peer = struct
  type t = {peer_id : P2p_peer.Id.t; maybe_reachable_point : P2p_point.Id.t}

  module Cmp = struct
    type nonrec t = t

    (* Only the peer id is compared; see the KZG node's [Types.Peer]. *)
    let compare p1 p2 = P2p_peer.Id.compare p1.peer_id p2.peer_id
  end

  include Compare.Make (Cmp)
  module Set = Set.Make (Cmp)
  module Map = Map.Make (Cmp)

  let encoding =
    let open Data_encoding in
    conv
      (fun {peer_id; maybe_reachable_point} -> (peer_id, maybe_reachable_point))
      (fun (peer_id, maybe_reachable_point) -> {peer_id; maybe_reachable_point})
      (obj2
         (req "peer_id" P2p_peer.Id.encoding)
         (req "maybe_reachable_point" P2p_point.Id.encoding))

  let pp fmt {peer_id; maybe_reachable_point} =
    Format.fprintf
      fmt
      "{ peer_id=%a;@,maybe_reachable_point=%a }"
      P2p_peer.Id.pp
      peer_id
      P2p_point.Id.pp
      maybe_reachable_point
end

module Point = struct
  type t = P2p_point.Id.t

  module Cmp = struct
    type nonrec t = t

    let compare p1 p2 = P2p_point.Id.compare p1 p2
  end

  include Compare.Make (Cmp)
  module Set = Set.Make (Cmp)
  module Map = Map.Make (Cmp)

  let pp = P2p_point.Id.pp

  let encoding = P2p_point.Id.encoding
end

let get_value ~__LOC__ func =
  Option.value_f ~default:(fun () ->
      Stdlib.failwith
        (Format.sprintf "%s: Unexpected overflow in %s" __LOC__ func))

module Span = struct
  type t = Ptime.Span.t

  include Compare.Make (Ptime.Span)

  let zero = Ptime.Span.zero

  let to_int_s t = Ptime.Span.to_int_s t |> get_value ~__LOC__ __FUNCTION__

  let to_float_s t = Ptime.Span.to_float_s t

  let of_int_s = Ptime.Span.of_int_s

  let of_float_s f = Ptime.Span.of_float_s f |> get_value ~__LOC__ __FUNCTION__

  let mul span n = to_float_s span *. float n |> of_float_s

  let pp = Ptime.Span.pp

  let encoding : t Data_encoding.t =
    let open Data_encoding in
    (* Limited to 2 bytes, as in the KZG node, to avoid overflows when added to
       {!Time.t} values. *)
    let span_size = 2 in
    check_size span_size
    @@ conv
         (fun span -> to_int_s span)
         (fun span -> of_int_s span)
         (obj1 (req "span" int16))
end

module Time = struct
  type span = Span.t

  type t = Ptime.t

  include Compare.Make (Ptime)

  let pp = Ptime.pp

  let now = Ptime_clock.now

  let add t span = Ptime.add_span t span |> get_value ~__LOC__ __FUNCTION__

  let sub t span = Ptime.sub_span t span |> get_value ~__LOC__ __FUNCTION__

  let to_span = Ptime.to_span

  let encoding = Time.System.encoding
end

module P2P = struct
  module Metadata = struct
    module Peer = struct
      type t = unit

      let encoding = Data_encoding.unit

      let config : t P2p_params.peer_meta_config =
        let empty () = () in
        let score (_ : t) = 1.0 in
        {peer_meta_encoding = encoding; peer_meta_initial = empty; score}
    end

    module Connection = struct
      type t = {
        advertised_net_addr : P2p_addr.t option;
        advertised_net_port : int option;
        is_bootstrap_peer : bool;
      }

      let encoding =
        let open Data_encoding in
        conv
          (fun {advertised_net_addr; advertised_net_port; is_bootstrap_peer} ->
            (advertised_net_addr, advertised_net_port, is_bootstrap_peer))
          (fun (advertised_net_addr, advertised_net_port, is_bootstrap_peer) ->
            {advertised_net_addr; advertised_net_port; is_bootstrap_peer})
          (obj3
             (opt "advertised_net_addr" P2p_addr.encoding)
             (opt "advertised_net_port" uint16)
             (req "is_bootstrap_peer" bool))

      let config cfg : t P2p_params.conn_meta_config =
        P2p_params.
          {
            conn_meta_encoding = encoding;
            private_node = (fun _cfg -> false);
            conn_meta_value = (fun () -> cfg);
          }
    end
  end

  module Peer = struct
    module Info = struct
      type t = (Metadata.Peer.t, Metadata.Connection.t) P2p_peer.Info.t

      let encoding =
        P2p_peer.Info.encoding
          Metadata.Peer.encoding
          Metadata.Connection.encoding
    end
  end
end
