open BinInt
open Datatypes
open OpCmpTypes

(** val cmp_lexico : comparison -> (unit -> comparison) -> comparison **)

let cmp_lexico c f =
  match c with
  | Eq -> f ()
  | _ -> c

(** val cmp_list_Z : int list -> int list -> comparison **)

let rec cmp_list_Z l1 l2 =
  match l1 with
  | [] -> (match l2 with
           | [] -> Eq
           | _ :: _ -> Lt)
  | h1 :: t1 ->
    (match l2 with
     | [] -> Gt
     | h2 :: t2 -> cmp_lexico (Z.compare h1 h2) (fun _ -> cmp_list_Z t1 t2))

(** val compare_pass : pass -> pass -> comparison **)

let compare_pass p1 p2 =
  Z.compare (pass_rank p1) (pass_rank p2)

(** val compare_round_infos : round_infos -> round_infos -> comparison **)

let compare_round_infos r1 r2 =
  cmp_lexico (Z.compare r1.ri_level r2.ri_level) (fun _ ->
    Z.compare r1.ri_round r2.ri_round)

(** val compare_consensus_weight : weight -> weight -> comparison **)

let compare_consensus_weight w1 w2 =
  let cr = compare_round_infos (consensus_round w1) (consensus_round w2) in
  (match cr with
   | Eq ->
     let ct = Z.compare (consensus_tier w1) (consensus_tier w2) in
     (match ct with
      | Eq ->
        (match w1 with
         | W_attestation (_, s1, d1) ->
           (match w2 with
            | W_attestation (_, s2, d2) ->
              cmp_lexico (Z.compare s2 s1) (fun _ -> Z.compare d1 d2)
            | _ -> Eq)
         | W_preattestation (_, s1) ->
           (match w2 with
            | W_preattestation (_, s2) -> Z.compare s2 s1
            | _ -> Eq)
         | W_aggregate (_, c1) ->
           (match w2 with
            | W_aggregate (_, c2) -> cmp_list_Z c1 c2
            | _ -> Eq)
         | _ -> Eq)
      | _ -> ct)
   | _ -> cr)

(** val compare_vote_weight : weight -> weight -> comparison **)

let compare_vote_weight w1 w2 =
  let vt = Z.compare (vote_tier w1) (vote_tier w2) in
  (match vt with
   | Eq ->
     (match w1 with
      | W_proposals (p1, s1) ->
        (match w2 with
         | W_proposals (p2, s2) ->
           cmp_lexico (Z.compare p1 p2) (fun _ -> cmp_list_Z s1 s2)
         | _ -> Eq)
      | W_ballot (p1, s1) ->
        (match w2 with
         | W_ballot (p2, s2) ->
           cmp_lexico (Z.compare p1 p2) (fun _ -> cmp_list_Z s1 s2)
         | _ -> Eq)
      | _ -> Eq)
   | _ -> vt)

(** val compare_anonymous_weight : weight -> weight -> comparison **)

let compare_anonymous_weight w1 w2 =
  let at_ = Z.compare (anon_tier w1) (anon_tier w2) in
  (match at_ with
   | Eq ->
     (match w1 with
      | W_double_consensus ri1 ->
        (match w2 with
         | W_double_consensus ri2 -> compare_round_infos ri1 ri2
         | _ -> Eq)
      | W_double_baking (ri1, h1) ->
        (match w2 with
         | W_double_baking (ri2, h2) ->
           cmp_lexico (compare_round_infos ri1 ri2) (fun _ ->
             cmp_list_Z h1 h2)
         | _ -> Eq)
      | W_dal_entrapment (l1, d1) ->
        (match w2 with
         | W_dal_entrapment (l2, d2) ->
           cmp_lexico (Z.compare l1 l2) (fun _ -> Z.compare d1 d2)
         | _ -> Eq)
      | W_vdf r1 -> (match w2 with
                     | W_vdf r2 -> cmp_list_Z r1 r2
                     | _ -> Eq)
      | W_seed_nonce l1 ->
        (match w2 with
         | W_seed_nonce l2 -> Z.compare l1 l2
         | _ -> Eq)
      | W_activate p1 ->
        (match w2 with
         | W_activate p2 -> cmp_list_Z p1 p2
         | _ -> Eq)
      | W_drain_delegate p1 ->
        (match w2 with
         | W_drain_delegate p2 -> cmp_list_Z p1 p2
         | _ -> Eq)
      | _ -> Eq)
   | _ -> at_)

(** val compare_manager_weight : weight -> weight -> comparison **)

let compare_manager_weight w1 w2 =
  match w1 with
  | W_manager (f1, g1, s1) ->
    (match w2 with
     | W_manager (f2, g2, s2) ->
       cmp_lexico (Z.compare (Z.mul f1 g2) (Z.mul f2 g1)) (fun _ ->
         cmp_list_Z s1 s2)
     | _ -> Eq)
  | _ -> Eq

(** val compare_operation_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_operation_weight ow1 ow2 =
  let p1 = ow1.ow_pass in
  let p2 = ow2.ow_pass in
  (match p1 with
   | Consensus ->
     (match p2 with
      | Consensus -> compare_consensus_weight ow1.ow_weight ow2.ow_weight
      | _ -> compare_pass p1 p2)
   | Voting ->
     (match p2 with
      | Voting -> compare_vote_weight ow1.ow_weight ow2.ow_weight
      | _ -> compare_pass p1 p2)
   | Anonymous ->
     (match p2 with
      | Anonymous -> compare_anonymous_weight ow1.ow_weight ow2.ow_weight
      | _ -> compare_pass p1 p2)
   | Manager ->
     (match p2 with
      | Manager -> compare_manager_weight ow1.ow_weight ow2.ow_weight
      | _ -> compare_pass p1 p2)
   | Noop -> (match p2 with
              | Noop -> Eq
              | _ -> compare_pass p1 p2))
