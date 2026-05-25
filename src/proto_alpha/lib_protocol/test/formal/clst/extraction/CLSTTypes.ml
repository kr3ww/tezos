
type __ = Obj.t

(** val fst : ('a1 * 'a2) -> 'a1 **)

let fst = function
| (x, _) -> x

(** val snd : ('a1 * 'a2) -> 'a2 **)

let snd = function
| (_, y) -> y

type comparison =
| Eq
| Lt
| Gt

module Pos =
 struct
  (** val succ : int -> int **)

  let rec succ x =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p -> (fun x -> 2*x) (succ p))
      (fun p -> (fun x -> 2*x+1) p)
      (fun _ -> (fun x -> 2*x) 1)
      x

  (** val add : int -> int -> int **)

  let rec add x y =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x) (add_carry p q))
        (fun q -> (fun x -> 2*x+1) (add p q))
        (fun _ -> (fun x -> 2*x) (succ p))
        y)
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x+1) (add p q))
        (fun q -> (fun x -> 2*x) (add p q))
        (fun _ -> (fun x -> 2*x+1) p)
        y)
      (fun _ ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x) (succ q))
        (fun q -> (fun x -> 2*x+1) q)
        (fun _ -> (fun x -> 2*x) 1)
        y)
      x

  (** val add_carry : int -> int -> int **)

  and add_carry x y =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x+1) (add_carry p q))
        (fun q -> (fun x -> 2*x) (add_carry p q))
        (fun _ -> (fun x -> 2*x+1) (succ p))
        y)
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x) (add_carry p q))
        (fun q -> (fun x -> 2*x+1) (add p q))
        (fun _ -> (fun x -> 2*x) (succ p))
        y)
      (fun _ ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> 2*x+1) (succ q))
        (fun q -> (fun x -> 2*x) (succ q))
        (fun _ -> (fun x -> 2*x+1) 1)
        y)
      x

  (** val pred_double : int -> int **)

  let rec pred_double x =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p -> (fun x -> 2*x+1) ((fun x -> 2*x) p))
      (fun p -> (fun x -> 2*x+1) (pred_double p))
      (fun _ -> 1)
      x

  (** val compare_cont : comparison -> int -> int -> comparison **)

  let rec compare_cont r x y =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> compare_cont r p q)
        (fun q -> compare_cont Gt p q)
        (fun _ -> Gt)
        y)
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> compare_cont Lt p q)
        (fun q -> compare_cont r p q)
        (fun _ -> Gt)
        y)
      (fun _ ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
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
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p0 ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        (fun _ -> false)
        q)
      (fun p0 ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun _ -> false)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        q)
      (fun _ ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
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
    (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
      (fun _ -> 0)
      (fun p -> (fun x -> x) ((fun x -> 2*x) p))
      (fun p -> (fun x -> -x) ((fun x -> 2*x) p))
      x

  (** val succ_double : int -> int **)

  let succ_double x =
    (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
      (fun _ -> (fun x -> x) 1)
      (fun p -> (fun x -> x) ((fun x -> 2*x+1) p))
      (fun p -> (fun x -> -x) (Pos.pred_double p))
      x

  (** val pred_double : int -> int **)

  let pred_double x =
    (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
      (fun _ -> (fun x -> -x) 1)
      (fun p -> (fun x -> x) (Pos.pred_double p))
      (fun p -> (fun x -> -x) ((fun x -> 2*x+1) p))
      x

  (** val pos_sub : int -> int -> int **)

  let rec pos_sub x y =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> double (pos_sub p q))
        (fun q -> succ_double (pos_sub p q))
        (fun _ -> (fun x -> x) ((fun x -> 2*x) p))
        y)
      (fun p ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> pred_double (pos_sub p q))
        (fun q -> double (pos_sub p q))
        (fun _ -> (fun x -> x) (Pos.pred_double p))
        y)
      (fun _ ->
      (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
        (fun q -> (fun x -> -x) ((fun x -> 2*x) q))
        (fun q -> (fun x -> -x) (Pos.pred_double q))
        (fun _ -> 0)
        y)
      x
 end

type address = int

type ledger = (address * int) list

(** val ledger_get : ledger -> address -> int **)

let rec ledger_get l a =
  match l with
  | [] -> 0
  | p :: t -> let (k, v) = p in if (=) k a then v else ledger_get t a

(** val ledger_set : ledger -> address -> int -> ledger **)

let ledger_set l a v =
  (a, v) :: (List.filter (fun p -> not ((=) (fst p) a)) l)

(** val ledger_sum : ledger -> int **)

let ledger_sum l =
  (fun f init l -> List.fold_right f l init) (fun p acc -> (+) (snd p) acc) 0
    l

type frozen_map = (int * int) list

type clst_state = { cs_ledger : ledger; cs_supply : int;
                    cs_frozen : frozen_map; cs_finalizable : int }

type staking_state =
  int
  (* singleton inductive, whose constructor was Build_staking_state *)

type wf_state = __

(** val do_deposit : clst_state -> address -> int -> clst_state option **)

let do_deposit s addr amount =
  if (<) amount 0
  then None
  else let old_bal = ledger_get s.cs_ledger addr in
       Some { cs_ledger = (ledger_set s.cs_ledger addr ((+) old_bal amount));
       cs_supply = ((+) s.cs_supply amount); cs_frozen = s.cs_frozen;
       cs_finalizable = s.cs_finalizable }

(** val do_redeem :
    clst_state -> address -> int -> int -> clst_state option **)

let do_redeem s addr amount cycle =
  if (<) amount 0
  then None
  else let bal = ledger_get s.cs_ledger addr in
       if (<) bal amount
       then None
       else let old_frozen = ledger_get s.cs_frozen cycle in
            Some { cs_ledger =
            (ledger_set s.cs_ledger addr ((-) bal amount)); cs_supply =
            ((-) s.cs_supply amount); cs_frozen =
            (ledger_set s.cs_frozen cycle ((+) old_frozen amount));
            cs_finalizable = s.cs_finalizable }

(** val do_transfer :
    clst_state -> address -> address -> int -> clst_state option **)

let do_transfer s from_ to_ amount =
  if (<) amount 0
  then None
  else let from_bal = ledger_get s.cs_ledger from_ in
       if (<) from_bal amount
       then None
       else let l1 = ledger_set s.cs_ledger from_ ((-) from_bal amount) in
            let to_bal = ledger_get l1 to_ in
            Some { cs_ledger = (ledger_set l1 to_ ((+) to_bal amount));
            cs_supply = s.cs_supply; cs_frozen = s.cs_frozen;
            cs_finalizable = s.cs_finalizable }

(** val do_finalize : clst_state -> int -> clst_state **)

let do_finalize s cycle =
  let frozen_k = ledger_get s.cs_frozen cycle in
  { cs_ledger = s.cs_ledger; cs_supply = s.cs_supply; cs_frozen =
  (ledger_set s.cs_frozen cycle 0); cs_finalizable =
  ((+) s.cs_finalizable frozen_k) }

(** val do_reward : staking_state -> int -> staking_state option **)

let do_reward ss reward =
  if (<) reward 0 then None else Some ((+) ss reward)

(** val do_slash : staking_state -> int -> staking_state option **)

let do_slash ss penalty =
  if (<) penalty 0
  then None
  else if (<) ss penalty then None else Some ((-) ss penalty)
