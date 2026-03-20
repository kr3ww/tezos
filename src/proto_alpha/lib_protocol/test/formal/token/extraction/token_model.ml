
type comparison =
| Eq
| Lt
| Gt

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

  (** val pred_double : int -> int **)

  let rec pred_double x =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p -> (fun p->1+2*p) ((fun p->2*p) p))
      (fun p -> (fun p->1+2*p) (pred_double p))
      (fun _ -> 1)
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

  (** val eqb : int -> int -> bool **)

  let rec eqb p q =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        (fun _ -> false)
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun _ -> false)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun _ -> false)
        (fun _ -> false)
        (fun _ -> true)
        q)
      p
 end

module Z =
 struct
  (** val double : int -> int **)

  let double x =
    (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
      (fun _ -> 0)
      (fun p -> ((fun p->2*p) p))
      (fun p -> (~-) ((fun p->2*p) p))
      x

  (** val succ_double : int -> int **)

  let succ_double x =
    (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
      (fun _ -> 1)
      (fun p -> ((fun p->1+2*p) p))
      (fun p -> (~-) (Pos.pred_double p))
      x

  (** val pred_double : int -> int **)

  let pred_double x =
    (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
      (fun _ -> (~-) 1)
      (fun p -> (Pos.pred_double p))
      (fun p -> (~-) ((fun p->1+2*p) p))
      x

  (** val pos_sub : int -> int -> int **)

  let rec pos_sub x y =
    (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> double (pos_sub p q))
        (fun q -> succ_double (pos_sub p q))
        (fun _ -> ((fun p->2*p) p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> pred_double (pos_sub p q))
        (fun q -> double (pos_sub p q))
        (fun _ -> (Pos.pred_double p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))
        (fun q -> (~-) ((fun p->2*p) q))
        (fun q -> (~-) (Pos.pred_double q))
        (fun _ -> 0)
        y)
      x

  (** val add : int -> int -> int **)

  let add = (+)

  (** val opp : int -> int **)

  let opp = (~-)

  (** val sub : int -> int -> int **)

  let sub = (-)

  (** val compare : int -> int -> comparison **)

  let compare = fun x y -> if x=y then Eq else if x<y then Lt else Gt

  (** val ltb : int -> int -> bool **)

  let ltb x y =
    match compare x y with
    | Lt -> true
    | _ -> false

  (** val eqb : int -> int -> bool **)

  let eqb x y =
    (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
      (fun _ ->
      (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
        (fun _ -> true)
        (fun _ -> false)
        (fun _ -> false)
        y)
      (fun p ->
      (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
        (fun _ -> false)
        (fun q -> Pos.eqb p q)
        (fun _ -> false)
        y)
      (fun p ->
      (fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))
        (fun _ -> false)
        (fun _ -> false)
        (fun q -> Pos.eqb p q)
        y)
      x
 end

(** val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1 **)

let rec fold_left f l a0 =
  match l with
  | [] -> a0
  | b :: l0 -> fold_left f l0 (f a0 b)

type minter =
| Invoice
| Bootstrap
| Initial_commitments
| Revelation_rewards
| Attesting_rewards
| Baking_rewards
| Baking_bonuses
| Dal_attesting_rewards
| Minted
| Liquidity_baking_subsidies
| Sc_rollup_refutation_rewards

type burner =
| Storage_fees
| Double_signing_punishments
| Lost_attesting_rewards
| Lost_dal_attesting_rewards
| Sc_rollup_refutation_punishments
| Burned

type 'c giver =
| From_minter of minter
| From_container of 'c

type 'c receiver =
| To_burner of burner
| To_container of 'c

(** val is_from_minter : 'a1 giver -> bool **)

let is_from_minter = function
| From_minter _ -> true
| From_container _ -> false

(** val is_to_burner : 'a1 receiver -> bool **)

let is_to_burner = function
| To_burner _ -> true
| To_container _ -> false

type 'c ledger = 'c -> int

type 'c token_state = { ts_supply : int; ts_ledger : 'c ledger }

(** val ledger_credit :
    ('a1 -> 'a1 -> bool) -> 'a1 ledger -> 'a1 -> int -> 'a1 ledger **)

let ledger_credit c_eq_dec l c amount c' =
  if c_eq_dec c' c then Z.add (l c') amount else l c'

(** val ledger_debit :
    ('a1 -> 'a1 -> bool) -> 'a1 ledger -> 'a1 -> int -> 'a1 ledger **)

let ledger_debit c_eq_dec l c amount c' =
  if c_eq_dec c' c then Z.sub (l c') amount else l c'

(** val spend :
    ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 giver -> int -> 'a1
    token_state option **)

let spend c_eq_dec s g amount =
  if Z.ltb amount 0
  then None
  else (match g with
        | From_minter _ ->
          Some { ts_supply = (Z.add s.ts_supply amount); ts_ledger =
            s.ts_ledger }
        | From_container c ->
          if Z.ltb (s.ts_ledger c) amount
          then None
          else Some { ts_supply = s.ts_supply; ts_ledger =
                 (ledger_debit c_eq_dec s.ts_ledger c amount) })

(** val credit :
    ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 receiver -> int -> 'a1
    token_state option **)

let credit c_eq_dec s r amount =
  if Z.ltb amount 0
  then None
  else (match r with
        | To_burner _ ->
          if Z.ltb s.ts_supply amount
          then None
          else Some { ts_supply = (Z.sub s.ts_supply amount); ts_ledger =
                 s.ts_ledger }
        | To_container c ->
          Some { ts_supply = s.ts_supply; ts_ledger =
            (ledger_credit c_eq_dec s.ts_ledger c amount) })

(** val transfer :
    ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 giver -> 'a1 receiver ->
    int -> 'a1 token_state option **)

let transfer c_eq_dec s g r amount =
  match spend c_eq_dec s g amount with
  | Some s' -> credit c_eq_dec s' r amount
  | None -> None

(** val spend_all :
    ('a1 -> 'a1 -> bool) -> 'a1 token_state -> ('a1 giver * int) list -> ('a1
    token_state * int) option **)

let rec spend_all c_eq_dec s = function
| [] -> Some (s, 0)
| p :: rest ->
  let (g, amt) = p in
  if Z.eqb amt 0
  then spend_all c_eq_dec s rest
  else (match spend c_eq_dec s g amt with
        | Some s' ->
          (match spend_all c_eq_dec s' rest with
           | Some p0 -> let (s'', total) = p0 in Some (s'', (Z.add total amt))
           | None -> None)
        | None -> None)

(** val transfer_n :
    ('a1 -> 'a1 -> bool) -> 'a1 token_state -> ('a1 giver * int) list -> 'a1
    receiver -> 'a1 token_state option **)

let transfer_n c_eq_dec s givers r =
  match givers with
  | [] -> Some s
  | _ :: _ ->
    (match spend_all c_eq_dec s givers with
     | Some p -> let (s', total) = p in credit c_eq_dec s' r total
     | None -> None)

(** val supply_delta : 'a1 giver -> 'a1 receiver -> int -> int **)

let supply_delta g r amount =
  let mint = if is_from_minter g then amount else 0 in
  let burn = if is_to_burner r then amount else 0 in Z.sub mint burn

(** val minted_contrib : ('a1 giver * int) -> int **)

let minted_contrib = function
| (g, amt) -> if is_from_minter g then amt else 0

(** val amount_contrib : ('a1 giver * int) -> int **)

let amount_contrib = function
| (_, amt) -> if Z.eqb amt 0 then 0 else amt

(** val sum_minted : ('a1 giver * int) list -> int **)

let sum_minted givers =
  fold_left (fun acc p -> Z.add acc (minted_contrib p)) givers 0

(** val sum_amounts : ('a1 giver * int) list -> int **)

let sum_amounts givers =
  fold_left (fun acc p -> Z.add acc (amount_contrib p)) givers 0

type container_tag =
| CT_Contract
| CT_Collected_commitments
| CT_Frozen_deposits
| CT_Unstaked_frozen_deposits
| CT_CLST_deposits
| CT_CLST_redeemed_frozen_deposits
| CT_Block_fees
| CT_Frozen_bonds

(** val container_tag_eq_dec : container_tag -> container_tag -> bool **)

let container_tag_eq_dec c1 c2 =
  match c1 with
  | CT_Contract -> (match c2 with
                    | CT_Contract -> true
                    | _ -> false)
  | CT_Collected_commitments ->
    (match c2 with
     | CT_Collected_commitments -> true
     | _ -> false)
  | CT_Frozen_deposits ->
    (match c2 with
     | CT_Frozen_deposits -> true
     | _ -> false)
  | CT_Unstaked_frozen_deposits ->
    (match c2 with
     | CT_Unstaked_frozen_deposits -> true
     | _ -> false)
  | CT_CLST_deposits -> (match c2 with
                         | CT_CLST_deposits -> true
                         | _ -> false)
  | CT_CLST_redeemed_frozen_deposits ->
    (match c2 with
     | CT_CLST_redeemed_frozen_deposits -> true
     | _ -> false)
  | CT_Block_fees -> (match c2 with
                      | CT_Block_fees -> true
                      | _ -> false)
  | CT_Frozen_bonds -> (match c2 with
                        | CT_Frozen_bonds -> true
                        | _ -> false)

(** val ct_spend :
    (container_tag -> container_tag -> bool) -> container_tag token_state ->
    container_tag giver -> int -> container_tag token_state option **)

let ct_spend =
  spend

(** val ct_credit :
    (container_tag -> container_tag -> bool) -> container_tag token_state ->
    container_tag receiver -> int -> container_tag token_state option **)

let ct_credit =
  credit

(** val ct_transfer :
    (container_tag -> container_tag -> bool) -> container_tag token_state ->
    container_tag giver -> container_tag receiver -> int -> container_tag
    token_state option **)

let ct_transfer =
  transfer

(** val ct_transfer_n :
    container_tag token_state -> (container_tag giver * int) list ->
    container_tag receiver -> container_tag token_state option **)

let ct_transfer_n =
  transfer_n container_tag_eq_dec

type ct_state = container_tag token_state

type ct_giver = container_tag giver

type ct_receiver = container_tag receiver
