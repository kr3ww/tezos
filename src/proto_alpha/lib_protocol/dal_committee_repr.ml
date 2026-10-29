(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Pure core of the ZODA DAL committee assignment (step 9). Operates on the
   topic-index space [0, number_of_topics) and on commitments; no context. See
   dal-pq-notes/step-9a-topic-assignment.md and step-9b-line-assignment.md. *)

module Topic_map = Map.Make (Compare.Int)

(* Deterministic, well-distributed ranking value for [bytes ‖ index]. *)
let rank_key prefix index =
  Raw_hashes.blake2b
    (Bytes.cat
       prefix
       (Data_encoding.Binary.to_bytes_exn Data_encoding.int31 index))

(* Total order on ranked [(index, hash)] pairs: by hash, ties broken by index. *)
let compare_ranked (i1, h1) (i2, h2) =
  let c = Compare.Bytes.compare h1 h2 in
  if Compare.Int.(c <> 0) then c else Compare.Int.compare i1 i2

(* [topics_count ~number_of_topics ~k ~total_stake_weight stake_weight] is
   [min (number_of_topics, ceil (k * stake_weight * number_of_topics /
   total_stake_weight))], over [Z] to avoid overflow. It is [>= 1] whenever
   [stake_weight > 0] (the small-baker floor) and [0] for null stake. *)
let topics_count ~number_of_topics ~k ~total_stake_weight stake_weight =
  if
    Compare.Int64.(total_stake_weight <= 0L)
    || Compare.Int64.(stake_weight <= 0L)
  then 0
  else
    let num =
      Z.mul
        (Z.mul (Z.of_int k) (Z.of_int64 stake_weight))
        (Z.of_int number_of_topics)
    in
    let den = Z.of_int64 total_stake_weight in
    Compare.Int.min number_of_topics (Z.to_int (Z.cdiv num den))

(* The [count] topic indices in [0, number_of_topics) with the smallest rank key
   for [pkh], in increasing order. *)
let topics_of_delegate ~number_of_topics ~count pkh =
  if Compare.Int.(count <= 0) then []
  else
    let prefix =
      Data_encoding.Binary.to_bytes_exn Signature.Public_key_hash.encoding pkh
    in
    let rec build acc i =
      if Compare.Int.(i < 0) then acc
      else build ((i, rank_key prefix i) :: acc) (i - 1)
    in
    build [] (number_of_topics - 1)
    |> List.sort compare_ranked
    |> List.filteri (fun rank _ -> Compare.Int.(rank < count))
    |> List.map fst
    |> List.sort Compare.Int.compare

