
type comparison =
| Eq
| Lt
| Gt

module Nat =
 struct
  (** val compare : int -> int -> comparison **)

  let rec compare = fun n m -> if n=m then Eq else if n<m then Lt else Gt
 end

module Pos =
 struct
  (** val succ : int -> int **)

  let rec succ x =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p -> (fun p->2*p) (succ p))
      (fun p -> (fun p->1+2*p) p)
      (fun _ -> (fun p->2*p) 1)
      x

  (** val add : int -> int -> int **)

  let rec add x y =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->2*p) (add_carry p q))
        (fun q -> (fun p->1+2*p) (add p q))
        (fun _ -> (fun p->2*p) (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->1+2*p) (add p q))
        (fun q -> (fun p->2*p) (add p q))
        (fun _ -> (fun p->1+2*p) p)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->2*p) (succ q))
        (fun q -> (fun p->1+2*p) q)
        (fun _ -> (fun p->2*p) 1)
        y)
      x

  (** val add_carry : int -> int -> int **)

  and add_carry x y =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->1+2*p) (add_carry p q))
        (fun q -> (fun p->2*p) (add_carry p q))
        (fun _ -> (fun p->1+2*p) (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->2*p) (add_carry p q))
        (fun q -> (fun p->1+2*p) (add p q))
        (fun _ -> (fun p->2*p) (succ p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (fun p->1+2*p) (succ q))
        (fun q -> (fun p->2*p) (succ q))
        (fun _ -> (fun p->1+2*p) 1)
        y)
      x

  (** val mul : int -> int -> int **)

  let rec mul x y =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p -> add y ((fun p->2*p) (mul p y)))
      (fun p -> (fun p->2*p) (mul p y))
      (fun _ -> y)
      x

  (** val compare_cont : comparison -> int -> int -> comparison **)

  let rec compare_cont r x y =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> compare_cont r p q)
        (fun q -> compare_cont Gt p q)
        (fun _ -> Gt)
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> compare_cont Lt p q)
        (fun q -> compare_cont r p q)
        (fun _ -> Gt)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun _ -> Lt)
        (fun _ -> Lt)
        (fun _ -> r)
        y)
      x

  (** val compare : int -> int -> comparison **)

  let compare =
    compare_cont Eq
 end

module Z =
 struct
  (** val mul : int -> int -> int **)

  let mul = ( * )

  (** val compare : int -> int -> comparison **)

  let compare = fun x y -> if x=y then Eq else if x<y then Lt else Gt

  (** val leb : int -> int -> bool **)

  let leb x y =
    match compare x y with
    | Gt -> false
    | _ -> true
 end

(** val pass_consensus : int **)

let pass_consensus =
  0

(** val pass_voting : int **)

let pass_voting =
  Stdlib.Int.succ 0

(** val pass_anonymous : int **)

let pass_anonymous =
  Stdlib.Int.succ (Stdlib.Int.succ 0)

(** val pass_manager : int **)

let pass_manager =
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0))

(** val pass_noop : int **)

let pass_noop =
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))

type operation_weight =
| OW_preattestation of int * int * int
| OW_attestation of int * int * int * int
| OW_aggregate of int * int * int list
| OW_proposals of int * int list
| OW_ballot of int * int list
| OW_double_consensus of int * int
| OW_double_baking of int * int * int list
| OW_dal_entrapment of int * int
| OW_vdf_revelation of int list
| OW_seed_nonce of int
| OW_activate_account of int list
| OW_drain_delegate of int list
| OW_manager of int * int * int list
| OW_noop

(** val pass_of : operation_weight -> int **)

let pass_of = function
| OW_preattestation (_, _, _) -> pass_consensus
| OW_attestation (_, _, _, _) -> pass_consensus
| OW_aggregate (_, _, _) -> pass_consensus
| OW_proposals (_, _) -> pass_voting
| OW_ballot (_, _) -> pass_voting
| OW_manager (_, _, _) -> pass_manager
| OW_noop -> pass_noop
| _ -> pass_anonymous

(** val cmp_nat : int -> int -> comparison **)

let cmp_nat =
  Nat.compare

(** val cmp_Z : int -> int -> comparison **)

let cmp_Z =
  Z.compare

(** val cmp_reverse : comparison -> comparison **)

let cmp_reverse = function
| Eq -> Eq
| Lt -> Gt
| Gt -> Lt

(** val cmp_lexico : comparison -> comparison -> comparison **)

let cmp_lexico c1 c2 =
  match c1 with
  | Eq -> c2
  | _ -> c1

(** val cmp_list_Z : int list -> int list -> comparison **)

let rec cmp_list_Z l1 l2 =
  match l1 with
  | [] -> (match l2 with
           | [] -> Eq
           | _ :: _ -> Lt)
  | h1 :: t1 ->
    (match l2 with
     | [] -> Gt
     | h2 :: t2 -> cmp_lexico (cmp_Z h1 h2) (cmp_list_Z t1 t2))

(** val cmp_list_nat : int list -> int list -> comparison **)

let rec cmp_list_nat l1 l2 =
  match l1 with
  | [] -> (match l2 with
           | [] -> Eq
           | _ :: _ -> Lt)
  | h1 :: t1 ->
    (match l2 with
     | [] -> Gt
     | h2 :: t2 -> cmp_lexico (cmp_nat h1 h2) (cmp_list_nat t1 t2))

(** val cmp_round_infos : int -> int -> int -> int -> comparison **)

