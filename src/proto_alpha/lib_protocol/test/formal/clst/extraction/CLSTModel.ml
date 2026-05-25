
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

  (** val mul : int -> int -> int **)

  let rec mul x y =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun p -> add y ((fun x -> 2*x) (mul p y)))
      (fun p -> (fun x -> 2*x) (mul p y))
      (fun _ -> y)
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

  (** val pos_div_eucl : int -> int -> int * int **)

  let rec pos_div_eucl a b =
    (fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' =
        (+) (( * ) ((fun x -> x) ((fun x -> 2*x) 1)) r) ((fun x -> x) 1)
      in
      if (<) r' b
      then ((( * ) ((fun x -> x) ((fun x -> 2*x) 1)) q), r')
      else (((+) (( * ) ((fun x -> x) ((fun x -> 2*x) 1)) q) ((fun x -> x) 1)),
             ((-) r' b)))
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' = ( * ) ((fun x -> x) ((fun x -> 2*x) 1)) r in
      if (<) r' b
      then ((( * ) ((fun x -> x) ((fun x -> 2*x) 1)) q), r')
      else (((+) (( * ) ((fun x -> x) ((fun x -> 2*x) 1)) q) ((fun x -> x) 1)),
             ((-) r' b)))
      (fun _ ->
      if (<=) ((fun x -> x) ((fun x -> 2*x) 1)) b
      then (0, ((fun x -> x) 1))
      else (((fun x -> x) 1), 0))
      a

  (** val div_eucl : int -> int -> int * int **)

  let div_eucl a b =
    (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
      (fun _ -> (0, 0))
      (fun a' ->
      (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
        (fun _ -> (0, a))
        (fun _ -> pos_div_eucl a' b)
        (fun b' ->
        let (q, r) = pos_div_eucl a' ((fun x -> x) b') in
        ((fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
           (fun _ -> (((fun x -> -x) q), 0))
           (fun _ -> (((fun x -> -x) ((+) q ((fun x -> x) 1))),
           ((+) b r)))
           (fun _ -> (((fun x -> -x) ((+) q ((fun x -> x) 1))), ((+) b r)))
           r))
        b)
      (fun a' ->
      (fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
        (fun _ -> (0, a))
        (fun _ ->
        let (q, r) = pos_div_eucl a' b in
        ((fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))
           (fun _ -> (((fun x -> -x) q), 0))
           (fun _ -> (((fun x -> -x) ((+) q ((fun x -> x) 1))),
           ((-) b r)))
           (fun _ -> (((fun x -> -x) ((+) q ((fun x -> x) 1))), ((-) b r)))
           r))
        (fun b' ->
        let (q, r) = pos_div_eucl a' ((fun x -> x) b') in
        (q, ((fun x -> -x) r)))
        b)
      a
 end

(** val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list **)

let rec map f = function
| [] -> []
| a :: l0 -> (f a) :: (map f l0)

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

(** val mint_tokens : int -> int -> int -> int **)

let mint_tokens l s delta =
  if (||) ((=) l 0) ((=) s 0) then delta else (/) (( * ) delta s) l

(** val token_to_tez : int -> int -> int -> int **)

let token_to_tez l s u =
  if (=) s 0 then u else (/) (( * ) u l) s

(** val slash_bucket : int -> int -> int -> int **)

let slash_bucket v l p =
  if (=) l 0 then v else (/) (( * ) v ((-) l p)) l

(** val slash_frozen : ledger -> int -> int -> ledger **)

let slash_frozen f l p =
  map (fun pat -> let (c, v) = pat in (c, (slash_bucket v l p))) f

type clst_state = { cs_ledger : ledger; cs_supply : int; cs_staking : 
                    int; cs_frozen : ledger; cs_finalizable : int }

(** val do_deposit : clst_state -> address -> int -> clst_state option **)

let do_deposit s addr delta =
  if (<) delta 0
  then None
  else let l = s.cs_staking in
       let s0 = s.cs_supply in
       let u = mint_tokens l s0 delta in
       let old_bal = ledger_get s.cs_ledger addr in
       Some { cs_ledger = (ledger_set s.cs_ledger addr ((+) old_bal u));
       cs_supply = ((+) s0 u); cs_staking = ((+) l delta); cs_frozen =
       s.cs_frozen; cs_finalizable = s.cs_finalizable }

(** val do_reward : clst_state -> int -> clst_state option **)

let do_reward s reward =
  if (<) reward 0
  then None
  else Some { cs_ledger = s.cs_ledger; cs_supply = s.cs_supply; cs_staking =
         ((+) s.cs_staking reward); cs_frozen = s.cs_frozen; cs_finalizable =
         s.cs_finalizable }

(** val do_redeem :
    clst_state -> address -> int -> int -> clst_state option **)

let do_redeem s addr u cycle =
  if (<) u 0
  then None
  else let bal = ledger_get s.cs_ledger addr in
       if (<) bal u
       then None
       else let l = s.cs_staking in
            let s0 = s.cs_supply in
            let v = token_to_tez l s0 u in
            let old_frozen = ledger_get s.cs_frozen cycle in
            Some { cs_ledger = (ledger_set s.cs_ledger addr ((-) bal u));
            cs_supply = ((-) s0 u); cs_staking = ((-) l v); cs_frozen =
            (ledger_set s.cs_frozen cycle ((+) old_frozen v));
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
            cs_supply = s.cs_supply; cs_staking = s.cs_staking; cs_frozen =
            s.cs_frozen; cs_finalizable = s.cs_finalizable }

(** val do_finalize : clst_state -> int -> clst_state **)

let do_finalize s cycle =
  let frozen_k = ledger_get s.cs_frozen cycle in
  { cs_ledger = s.cs_ledger; cs_supply = s.cs_supply; cs_staking =
  s.cs_staking; cs_frozen = (ledger_set s.cs_frozen cycle 0);
  cs_finalizable = ((+) s.cs_finalizable frozen_k) }

(** val do_slash : clst_state -> int -> clst_state option **)

let do_slash s penalty =
  if (<) penalty 0
  then None
  else if (<) s.cs_staking penalty
       then None
       else Some { cs_ledger = s.cs_ledger; cs_supply = s.cs_supply;
              cs_staking = ((-) s.cs_staking penalty); cs_frozen =
              (slash_frozen s.cs_frozen s.cs_staking penalty);
              cs_finalizable = s.cs_finalizable }

(** val empty_clst : clst_state **)

let empty_clst =
  { cs_ledger = []; cs_supply = 0; cs_staking = 0; cs_frozen = [];
    cs_finalizable = 0 }