(* Per-cycle topic assignment (step 9-a). Each delegate independently selects the
   [ceil (k * stake_fraction * number_of_topics)] topic indices with the smallest
   [blake2b (pkh ‖ index)]: exact size (small-baker floor), maximal stability (a
   delegate's set depends only on its pkh and size), stateless. *)
let assign_topics ~number_of_topics ~k ~total_stake_weight delegates =
  List.map
    (fun (pkh, stake_weight) ->
      let count =
        topics_count ~number_of_topics ~k ~total_stake_weight stake_weight
      in
      (pkh, topics_of_delegate ~number_of_topics ~count pkh))
    delegates

(* Per-slot permutation [pi] of the topic-index space [0, number_of_topics)
   (step 9-b), as a function [topic index -> topic index]. Built by ranking topic
   indices by [blake2b (commitment ‖ index)] (the rank is the image), so it is a
   bijection by construction; redrawn per slot, so the sampled set is
   unpredictable until the slot is committed.

   At [lines_per_topic = 1] the topic index is the line index, so [pi] is the
   line permutation; with bucketing it permutes buckets and a separate expansion
   (not yet materialised) maps each to its lines.

   Known debt: [pi = H(commitment)] is grindable by the producer (it picks the
   commitment); closing this needs an L1 post-inclusion beacon (design.md §4). *)
let topic_permutation commitment ~number_of_topics =
  (* Seeded by the *whole* commitment [row_root ‖ col_root] (design.md §4:
     π = H(commitment)), so π redraws whenever either root changes. Must stay
     byte-identical to the DAL node's replica [Topic_permutation.permutation]
     (src/lib_zodal_node): same root order, same [Line_root.to_bytes], same
     [rank_key]. The [line_assignment] RPC cross-check (tezt zodal.ml) guards the
     lock-step. *)
  let prefix =
    Bytes.cat
      (Dal_zodal.Line_root.to_bytes
         commitment.Zodal_slot_repr.Commitment.row_root)
      (Dal_zodal.Line_root.to_bytes
         commitment.Zodal_slot_repr.Commitment.col_root)
  in
  let rec topics acc i =
    if Compare.Int.(i < 0) then acc
    else topics ((i, rank_key prefix i) :: acc) (i - 1)
  in
  let order = List.sort compare_ranked (topics [] (number_of_topics - 1)) in
  let _, perm =
    List.fold_left
      (fun (rank, perm) (i, _) -> (rank + 1, Topic_map.add i rank perm))
      (0, Topic_map.empty)
      order
  in
  fun i -> Option.value (Topic_map.find_opt i perm) ~default:i

(* ── Option B: stateful minimal-churn rebalance ────────────────────────────

   An alternative to the stateless {!assign_topics} above. Instead of each
   delegate independently taking its top-[ceil] indices (per-index coverage only
   [≈ Poisson(k)], so some topics get zero owners at small [k]), the committee is
   a bipartite assignment where every topic is owned by *exactly* [k] distinct
   delegates (exact coverage — no holes for any [k]) and a delegate owns [t_d]
   indices, a stake-proportional apportionment of the [k * number_of_topics]
   owner-slots with a floor of [1] and a cap of [number_of_topics].

   It is stateful: [rebalance_topics ~prev] derives the new assignment from the
   previous cycle's and the new stakes, moving a (near-)minimal number of
   (index, delegate) bindings — keep best-ranked owned indices, greedily fill the
   freed slots, then a successive-shortest-path min-cost-flow repair for whatever
   the greedy strands. Costs are integer churn counts, so it is deterministic and
   bit-identical across nodes — required, since it is consensus state. Index-keyed
   working state uses [FallbackArray] (the native [Array] is a restricted shim in
   the protocol environment). *)

type error += Dal_topic_rebalance_infeasible of {reason : string}

let () =
  register_error_kind
    `Permanent
    ~id:"dal.topic_rebalance_infeasible"
    ~title:"ZODA DAL line-topic rebalance infeasible"
    ~description:
      "The per-cycle ZODA line-topic assignment could not be computed for the \
       given parameters and stake distribution."
    ~pp:(fun ppf reason ->
      Format.fprintf ppf "ZODA DAL line-topic rebalance infeasible: %s" reason)
    Data_encoding.(obj1 (req "reason" (string Plain)))
    (function
      | Dal_topic_rebalance_infeasible {reason} -> Some reason | _ -> None)
    (fun reason -> Dal_topic_rebalance_infeasible {reason})

let infeasible fmt =
  Format.kasprintf
    (fun reason ->
      Result_syntax.tzfail (Dal_topic_rebalance_infeasible {reason}))
    fmt

(* An internal invariant of {!rebalance_topics} was violated — distinct from the
   parameter-driven {!Dal_topic_rebalance_infeasible} above. For any input that
   passes the {!target_sizes} preconditions the instance is always realizable
   (see dal-pq-notes/step-9a-topic-assignment.md §2.2), so this can only fire on a
   logic error; the cycle-boundary caller fails-stop on it rather than silently
   degrading to an empty committee, which would be far harder to diagnose. *)
type error += Dal_topic_rebalance_internal_error of {reason : string}

let () =
  register_error_kind
    `Permanent
    ~id:"dal.topic_rebalance_internal_error"
    ~title:"ZODA DAL line-topic rebalance internal error"
    ~description:
      "An internal invariant of the ZODA line-topic rebalance was violated; \
       this indicates a bug in the assignment algorithm, not a bad parameter."
    ~pp:(fun ppf reason ->
      Format.fprintf
        ppf
        "ZODA DAL line-topic rebalance internal error: %s"
        reason)
    Data_encoding.(obj1 (req "reason" (string Plain)))
    (function
      | Dal_topic_rebalance_internal_error {reason} -> Some reason | _ -> None)
    (fun reason -> Dal_topic_rebalance_internal_error {reason})

let internal_error fmt =
  Format.kasprintf
    (fun reason ->
      Result_syntax.tzfail (Dal_topic_rebalance_internal_error {reason}))
    fmt

let assignment_encoding =
  (* [int31], not [uint16]: a topic index ranges over [\[0, number_of_topics)],
     and [number_of_topics] can exceed 65535 for large slot geometries (design.md
     §4 discusses 16 MB slots). A [uint16] would raise on the storage write at the
     cycle boundary — i.e. halt block application — once the geometry grows. *)
  Data_encoding.(
    list
      (obj2
         (req "delegate" Implicit_account_repr.encoding)
         (req "topics" (list int31))))

(* Ranking value for [(delegate, index)] (lower = more preferred), reusing the
   module's [rank_key] with the delegate's encoding as the prefix. *)
let delegate_topic_rank delegate index =
  rank_key
    (Data_encoding.Binary.to_bytes_exn Implicit_account_repr.encoding delegate)
    index

(* Deterministic per-delegate tie-break key, independent of any index. *)
let delegate_key delegate =
  Raw_hashes.blake2b
    (Data_encoding.Binary.to_bytes_exn Implicit_account_repr.encoding delegate)

(* [take n l] is the first [n] elements of [l] (all of [l] if shorter). *)
let take n l =
  let rec aux acc n = function
    | x :: tl when Compare.Int.(n > 0) -> aux (x :: acc) (n - 1) tl
    | _ -> List.rev acc
  in
  aux [] n l

(* [indices_by_rank delegate indices] sorts [indices] by the delegate's
   preference order (best first). *)
let indices_by_rank delegate indices =
  List.map (fun j -> (j, delegate_topic_rank delegate j)) indices
  |> List.sort compare_ranked |> List.map fst

(* Working record for the size apportionment. *)
type apportion = {
  delegate : Implicit_account_repr.t;
  stake : int64;
  rem : Z.t;  (** fractional remainder, for largest-remainder ranking *)
  key : Bytes.t;  (** [blake2b delegate], deterministic tie-break *)
  mutable size : int;
}

let target_sizes ~number_of_topics ~k ~total_stake_weight delegates =
  let open Result_syntax in
  if Compare.Int.(number_of_topics <= 0) || Compare.Int.(k <= 0) then
    infeasible
      "number_of_topics (%d) and k (%d) must be positive"
      number_of_topics
      k
  else
    let positive =
      List.filter (fun (_, sw) -> Compare.Int64.(sw > 0L)) delegates
    in
    let v = List.length positive in
    let slots = k * number_of_topics in
    if Compare.Int.(v = 0) then return []
    else if Compare.Int64.(total_stake_weight <= 0L) then
      infeasible
        "total stake weight is non-positive (%Ld) with %d positive delegate(s)"
        total_stake_weight
        v
    else if Compare.Int.(v < k) then
      infeasible
        "%d positive-stake delegate(s) < coverage factor k = %d: cannot give \
         every line-topic k distinct owners"
        v
        k
    else if Compare.Int.(v > slots) then
      infeasible
        "%d positive-stake delegate(s) > %d owner-slots (k * \
         number_of_topics): cannot guarantee a topic per delegate; raise \
         number_of_topics or k"
        v
        slots
    else
      (* Floor: one slot each. Apportion the [remaining] by largest remainder. *)
      let remaining = slots - v in
      let total_z = Z.of_int64 total_stake_weight in
      let apportions =
        List.map
          (fun (delegate, sw) ->
            let num = Z.mul (Z.of_int remaining) (Z.of_int64 sw) in
            {
              delegate;
              stake = sw;
              rem = Z.rem num total_z;
              key = delegate_key delegate;
              size = 1 + Z.to_int (Z.div num total_z);
            })
          positive
      in
      let distributed =
        List.fold_left (fun acc a -> acc + (a.size - 1)) 0 apportions
      in
      let leftover = remaining - distributed in
      let cmp_rem a b =
        let c = Z.compare b.rem a.rem in
        if Compare.Int.(c <> 0) then c
        else
          let c = Compare.Bytes.compare a.key b.key in
          if Compare.Int.(c <> 0) then c
          else Implicit_account_repr.compare a.delegate b.delegate
      in
      List.iteri
        (fun i a -> if Compare.Int.(i < leftover) then a.size <- a.size + 1)
        (List.sort cmp_rem apportions) ;
      (* Cap at [number_of_topics]; redistribute the overflow to the
         largest-stake delegates that still have room ([v >= k] guarantees enough
         room). *)
      let overflow = ref 0 in
      List.iter
        (fun a ->
          if Compare.Int.(a.size > number_of_topics) then (
            overflow := !overflow + (a.size - number_of_topics) ;
            a.size <- number_of_topics))
        apportions ;
      let cmp_stake a b =
        let c = Compare.Int64.compare b.stake a.stake in
        if Compare.Int.(c <> 0) then c
        else
          let c = Compare.Bytes.compare a.key b.key in
          if Compare.Int.(c <> 0) then c
          else Implicit_account_repr.compare a.delegate b.delegate
      in
      let by_stake = List.sort cmp_stake apportions in
      let rec redistribute () =
        if Compare.Int.(!overflow <= 0) then ()
        else
          let progressed = ref false in
          List.iter
            (fun a ->
              if
                Compare.Int.(!overflow > 0)
                && Compare.Int.(a.size < number_of_topics)
              then (
                a.size <- a.size + 1 ;
                decr overflow ;
                progressed := true))
            by_stake ;
          if !progressed then redistribute ()
      in
      redistribute () ;
      let final_sum = List.fold_left (fun acc a -> acc + a.size) 0 apportions in
      if Compare.Int.(!overflow > 0) || Compare.Int.(final_sum <> slots) then
        infeasible
          "apportionment failed to place %d owner-slots (sum %d, residual \
           overflow %d)"
          slots
          final_sum
          !overflow
      else return (List.map (fun a -> (a.delegate, a.size)) apportions)

(* Working record for the rebalance. [owned] is the delegate's current owner set
   (warm-started to the kept previous indices, then grown to its target);
   [prev_owned] is its full previous-cycle set, used to prefer breaking
   non-previous bindings when a relocation is forced. [id] indexes the
   min-cost-flow search arrays. *)
type del = {
  id : int;
  delegate : Implicit_account_repr.t;
  prev_owned : int list;
  mutable owned : int list;
  mutable need : int;
}

let dummy_del =
  {
    id = -1;
    delegate = Implicit_account_repr.zero;
    prev_owned = [];
    owned = [];
    need = 0;
  }

let rebalance_topics ~number_of_topics ~k ~prev delegates =
  let open Result_syntax in
  (* Canonical delegate order. The min-cost search breaks equal-cost ties by the
     working [id], which is assigned in input order, so a non-canonical input
     order would make the (consensus-critical, bit-identical-across-nodes)
     assignment depend on the caller's ordering. Sorting by delegate here makes
     [rebalance_topics] order-independent by construction. *)
  let delegates =
    List.sort
      (fun (d1, _) (d2, _) -> Implicit_account_repr.compare d1 d2)
      delegates
  in
  let total =
    List.fold_left
      (fun acc (_, sw) ->
        if Compare.Int64.(sw > 0L) then Int64.add acc sw else acc)
      0L
      delegates
  in
  let* targets =
    target_sizes ~number_of_topics ~k ~total_stake_weight:total delegates
  in
  if List.is_empty targets then return []
  else
    let prev_owned_of delegate =
      match
        List.find_opt
          (fun (p, _) -> Implicit_account_repr.equal p delegate)
          prev
      with
      | Some (_, idxs) ->
          List.filter
            (fun j -> Compare.Int.(j >= 0 && j < number_of_topics))
            idxs
      | None -> []
    in
    let cov = FallbackArray.make number_of_topics 0 in
    let assigned_at = FallbackArray.make number_of_topics [] in
    (* Keep / shed: warm-start each delegate with the best-ranked [min (t, owned)]
       of its previous indices. *)
    let dels =
      List.mapi
        (fun id (delegate, t) ->
          let prev_owned = prev_owned_of delegate in
          let kept =
            take
              (Compare.Int.min t (List.length prev_owned))
              (indices_by_rank delegate prev_owned)
          in
          let d =
            {
              id;
              delegate;
              prev_owned;
              owned = kept;
              need = t - List.length kept;
            }
          in
          List.iter
            (fun j ->
              FallbackArray.set cov j (FallbackArray.get cov j + 1) ;
              FallbackArray.set
                assigned_at
                j
                (d :: FallbackArray.get assigned_at j))
            kept ;
          d)
        targets
    in
    let v = List.length dels in
    let dels_fa = FallbackArray.make v dummy_del in
    List.iter (fun d -> FallbackArray.set dels_fa d.id d) dels ;
    if FallbackArray.fold (fun acc c -> acc || Compare.Int.(c > k)) cov false
    then
      internal_error "previous assignment over-covers some index (> k = %d)" k
    else
      let do_assign d j =
        FallbackArray.set cov j (FallbackArray.get cov j + 1) ;
        d.owned <- j :: d.owned ;
        FallbackArray.set assigned_at j (d :: FallbackArray.get assigned_at j)
      in
      let release d j =
        FallbackArray.set cov j (FallbackArray.get cov j - 1) ;
        d.owned <- List.filter (fun j' -> Compare.Int.(j' <> j)) d.owned ;
        FallbackArray.set
          assigned_at
          j
          (List.filter
             (fun d' ->
               not (Implicit_account_repr.equal d'.delegate d.delegate))
             (FallbackArray.get assigned_at j))
      in
      (* [d] may take index [j] iff it does not already own it. *)
      let eligible_for d j =
        not (List.mem ~equal:Compare.Int.equal j d.owned)
      in
      (* Greedy pass, most-constrained delegate first. *)
      let risers =
        List.filter (fun d -> Compare.Int.(d.need > 0)) dels
        |> List.sort (fun d1 d2 ->
               let c = Compare.Int.compare d2.need d1.need in
               if Compare.Int.(c <> 0) then c
               else Implicit_account_repr.compare d1.delegate d2.delegate)
      in
      List.iter
        (fun d ->
          let eligible = ref [] in
          for j = number_of_topics - 1 downto 0 do
            if Compare.Int.(FallbackArray.get cov j < k) && eligible_for d j
            then
              eligible :=
                (j, FallbackArray.get cov j, delegate_topic_rank d.delegate j)
                :: !eligible
          done ;
          let chosen =
            List.sort
              (fun (j1, c1, h1) (j2, c2, h2) ->
                let c = Compare.Int.compare c1 c2 in
                if Compare.Int.(c <> 0) then c
                else
                  let c = Compare.Bytes.compare h1 h2 in
                  if Compare.Int.(c <> 0) then c else Compare.Int.compare j1 j2)
              !eligible
            |> take d.need
          in
          List.iter (fun (j, _, _) -> do_assign d j) chosen ;
          d.need <- d.need - List.length chosen)
        risers ;
      (* Min-cost-flow (successive shortest augmenting paths) repair: route each
         stranded unit to a free slot along a minimum-churn-cost path. Passing
         through a full index displaces an owner (re-placed recursively) at cost
         1 if it breaks a previous-cycle binding, 0 otherwise. *)
      let is_prev d j = List.mem ~equal:Compare.Int.equal j d.prev_owned in
      (* A path cost is the number of broken previous bindings, at most the total
         number of bindings [k * number_of_topics]; use one more as "infinity". *)
      let big = (k * number_of_topics) + 1 in
      let augment d0 =
        let dist = FallbackArray.make v big in
        let pred = FallbackArray.make v None in
        let settled = FallbackArray.make v false in
        FallbackArray.set dist d0.id 0 ;
        let terminal = ref None in
        let continue = ref true in
        while !continue do
          let u = ref (-1) and best = ref big in
          for i = 0 to v - 1 do
            if
              (not (FallbackArray.get settled i))
              && Compare.Int.(FallbackArray.get dist i < !best)
            then (
              best := FallbackArray.get dist i ;
              u := i)
          done ;
          if Compare.Int.(!u < 0) then continue := false
          else
            let du = FallbackArray.get dels_fa !u in
            FallbackArray.set settled !u true ;
            let free_idx = ref (-1) in
            for j = 0 to number_of_topics - 1 do
              if eligible_for du j then
                if Compare.Int.(FallbackArray.get cov j < k) then (
                  if Compare.Int.(!free_idx < 0) then free_idx := j)
                else
                  List.iter
                    (fun d' ->
                      if
                        not
                          (Implicit_account_repr.equal d'.delegate du.delegate)
                      then
                        let c = if is_prev d' j then 1 else 0 in
                        let alt = FallbackArray.get dist du.id + c in
                        if Compare.Int.(alt < FallbackArray.get dist d'.id) then (
                          FallbackArray.set dist d'.id alt ;
                          FallbackArray.set pred d'.id (Some (j, du.id))))
                    (FallbackArray.get assigned_at j)
            done ;
            if Compare.Int.(!free_idx >= 0) then (
              terminal := Some (du, !free_idx) ;
              continue := false)
        done ;
        match !terminal with
        | None -> false
        | Some (term, jf) ->
            do_assign term jf ;
            let cur = ref term in
            let stop = ref false in
            while not !stop do
              match FallbackArray.get pred !cur.id with
              | None -> stop := true
              | Some (j, parent_id) ->
                  release !cur j ;
                  let parent = FallbackArray.get dels_fa parent_id in
                  do_assign parent j ;
                  cur := parent
            done ;
            true
      in
      let repair_ok =
        List.fold_left
          (fun ok d ->
            let rec loop ok =
              if not ok then false
              else if Compare.Int.(d.need <= 0) then true
              else if augment d then (
                d.need <- d.need - 1 ;
                loop true)
              else false
            in
            loop ok)
          true
          dels
      in
      if not repair_ok then
        internal_error
          "no feasible placement of the freed owner-slots was found (the new \
           targets are not realizable from the previous assignment)"
      else
        let leftover_need = List.fold_left (fun acc d -> acc + d.need) 0 dels in
        if Compare.Int.(leftover_need <> 0) then
          internal_error "fill left %d unsatisfied owner-slot(s)" leftover_need
        else
          let assignment =
            List.map
              (fun d -> (d.delegate, List.sort Compare.Int.compare d.owned))
              dels
          in
          (* Post-condition: every index covered exactly [k] times. *)
          let check = FallbackArray.make number_of_topics 0 in
          List.iter
            (fun (_, idxs) ->
              List.iter
                (fun j ->
                  FallbackArray.set check j (FallbackArray.get check j + 1))
                idxs)
            assignment ;
          if
            FallbackArray.fold
              (fun acc c -> acc || Compare.Int.(c <> k))
              check
              false
          then
            internal_error
              "post-condition violated: some index is not covered exactly k = \
               %d times"
              k
          else return assignment