let cmp_round_infos l1 r1 l2 r2 =
  cmp_lexico (cmp_Z l1 l2) (cmp_Z r1 r2)

(** val compare_consensus_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_consensus_weight w1 w2 =
  match w1 with
  | OW_preattestation (l1, r1, s1) ->
    (match w2 with
     | OW_preattestation (l2, r2, s2) ->
       cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_reverse (cmp_nat s1 s2))
     | OW_attestation (l2, r2, _, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Lt
                                               | _ -> c)
     | OW_aggregate (l2, r2, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Lt
                                               | _ -> c)
     | _ -> Eq)
  | OW_attestation (l1, r1, s1, d1) ->
    (match w2 with
     | OW_preattestation (l2, r2, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Gt
                                               | _ -> c)
     | OW_attestation (l2, r2, s2, d2) ->
       cmp_lexico
         (cmp_lexico (cmp_round_infos l1 r1 l2 r2)
           (cmp_reverse (cmp_nat s1 s2)))
         (cmp_nat d1 d2)
     | OW_aggregate (l2, r2, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Lt
                                               | _ -> c)
     | _ -> Eq)
  | OW_aggregate (l1, r1, c1) ->
    (match w2 with
     | OW_preattestation (l2, r2, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Gt
                                               | _ -> c)
     | OW_attestation (l2, r2, _, _) ->
       let c = cmp_round_infos l1 r1 l2 r2 in (match c with
                                               | Eq -> Gt
                                               | _ -> c)
     | OW_aggregate (l2, r2, c2) ->
       cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_list_nat c1 c2)
     | _ -> Eq)
  | _ -> Eq

(** val compare_vote_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_vote_weight w1 w2 =
  match w1 with
  | OW_proposals (p1, s1) ->
    (match w2 with
     | OW_proposals (p2, s2) -> cmp_lexico (cmp_Z p1 p2) (cmp_list_Z s1 s2)
     | OW_ballot (_, _) -> Gt
     | _ -> Eq)
  | OW_ballot (p1, s1) ->
    (match w2 with
     | OW_proposals (_, _) -> Lt
     | OW_ballot (p2, s2) -> cmp_lexico (cmp_Z p1 p2) (cmp_list_Z s1 s2)
     | _ -> Eq)
  | _ -> Eq

(** val compare_anonymous_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_anonymous_weight w1 w2 =
  match w1 with
  | OW_preattestation (_, _, _) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)
  | OW_attestation (_, _, _, _) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)
  | OW_aggregate (_, _, _) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)
  | OW_double_consensus (l1, r1) ->
    (match w2 with
     | OW_double_consensus (l2, r2) -> cmp_round_infos l1 r1 l2 r2
     | _ -> Gt)
  | OW_double_baking (l1, r1, h1) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (l2, r2, h2) ->
       cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_list_Z h1 h2)
     | _ -> Gt)
  | OW_dal_entrapment (l1, d1) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (l2, d2) -> cmp_lexico (cmp_Z l1 l2) (cmp_nat d1 d2)
     | _ -> Gt)
  | OW_vdf_revelation r1 ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation r2 -> cmp_list_Z r1 r2
     | _ -> Gt)
  | OW_seed_nonce l1 ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce l2 -> cmp_Z l1 l2
     | _ -> Gt)
  | OW_activate_account p1 ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | OW_activate_account p2 -> cmp_list_Z p1 p2
     | OW_drain_delegate _ -> Gt
     | _ -> Eq)
  | OW_drain_delegate p1 ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | OW_activate_account _ -> Lt
     | OW_drain_delegate p2 -> cmp_list_Z p1 p2
     | _ -> Eq)
  | OW_manager (_, _, _) ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)
  | OW_noop ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)
  | _ ->
    (match w2 with
     | OW_double_consensus (_, _) -> Lt
     | OW_double_baking (_, _, _) -> Lt
     | OW_dal_entrapment (_, _) -> Lt
     | OW_vdf_revelation _ -> Lt
     | OW_seed_nonce _ -> Lt
     | _ -> Eq)

(** val effective_gas : int -> int **)

let effective_gas gas =
  if Z.leb gas 0 then 1 else gas

(** val compare_manager_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_manager_weight w1 w2 =
  match w1 with
  | OW_manager (fee1, gas1, src1) ->
    (match w2 with
     | OW_manager (fee2, gas2, src2) ->
       let g1 = effective_gas gas1 in
       let g2 = effective_gas gas2 in
       cmp_lexico (cmp_Z (Z.mul fee1 g2) (Z.mul fee2 g1))
         (cmp_list_Z src1 src2)
     | _ -> Eq)
  | _ -> Eq

(** val compare_weight :
    operation_weight -> operation_weight -> comparison **)

let compare_weight w1 w2 =
  let p1 = pass_of w1 in
  let p2 = pass_of w2 in
  (match cmp_nat p1 p2 with
   | Eq ->
     (match w1 with
      | OW_preattestation (_, _, _) -> compare_consensus_weight w1 w2
      | OW_attestation (_, _, _, _) -> compare_consensus_weight w1 w2
      | OW_aggregate (_, _, _) -> compare_consensus_weight w1 w2
      | OW_proposals (_, _) -> compare_vote_weight w1 w2
      | OW_ballot (_, _) -> compare_vote_weight w1 w2
      | OW_manager (_, _, _) -> compare_manager_weight w1 w2
      | OW_noop -> Eq
      | _ -> compare_anonymous_weight w1 w2)
   | Lt -> Gt
   | Gt -> Lt)
