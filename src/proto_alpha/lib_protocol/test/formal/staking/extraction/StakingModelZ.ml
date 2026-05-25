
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
  (** val succ : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec succ x =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p -> Big_int_Z.mult_int_big_int 2 (succ p))
      (fun p ->
      (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      p)
      (fun _ -> Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int)
      x

  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec add x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> Big_int_Z.mult_int_big_int 2 (add_carry p q))
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (add p q))
        (fun _ -> Big_int_Z.mult_int_big_int 2 (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (add p q))
        (fun q -> Big_int_Z.mult_int_big_int 2 (add p q))
        (fun _ ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x)) p)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> Big_int_Z.mult_int_big_int 2 (succ q))
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        q)
        (fun _ -> Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int)
        y)
      x

  (** val add_carry :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  and add_carry x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (add_carry p q))
        (fun q -> Big_int_Z.mult_int_big_int 2 (add_carry p q))
        (fun _ ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> Big_int_Z.mult_int_big_int 2 (add_carry p q))
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (add p q))
        (fun _ -> Big_int_Z.mult_int_big_int 2 (succ p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (succ q))
        (fun q -> Big_int_Z.mult_int_big_int 2 (succ q))
        (fun _ ->
        (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        Big_int_Z.unit_big_int)
        y)
      x

  (** val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec pred_double x =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p ->
      (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 p))
      (fun p ->
      (fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (pred_double p))
      (fun _ -> Big_int_Z.unit_big_int)
      x

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec mul x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p -> add y (Big_int_Z.mult_int_big_int 2 (mul p y)))
      (fun p -> Big_int_Z.mult_int_big_int 2 (mul p y))
      (fun _ -> y)
      x

  (** val compare_cont :
      comparison -> Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let rec compare_cont r x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> compare_cont r p q)
        (fun q -> compare_cont Gt p q)
        (fun _ -> Gt)
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> compare_cont Lt p q)
        (fun q -> compare_cont r p q)
        (fun _ -> Gt)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun _ -> Lt)
        (fun _ -> Lt)
        (fun _ -> r)
        y)
      x

  (** val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let compare =
    compare_cont Eq

  (** val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let rec eqb p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        (fun _ -> false)
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun _ -> false)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun _ -> false)
        (fun _ -> false)
        (fun _ -> true)
        q)
      p
 end

module Coq_Pos =
 struct
  (** val eq_dec : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let rec eq_dec p x0 =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun p1 -> eq_dec p0 p1)
        (fun _ -> false)
        (fun _ -> false)
        x0)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun _ -> false)
        (fun p1 -> eq_dec p0 p1)
        (fun _ -> false)
        x0)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun _ -> false)
        (fun _ -> false)
        (fun _ -> true)
        x0)
      p
 end

module Z =
 struct
  (** val double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p -> (Big_int_Z.mult_int_big_int 2 p))
      (fun p -> Big_int_Z.minus_big_int (Big_int_Z.mult_int_big_int 2 p))
      x

  (** val succ_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let succ_double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.unit_big_int)
      (fun p ->
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      p))
      (fun p -> Big_int_Z.minus_big_int (Pos.pred_double p))
      x

  (** val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pred_double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.minus_big_int Big_int_Z.unit_big_int)
      (fun p -> (Pos.pred_double p))
      (fun p -> Big_int_Z.minus_big_int
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x)) p))
      x

  (** val pos_sub :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec pos_sub x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> double (pos_sub p q))
        (fun q -> succ_double (pos_sub p q))
        (fun _ -> (Big_int_Z.mult_int_big_int 2 p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> pred_double (pos_sub p q))
        (fun q -> double (pos_sub p q))
        (fun _ -> (Pos.pred_double p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
        (fun q -> Big_int_Z.minus_big_int (Big_int_Z.mult_int_big_int 2
        q))
        (fun q -> Big_int_Z.minus_big_int (Pos.pred_double q))
        (fun _ -> Big_int_Z.zero_big_int)
        y)
      x

  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let add = Big_int_Z.add_big_int

  (** val opp : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let opp = Big_int_Z.minus_big_int

  (** val sub :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let sub = Big_int_Z.sub_big_int

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let mul = Big_int_Z.mult_big_int

  (** val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let compare = (fun x y -> let s = Big_int_Z.compare_big_int x y in
  if s = 0 then Eq else if s < 0 then Lt else Gt)

  (** val leb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let leb x y =
    match compare x y with
    | Gt -> false
    | _ -> true

  (** val ltb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let ltb x y =
    match compare x y with
    | Lt -> true
    | _ -> false

  (** val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let eqb = Big_int_Z.eq_big_int

  (** val max :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let max = Big_int_Z.max_big_int

  (** val min :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let min = Big_int_Z.min_big_int

  (** val pos_div_eucl :
      Big_int_Z.big_int -> Big_int_Z.big_int ->
      Big_int_Z.big_int * Big_int_Z.big_int **)

  let rec pos_div_eucl a b =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let (q,r) = Big_int_Z.quomod_big_int p (Big_int_Z.big_int_of_int 2) in
  if Big_int_Z.eq_big_int r Big_int_Z.zero_big_int then f2p q else f2p1 q)
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' =
        add (mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) r)
          Big_int_Z.unit_big_int
      in
      if ltb r' b
      then ((mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) q), r')
      else ((add
              (mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) q)
              Big_int_Z.unit_big_int),
             (sub r' b)))
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' = mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) r in
      if ltb r' b
      then ((mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) q), r')
      else ((add
              (mul (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) q)
              Big_int_Z.unit_big_int),
             (sub r' b)))
      (fun _ ->
      if leb (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int) b
      then (Big_int_Z.zero_big_int, Big_int_Z.unit_big_int)
      else (Big_int_Z.unit_big_int, Big_int_Z.zero_big_int))
      a

  (** val div_eucl :
      Big_int_Z.big_int -> Big_int_Z.big_int ->
      Big_int_Z.big_int * Big_int_Z.big_int **)

  let div_eucl = Big_int_Z.(fun x y ->
  match sign_big_int y with
  | 0 -> (zero_big_int, x)
  | 1 -> quomod_big_int x y
  | _ -> let (q, r) = quomod_big_int (add_int_big_int (-1) x) y in
          (add_int_big_int (-1) q, add_big_int (add_int_big_int 1 y) r))

  (** val div :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let div = Big_int_Z.(fun x y ->
  match sign_big_int y with
  | 0 -> zero_big_int
  | 1 -> div_big_int x y
  | _ -> add_int_big_int (-1) (div_big_int (add_int_big_int (-1) x) y))

  (** val zero : Big_int_Z.big_int **)

  let zero =
    Big_int_Z.zero_big_int

  (** val geb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let geb x y =
    match compare x y with
    | Lt -> false
    | _ -> true

  (** val eq_dec : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let eq_dec = Big_int_Z.eq_big_int
 end

(** val list_eq_dec : ('a1 -> 'a1 -> bool) -> 'a1 list -> 'a1 list -> bool **)

let rec list_eq_dec eq_dec0 l l' =
  match l with
  | [] -> (match l' with
           | [] -> true
           | _ :: _ -> false)
  | y :: l0 ->
    (match l' with
     | [] -> false
     | a :: l1 -> if eq_dec0 y a then list_eq_dec eq_dec0 l0 l1 else false)



type address = Big_int_Z.big_int list

(** val address_eqb : address -> address -> bool **)

let address_eqb a b =
  if list_eq_dec Z.eq_dec a b then true else false

type staker_map = (address * Big_int_Z.big_int) list

(** val staker_lookup : address -> staker_map -> Big_int_Z.big_int **)

let rec staker_lookup a = function
| [] -> Z.zero
| p :: rest ->
  let (k, v) = p in if address_eqb a k then v else staker_lookup a rest

(** val staker_update :
    address -> Big_int_Z.big_int -> staker_map -> staker_map **)

let rec staker_update a v = function
| [] -> (a, v) :: []
| p :: rest ->
  let (k, w) = p in
  if address_eqb a k
  then (k, v) :: rest
  else (k, w) :: (staker_update a v rest)

(** val list_contains : address -> address list -> bool **)

let rec list_contains a = function
| [] -> false
| x :: rest -> if address_eqb a x then true else list_contains a rest

(** val list_add : address -> address list -> address list **)

let list_add a l =
  if list_contains a l then l else a :: l

(** val list_remove : address -> address list -> address list **)

let rec list_remove a = function
| [] -> []
| x :: rest ->
  if address_eqb a x then list_remove a rest else x :: (list_remove a rest)

(** val ceil_div :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

let ceil_div a b =
  Z.div (Z.sub (Z.add a b) Big_int_Z.unit_big_int) b

type cycle_map = (Big_int_Z.big_int * Big_int_Z.big_int) list

(** val cmap_get : Big_int_Z.big_int -> cycle_map -> Big_int_Z.big_int **)

let rec cmap_get c = function
| [] -> Big_int_Z.zero_big_int
| p :: rest -> let (k, v) = p in if Z.eqb k c then v else cmap_get c rest

(** val cmap_set :
    Big_int_Z.big_int -> Big_int_Z.big_int -> cycle_map -> cycle_map **)

let rec cmap_set c v = function
| [] -> (c, v) :: []
| p :: rest ->
  let (k, w) = p in
  if Z.eqb k c then (k, v) :: rest else (k, w) :: (cmap_set c v rest)

type cmap_pair =
  (Big_int_Z.big_int * (Big_int_Z.big_int * Big_int_Z.big_int)) list

(** val cmap_pair_get :
    Big_int_Z.big_int -> cmap_pair -> Big_int_Z.big_int * Big_int_Z.big_int **)

let rec cmap_pair_get c = function
| [] -> (Big_int_Z.zero_big_int, Big_int_Z.zero_big_int)
| p :: rest -> let (k, v) = p in if Z.eqb k c then v else cmap_pair_get c rest

(** val cmap_pair_set :
    Big_int_Z.big_int -> (Big_int_Z.big_int * Big_int_Z.big_int) -> cmap_pair
    -> cmap_pair **)

let rec cmap_pair_set c v = function
| [] -> (c, v) :: []
| p :: rest ->
  let (k, w) = p in
  if Z.eqb k c then (k, v) :: rest else (k, w) :: (cmap_pair_set c v rest)

type unstake_req = { ureq_staker : address; ureq_cycle : Big_int_Z.big_int;
                     ureq_tez : Big_int_Z.big_int }

type misbehaviour =
| Double_baking
| Double_attestation of Big_int_Z.big_int
| Double_preattestation of Big_int_Z.big_int

type mb_kind =
| DK_double_baking
| DK_double_attestation
| DK_double_preattestation

(** val mb_kind_of : misbehaviour -> mb_kind **)

let mb_kind_of = function
| Double_baking -> DK_double_baking
| Double_attestation _ -> DK_double_attestation
| Double_preattestation _ -> DK_double_preattestation

(** val mb_kind_eqb : mb_kind -> mb_kind -> bool **)

let mb_kind_eqb k1 k2 =
  match k1 with
  | DK_double_baking -> (match k2 with
                         | DK_double_baking -> true
                         | _ -> false)
  | DK_double_attestation ->
    (match k2 with
     | DK_double_attestation -> true
     | _ -> false)
  | DK_double_preattestation ->
    (match k2 with
     | DK_double_preattestation -> true
     | _ -> false)

(** val already_denounced :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> mb_kind ->
    (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * mb_kind)
    list -> bool **)

let rec already_denounced m level round kind = function
| [] -> false
| p :: rest ->
  let (p0, k) = p in
  let (p1, r) = p0 in
  let (m', l) = p1 in
  if (&&) (Z.eqb m m')
       ((&&) (Z.eqb level l) ((&&) (Z.eqb round r) (mb_kind_eqb kind k)))
  then true
  else already_denounced m level round kind rest

type staking_state = { stk_staked_frozen : Big_int_Z.big_int;
                       stk_total_shares : Big_int_Z.big_int;
                       stk_self_stake : Big_int_Z.big_int;
                       stk_delegated : Big_int_Z.big_int;
                       stk_min_delegated_in_cycle : Big_int_Z.big_int;
                       stk_snap_min : Big_int_Z.big_int;
                       stk_ledger : staker_map; stk_queue : unstake_req list;
                       stk_unstaked_frz : cycle_map;
                       stk_initial_frz : cycle_map; stk_forbidden : bool;
                       stk_pending : (Big_int_Z.big_int * (Big_int_Z.big_int * bool))
                                     list;
                       stk_slash_hist : cycle_map;
                       stk_last_activity : Big_int_Z.big_int;
                       stk_deactivated : bool;
                       stk_delegated_set : address list;
                       stk_already_denounced : (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * mb_kind)
                                               list }

(** val initial_staking_state : staking_state **)

let initial_staking_state =
  { stk_staked_frozen = Big_int_Z.zero_big_int; stk_total_shares =
    Big_int_Z.zero_big_int; stk_self_stake = Big_int_Z.zero_big_int;
    stk_delegated = Big_int_Z.zero_big_int; stk_min_delegated_in_cycle =
    Big_int_Z.zero_big_int; stk_snap_min = Big_int_Z.zero_big_int;
    stk_ledger = []; stk_queue = []; stk_unstaked_frz = []; stk_initial_frz =
    []; stk_forbidden = false; stk_pending = []; stk_slash_hist = [];
    stk_last_activity = Big_int_Z.zero_big_int; stk_deactivated = false;
    stk_delegated_set = []; stk_already_denounced = [] }

(** val allowed_ext :
    Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state ->
    Big_int_Z.big_int **)

let allowed_ext g k =
  let k_eff =
    Z.min
      (Z.mul g (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        (Big_int_Z.mult_int_big_int 2
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        Big_int_Z.unit_big_int))))))))))))))))))))
      k
  in
  (fun sigma ->
  Z.min sigma.stk_staked_frozen
    (Z.div (Z.mul sigma.stk_self_stake k_eff) (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      Big_int_Z.unit_big_int)))))))))))))))))))))

(** val do_mint :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let do_mint delta sf ts =
  if Z.eqb ts Big_int_Z.zero_big_int then delta else Z.div (Z.mul delta ts) sf

(** val do_redeem :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let do_redeem u sf ts =
  if Z.eqb ts Big_int_Z.zero_big_int
  then Big_int_Z.zero_big_int
  else Z.div (Z.mul u sf) ts

(** val snap_value :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> staking_state ->
    Big_int_Z.big_int * Big_int_Z.big_int **)

let snap_value g l w k sigma =
  let f = sigma.stk_self_stake in
  let a = allowed_ext g k sigma in
  let d1 = Z.add sigma.stk_snap_min (Z.sub sigma.stk_staked_frozen a) in
  let d_eff = Z.min d1 (Z.mul f l) in
  let wdel = Z.div d_eff w in ((Z.add f a), wdel)

(** val do_slash_pct :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    misbehaviour -> Big_int_Z.big_int **)

let do_slash_pct p p_db n =
  let t_thrs =
    Z.add Big_int_Z.unit_big_int
      (Z.div (Z.sub n Big_int_Z.unit_big_int)
        ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
        Big_int_Z.unit_big_int))
  in
  (fun mb ->
  match mb with
  | Double_baking -> p_db
  | Double_attestation n0 ->
    if Z.eqb t_thrs Big_int_Z.zero_big_int
    then p
    else Z.min p (ceil_div (Z.mul (Z.mul n0 n0) p) (Z.mul t_thrs t_thrs))
  | Double_preattestation n0 ->
    if Z.eqb t_thrs Big_int_Z.zero_big_int
    then p
    else Z.min p (ceil_div (Z.mul (Z.mul n0 n0) p) (Z.mul t_thrs t_thrs)))

(** val do_eff_pct :
    staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let do_eff_pct sigma m p =
  let h = cmap_get m sigma.stk_slash_hist in
  Z.sub
    (Z.min (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      Big_int_Z.unit_big_int))))))))))))) (Z.add h p))
    h

(** val do_slash_split :
    Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state ->
    Big_int_Z.big_int -> Big_int_Z.big_int * Big_int_Z.big_int **)

let do_slash_split g k sigma a_tot =
  let f = sigma.stk_self_stake in
  let x = allowed_ext g k sigma in
  if Z.eqb (Z.add f x) Big_int_Z.zero_big_int
  then (Big_int_Z.zero_big_int, Big_int_Z.zero_big_int)
  else if Z.eqb f Big_int_Z.zero_big_int
       then (Big_int_Z.zero_big_int, a_tot)
       else let a_own = Z.min f (ceil_div (Z.mul a_tot f) (Z.add f x)) in
            (a_own, (Z.sub a_tot a_own))

(** val apply_slash_amounts :
    staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state **)

let apply_slash_amounts sigma a_own a_ext =
  { stk_staked_frozen = (Z.sub sigma.stk_staked_frozen a_ext);
    stk_total_shares = sigma.stk_total_shares; stk_self_stake =
    (Z.sub sigma.stk_self_stake a_own); stk_delegated = sigma.stk_delegated;
    stk_min_delegated_in_cycle = sigma.stk_min_delegated_in_cycle;
    stk_snap_min = sigma.stk_snap_min; stk_ledger = sigma.stk_ledger;
    stk_queue = sigma.stk_queue; stk_unstaked_frz = sigma.stk_unstaked_frz;
    stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
    sigma.stk_forbidden; stk_pending = sigma.stk_pending; stk_slash_hist =
    sigma.stk_slash_hist; stk_last_activity = sigma.stk_last_activity;
    stk_deactivated = sigma.stk_deactivated; stk_delegated_set =
    sigma.stk_delegated_set; stk_already_denounced =
    sigma.stk_already_denounced }

(** val sum_deductions :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> cycle_map
    -> Big_int_Z.big_int **)

let rec sum_deductions sp t c = function
| [] -> Big_int_Z.zero_big_int
| p :: rest ->
  let (m, e) = p in
  let app =
    (&&) (Z.leb (Z.sub c Big_int_Z.unit_big_int) m) (Z.leb m (Z.add c sp))
  in
  Z.add
    (if app
     then ceil_div (Z.mul t e) (Big_int_Z.mult_int_big_int 2
            (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
            (Big_int_Z.mult_int_big_int 2
            ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
            (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
            (Big_int_Z.mult_int_big_int 2
            ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
            ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
            ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
            (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
            Big_int_Z.unit_big_int)))))))))))))
     else Big_int_Z.zero_big_int)
    (sum_deductions sp t c rest)

(** val do_payout :
    Big_int_Z.big_int -> staking_state -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int **)

let do_payout sp sigma t c =
  Z.max Big_int_Z.zero_big_int
    (Z.sub t (sum_deductions sp t c sigma.stk_slash_hist))

(** val do_reward_split :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    (Big_int_Z.big_int * Big_int_Z.big_int) -> staking_state ->
    Big_int_Z.big_int ->
    (Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int **)

let do_reward_split g k e snap sigma rho =
  let (frozen, wdel) = snap in
  let total = Z.add frozen wdel in
  let to_frozen =
    if Z.eqb total Big_int_Z.zero_big_int
    then Big_int_Z.zero_big_int
    else Z.sub rho (Z.div (Z.mul rho wdel) total)
  in
  let f = sigma.stk_self_stake in
  let a = allowed_ext g k sigma in
  if Z.eqb (Z.add f a) Big_int_Z.zero_big_int
  then ((Big_int_Z.zero_big_int, Big_int_Z.zero_big_int),
         Big_int_Z.zero_big_int)
  else let baker_inc = ceil_div (Z.mul to_frozen f) (Z.add f a) in
       let stakers_part = Z.sub to_frozen baker_inc in
       let edge_inc =
         ceil_div (Z.mul stakers_part e) (Big_int_Z.mult_int_big_int 2
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           (Big_int_Z.mult_int_big_int 2
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
           Big_int_Z.unit_big_int)))))))))))))))))))))))))))))
       in
       ((baker_inc, edge_inc), (Z.sub stakers_part edge_inc))

(** val apply_reward :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    (Big_int_Z.big_int * Big_int_Z.big_int) -> staking_state ->
    Big_int_Z.big_int -> staking_state **)

let apply_reward g k e snap sigma rho =
  let (p, stakers_inc) = do_reward_split g k e snap sigma rho in
  let (baker_inc, edge_inc) = p in
  let to_spendable = Z.sub rho (Z.add (Z.add baker_inc edge_inc) stakers_inc)
  in
  let new_delegated = Z.add sigma.stk_delegated to_spendable in
  { stk_staked_frozen = (Z.add sigma.stk_staked_frozen stakers_inc);
  stk_total_shares = sigma.stk_total_shares; stk_self_stake =
  (Z.add (Z.add sigma.stk_self_stake baker_inc) edge_inc); stk_delegated =
  new_delegated; stk_min_delegated_in_cycle =
  (Z.min sigma.stk_min_delegated_in_cycle new_delegated); stk_snap_min =
  sigma.stk_snap_min; stk_ledger = sigma.stk_ledger; stk_queue =
  sigma.stk_queue; stk_unstaked_frz = sigma.stk_unstaked_frz;
  stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
  sigma.stk_forbidden; stk_pending = sigma.stk_pending; stk_slash_hist =
  sigma.stk_slash_hist; stk_last_activity = sigma.stk_last_activity;
  stk_deactivated = sigma.stk_deactivated; stk_delegated_set =
  sigma.stk_delegated_set; stk_already_denounced =
  sigma.stk_already_denounced }

(** val apply_one_pending :
    Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state ->
    (Big_int_Z.big_int * (Big_int_Z.big_int * bool)) -> staking_state **)

let apply_one_pending g k sigma mp =
  let m = fst mp in
  let p = fst (snd mp) in
  let is_self = snd (snd mp) in
  let e = do_eff_pct sigma m p in
  let b = cmap_get m sigma.stk_initial_frz in
  let gross =
    Z.div (Z.mul e b) (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      Big_int_Z.unit_big_int)))))))))))))
  in
  let net =
    if is_self
    then Z.div (Z.mul gross (Z.add g Big_int_Z.unit_big_int))
           (Z.add g (Big_int_Z.mult_int_big_int 2 Big_int_Z.unit_big_int))
    else gross
  in
  let a_tot = Z.min net (Z.add sigma.stk_self_stake sigma.stk_staked_frozen)
  in
  let (a_own, a_ext) = do_slash_split g k sigma a_tot in
  let s1 = apply_slash_amounts sigma a_own a_ext in
  let new_h =
    cmap_set m (Z.add (cmap_get m s1.stk_slash_hist) e) s1.stk_slash_hist
  in
  { stk_staked_frozen = s1.stk_staked_frozen; stk_total_shares =
  s1.stk_total_shares; stk_self_stake = s1.stk_self_stake; stk_delegated =
  s1.stk_delegated; stk_min_delegated_in_cycle =
  s1.stk_min_delegated_in_cycle; stk_snap_min = s1.stk_snap_min; stk_ledger =
  s1.stk_ledger; stk_queue = s1.stk_queue; stk_unstaked_frz =
  s1.stk_unstaked_frz; stk_initial_frz = s1.stk_initial_frz; stk_forbidden =
  s1.stk_forbidden; stk_pending = s1.stk_pending; stk_slash_hist = new_h;
  stk_last_activity = s1.stk_last_activity; stk_deactivated =
  s1.stk_deactivated; stk_delegated_set = s1.stk_delegated_set;
  stk_already_denounced = s1.stk_already_denounced }

(** val do_stake :
    Big_int_Z.big_int -> address -> address -> Big_int_Z.big_int ->
    staking_state -> staking_state option **)

let do_stake k delegate caller delta sigma =
  if Z.ltb delta Big_int_Z.zero_big_int
  then None
  else if sigma.stk_forbidden
       then None
       else if address_eqb caller delegate
            then let new_del =
                   Z.max Big_int_Z.zero_big_int
                     (Z.sub sigma.stk_delegated delta)
                 in
                 Some { stk_staked_frozen = sigma.stk_staked_frozen;
                 stk_total_shares = sigma.stk_total_shares; stk_self_stake =
                 (Z.add sigma.stk_self_stake delta); stk_delegated = new_del;
                 stk_min_delegated_in_cycle =
                 sigma.stk_min_delegated_in_cycle; stk_snap_min =
                 sigma.stk_snap_min; stk_ledger = sigma.stk_ledger;
                 stk_queue = sigma.stk_queue; stk_unstaked_frz =
                 sigma.stk_unstaked_frz; stk_initial_frz =
                 sigma.stk_initial_frz; stk_forbidden = sigma.stk_forbidden;
                 stk_pending = sigma.stk_pending; stk_slash_hist =
                 sigma.stk_slash_hist; stk_last_activity =
                 sigma.stk_last_activity; stk_deactivated =
                 sigma.stk_deactivated; stk_delegated_set =
                 sigma.stk_delegated_set; stk_already_denounced =
                 sigma.stk_already_denounced }
            else if Z.eqb k Big_int_Z.zero_big_int
                 then None
                 else if not (list_contains caller sigma.stk_delegated_set)
                      then None
                      else if (&&)
                                (Z.eqb sigma.stk_staked_frozen
                                  Big_int_Z.zero_big_int)
                                (Z.ltb Big_int_Z.zero_big_int
                                  sigma.stk_total_shares)
                           then None
                           else let sf = sigma.stk_staked_frozen in
                                let ts = sigma.stk_total_shares in
                                let p = do_mint delta sf ts in
                                let new_del =
                                  Z.max Big_int_Z.zero_big_int
                                    (Z.sub sigma.stk_delegated delta)
                                in
                                Some { stk_staked_frozen = (Z.add sf delta);
                                stk_total_shares = (Z.add ts p);
                                stk_self_stake = sigma.stk_self_stake;
                                stk_delegated = new_del;
                                stk_min_delegated_in_cycle =
                                sigma.stk_min_delegated_in_cycle;
                                stk_snap_min = sigma.stk_snap_min;
                                stk_ledger =
                                (staker_update caller
                                  (Z.add
                                    (staker_lookup caller sigma.stk_ledger) p)
                                  sigma.stk_ledger);
                                stk_queue = sigma.stk_queue;
                                stk_unstaked_frz = sigma.stk_unstaked_frz;
                                stk_initial_frz = sigma.stk_initial_frz;
                                stk_forbidden = sigma.stk_forbidden;
                                stk_pending = sigma.stk_pending;
                                stk_slash_hist = sigma.stk_slash_hist;
                                stk_last_activity = sigma.stk_last_activity;
                                stk_deactivated = sigma.stk_deactivated;
                                stk_delegated_set = sigma.stk_delegated_set;
                                stk_already_denounced =
                                sigma.stk_already_denounced }

(** val shares_of_tez :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let shares_of_tez tau sf ts =
  let u0 = Z.min (ceil_div (Z.mul tau ts) sf) ts in
  let t0 = do_redeem u0 sf ts in
  if Z.ltb tau t0 then Z.sub u0 Big_int_Z.unit_big_int else u0

(** val do_request_unstake :
    address -> address -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    staking_state -> staking_state option **)

let do_request_unstake delegate caller tau cycle sigma =
  if Z.ltb tau Big_int_Z.zero_big_int
  then None
  else if address_eqb caller delegate
       then if Z.ltb sigma.stk_self_stake tau
            then None
            else Some { stk_staked_frozen = sigma.stk_staked_frozen;
                   stk_total_shares = sigma.stk_total_shares;
                   stk_self_stake = (Z.sub sigma.stk_self_stake tau);
                   stk_delegated = (Z.add sigma.stk_delegated tau);
                   stk_min_delegated_in_cycle =
                   sigma.stk_min_delegated_in_cycle; stk_snap_min =
                   sigma.stk_snap_min; stk_ledger = sigma.stk_ledger;
                   stk_queue = ({ ureq_staker = delegate; ureq_cycle = cycle;
                   ureq_tez = tau } :: sigma.stk_queue); stk_unstaked_frz =
                   (cmap_set cycle
                     (Z.add (cmap_get cycle sigma.stk_unstaked_frz) tau)
                     sigma.stk_unstaked_frz);
                   stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
                   sigma.stk_forbidden; stk_pending = sigma.stk_pending;
                   stk_slash_hist = sigma.stk_slash_hist; stk_last_activity =
                   sigma.stk_last_activity; stk_deactivated =
                   sigma.stk_deactivated; stk_delegated_set =
                   sigma.stk_delegated_set; stk_already_denounced =
                   sigma.stk_already_denounced }
       else let sf = sigma.stk_staked_frozen in
            let ts = sigma.stk_total_shares in
            let bal = staker_lookup caller sigma.stk_ledger in
            if Z.eqb sf Big_int_Z.zero_big_int
            then Some { stk_staked_frozen = sf; stk_total_shares =
                   (Z.sub ts bal); stk_self_stake = sigma.stk_self_stake;
                   stk_delegated = sigma.stk_delegated;
                   stk_min_delegated_in_cycle =
                   sigma.stk_min_delegated_in_cycle; stk_snap_min =
                   sigma.stk_snap_min; stk_ledger =
                   (staker_update caller Big_int_Z.zero_big_int
                     sigma.stk_ledger);
                   stk_queue = ({ ureq_staker = caller; ureq_cycle = cycle;
                   ureq_tez = Big_int_Z.zero_big_int } :: sigma.stk_queue);
                   stk_unstaked_frz = sigma.stk_unstaked_frz;
                   stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
                   sigma.stk_forbidden; stk_pending = sigma.stk_pending;
                   stk_slash_hist = sigma.stk_slash_hist; stk_last_activity =
                   sigma.stk_last_activity; stk_deactivated =
                   sigma.stk_deactivated; stk_delegated_set =
                   sigma.stk_delegated_set; stk_already_denounced =
                   sigma.stk_already_denounced }
            else let max_tez = do_redeem bal sf ts in
                 if Z.leb max_tez tau
                 then Some { stk_staked_frozen = (Z.sub sf max_tez);
                        stk_total_shares = (Z.sub ts bal); stk_self_stake =
                        sigma.stk_self_stake; stk_delegated =
                        (Z.add sigma.stk_delegated max_tez);
                        stk_min_delegated_in_cycle =
                        sigma.stk_min_delegated_in_cycle; stk_snap_min =
                        sigma.stk_snap_min; stk_ledger =
                        (staker_update caller Big_int_Z.zero_big_int
                          sigma.stk_ledger);
                        stk_queue = ({ ureq_staker = caller; ureq_cycle =
                        cycle; ureq_tez = max_tez } :: sigma.stk_queue);
                        stk_unstaked_frz =
                        (cmap_set cycle
                          (Z.add (cmap_get cycle sigma.stk_unstaked_frz)
                            max_tez)
                          sigma.stk_unstaked_frz);
                        stk_initial_frz = sigma.stk_initial_frz;
                        stk_forbidden = sigma.stk_forbidden; stk_pending =
                        sigma.stk_pending; stk_slash_hist =
                        sigma.stk_slash_hist; stk_last_activity =
                        sigma.stk_last_activity; stk_deactivated =
                        sigma.stk_deactivated; stk_delegated_set =
                        sigma.stk_delegated_set; stk_already_denounced =
                        sigma.stk_already_denounced }
                 else let u = Z.min (shares_of_tez tau sf ts) bal in
                      let t = do_redeem u sf ts in
                      Some { stk_staked_frozen = (Z.sub sf t);
                      stk_total_shares = (Z.sub ts u); stk_self_stake =
                      sigma.stk_self_stake; stk_delegated =
                      (Z.add sigma.stk_delegated t);
                      stk_min_delegated_in_cycle =
                      sigma.stk_min_delegated_in_cycle; stk_snap_min =
                      sigma.stk_snap_min; stk_ledger =
                      (staker_update caller
                        (Z.sub (staker_lookup caller sigma.stk_ledger) u)
                        sigma.stk_ledger);
                      stk_queue = ({ ureq_staker = caller; ureq_cycle =
                      cycle; ureq_tez = t } :: sigma.stk_queue);
                      stk_unstaked_frz =
                      (cmap_set cycle
                        (Z.add (cmap_get cycle sigma.stk_unstaked_frz) t)
                        sigma.stk_unstaked_frz);
                      stk_initial_frz = sigma.stk_initial_frz;
                      stk_forbidden = sigma.stk_forbidden; stk_pending =
                      sigma.stk_pending; stk_slash_hist =
                      sigma.stk_slash_hist; stk_last_activity =
                      sigma.stk_last_activity; stk_deactivated =
                      sigma.stk_deactivated; stk_delegated_set =
                      sigma.stk_delegated_set; stk_already_denounced =
                      sigma.stk_already_denounced }

(** val do_reward :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    (Big_int_Z.big_int * Big_int_Z.big_int) -> Big_int_Z.big_int ->
    staking_state -> staking_state option **)

let do_reward g k e snap rho sigma =
  if Z.ltb rho Big_int_Z.zero_big_int
  then None
  else Some (apply_reward g k e snap sigma rho)

(** val tick_baker_cycle_end :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int ->
    (Big_int_Z.big_int * Big_int_Z.big_int) -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> staking_state -> staking_state option **)

let tick_baker_cycle_end rightsDelay tolerableInactivity g k e snap cycle rho sigma =
  if Z.ltb rho Big_int_Z.zero_big_int
  then None
  else let s1 = apply_reward g k e snap sigma rho in
       let applicable =
         List.filter (fun mp -> Z.ltb (fst mp) cycle) s1.stk_pending
       in
       let remaining =
         List.filter (fun mp -> not (Z.ltb (fst mp) cycle)) s1.stk_pending
       in
       let s2 =
         (fun f l a -> List.fold_left f a l) (apply_one_pending g k)
           applicable s1
       in
       let snap_unforbid = Z.add s2.stk_self_stake (allowed_ext g k s2) in
       let s3 = { stk_staked_frozen = s2.stk_staked_frozen;
         stk_total_shares = s2.stk_total_shares; stk_self_stake =
         s2.stk_self_stake; stk_delegated = s2.stk_delegated;
         stk_min_delegated_in_cycle = s2.stk_min_delegated_in_cycle;
         stk_snap_min = s2.stk_snap_min; stk_ledger = s2.stk_ledger;
         stk_queue = s2.stk_queue; stk_unstaked_frz = s2.stk_unstaked_frz;
         stk_initial_frz =
         (cmap_set (Z.sub (Z.add cycle rightsDelay) Big_int_Z.unit_big_int)
           snap_unforbid s2.stk_initial_frz);
         stk_forbidden = s2.stk_forbidden; stk_pending = remaining;
         stk_slash_hist = s2.stk_slash_hist; stk_last_activity =
         (if (&&) (not sigma.stk_forbidden) (not sigma.stk_deactivated)
          then cycle
          else sigma.stk_last_activity);
         stk_deactivated = s2.stk_deactivated; stk_delegated_set =
         s2.stk_delegated_set; stk_already_denounced =
         s2.stk_already_denounced }
       in
       let new_cycle = Z.add cycle Big_int_Z.unit_big_int in
       let new_forbidden =
         if s3.stk_forbidden
         then let pending_clear =
                match s3.stk_pending with
                | [] -> true
                | _ :: _ -> false
              in
              let stake_ok =
                Z.geb (Z.add s3.stk_self_stake s3.stk_staked_frozen)
                  (cmap_get new_cycle s3.stk_initial_frz)
              in
              not ((&&) pending_clear stake_ok)
         else false
       in
       let new_deactivated =
         if s3.stk_deactivated
         then true
         else Z.ltb tolerableInactivity (Z.sub new_cycle s3.stk_last_activity)
       in
       Some { stk_staked_frozen = s3.stk_staked_frozen; stk_total_shares =
       s3.stk_total_shares; stk_self_stake = s3.stk_self_stake;
       stk_delegated = s3.stk_delegated; stk_min_delegated_in_cycle =
       s3.stk_delegated; stk_snap_min = s3.stk_min_delegated_in_cycle;
       stk_ledger = s3.stk_ledger; stk_queue = s3.stk_queue;
       stk_unstaked_frz = s3.stk_unstaked_frz; stk_initial_frz =
       s3.stk_initial_frz; stk_forbidden = new_forbidden; stk_pending =
       s3.stk_pending; stk_slash_hist = s3.stk_slash_hist;
       stk_last_activity = s3.stk_last_activity; stk_deactivated =
       new_deactivated; stk_delegated_set = s3.stk_delegated_set;
       stk_already_denounced = s3.stk_already_denounced }

(** val do_denounce :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> misbehaviour -> bool -> Big_int_Z.big_int ->
    staking_state -> staking_state option **)

let do_denounce r p p_db n m level round mb is_self cycle sigma =
  let p0 = do_slash_pct p p_db n mb in
  let k = mb_kind_of mb in
  if Z.ltb cycle m
  then None
  else if Z.leb (Z.add m r) cycle
       then None
       else if Z.leb (Big_int_Z.mult_int_big_int 2
                 (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
                 (Big_int_Z.mult_int_big_int 2
                 ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
                 (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
                 (Big_int_Z.mult_int_big_int 2
                 ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
                 ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
                 ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
                 (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
                 Big_int_Z.unit_big_int)))))))))))))
                 (cmap_get m sigma.stk_slash_hist)
            then None
            else if sigma.stk_deactivated
                 then None
                 else if sigma.stk_forbidden
                      then None
                      else if already_denounced m level round k
                                sigma.stk_already_denounced
                           then None
                           else Some { stk_staked_frozen =
                                  sigma.stk_staked_frozen; stk_total_shares =
                                  sigma.stk_total_shares; stk_self_stake =
                                  sigma.stk_self_stake; stk_delegated =
                                  sigma.stk_delegated;
                                  stk_min_delegated_in_cycle =
                                  sigma.stk_min_delegated_in_cycle;
                                  stk_snap_min = sigma.stk_snap_min;
                                  stk_ledger = sigma.stk_ledger; stk_queue =
                                  sigma.stk_queue; stk_unstaked_frz =
                                  sigma.stk_unstaked_frz; stk_initial_frz =
                                  sigma.stk_initial_frz; stk_forbidden =
                                  true; stk_pending = ((m, (p0,
                                  is_self)) :: sigma.stk_pending);
                                  stk_slash_hist = sigma.stk_slash_hist;
                                  stk_last_activity =
                                  sigma.stk_last_activity; stk_deactivated =
                                  sigma.stk_deactivated; stk_delegated_set =
                                  sigma.stk_delegated_set;
                                  stk_already_denounced = ((((m, level),
                                  round), k) :: sigma.stk_already_denounced) }

(** val do_reactivate :
    Big_int_Z.big_int -> staking_state -> staking_state option **)

let do_reactivate cycle sigma =
  if not sigma.stk_deactivated
  then None
  else Some { stk_staked_frozen = sigma.stk_staked_frozen; stk_total_shares =
         sigma.stk_total_shares; stk_self_stake = sigma.stk_self_stake;
         stk_delegated = sigma.stk_delegated; stk_min_delegated_in_cycle =
         sigma.stk_min_delegated_in_cycle; stk_snap_min = sigma.stk_snap_min;
         stk_ledger = sigma.stk_ledger; stk_queue = sigma.stk_queue;
         stk_unstaked_frz = sigma.stk_unstaked_frz; stk_initial_frz =
         sigma.stk_initial_frz; stk_forbidden = sigma.stk_forbidden;
         stk_pending = sigma.stk_pending; stk_slash_hist =
         sigma.stk_slash_hist; stk_last_activity = cycle; stk_deactivated =
         false; stk_delegated_set = sigma.stk_delegated_set;
         stk_already_denounced = sigma.stk_already_denounced }

(** val queue_find :
    address -> Big_int_Z.big_int -> unstake_req list -> unstake_req option **)

let rec queue_find staker c = function
| [] -> None
| r :: rest ->
  if (&&) (address_eqb r.ureq_staker staker) (Z.eqb r.ureq_cycle c)
  then Some r
  else queue_find staker c rest

(** val queue_remove_one :
    address -> Big_int_Z.big_int -> unstake_req list -> unstake_req list **)

let rec queue_remove_one staker c = function
| [] -> []
| r :: rest ->
  if (&&) (address_eqb r.ureq_staker staker) (Z.eqb r.ureq_cycle c)
  then rest
  else r :: (queue_remove_one staker c rest)

(** val do_finalize :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state -> staking_state
    option **)

let do_finalize d r sp staker c cycle sigma =
  match queue_find staker c sigma.stk_queue with
  | Some r0 ->
    if Z.ltb cycle (Z.add (Z.add c d) r)
    then None
    else let pay = do_payout sp sigma r0.ureq_tez c in
         Some { stk_staked_frozen = sigma.stk_staked_frozen;
         stk_total_shares = sigma.stk_total_shares; stk_self_stake =
         sigma.stk_self_stake; stk_delegated =
         (Z.max Big_int_Z.zero_big_int
           (Z.sub sigma.stk_delegated r0.ureq_tez));
         stk_min_delegated_in_cycle = sigma.stk_min_delegated_in_cycle;
         stk_snap_min = sigma.stk_snap_min; stk_ledger = sigma.stk_ledger;
         stk_queue = (queue_remove_one staker c sigma.stk_queue);
         stk_unstaked_frz =
         (cmap_set c (Z.sub (cmap_get c sigma.stk_unstaked_frz) pay)
           sigma.stk_unstaked_frz);
         stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
         sigma.stk_forbidden; stk_pending = sigma.stk_pending;
         stk_slash_hist = sigma.stk_slash_hist; stk_last_activity =
         sigma.stk_last_activity; stk_deactivated = sigma.stk_deactivated;
         stk_delegated_set = sigma.stk_delegated_set; stk_already_denounced =
         sigma.stk_already_denounced }
  | None -> None

(** val do_change_delegate :
    address -> Big_int_Z.big_int -> staking_state -> staking_state option **)

let do_change_delegate caller cycle sigma =
  let sf = sigma.stk_staked_frozen in
  let ts = sigma.stk_total_shares in
  let bal = staker_lookup caller sigma.stk_ledger in
  if Z.eqb bal Big_int_Z.zero_big_int
  then Some { stk_staked_frozen = sigma.stk_staked_frozen; stk_total_shares =
         sigma.stk_total_shares; stk_self_stake = sigma.stk_self_stake;
         stk_delegated = sigma.stk_delegated; stk_min_delegated_in_cycle =
         sigma.stk_min_delegated_in_cycle; stk_snap_min = sigma.stk_snap_min;
         stk_ledger = sigma.stk_ledger; stk_queue = sigma.stk_queue;
         stk_unstaked_frz = sigma.stk_unstaked_frz; stk_initial_frz =
         sigma.stk_initial_frz; stk_forbidden = sigma.stk_forbidden;
         stk_pending = sigma.stk_pending; stk_slash_hist =
         sigma.stk_slash_hist; stk_last_activity = sigma.stk_last_activity;
         stk_deactivated = sigma.stk_deactivated; stk_delegated_set =
         (list_remove caller sigma.stk_delegated_set);
         stk_already_denounced = sigma.stk_already_denounced }
  else if Z.eqb sf Big_int_Z.zero_big_int
       then Some { stk_staked_frozen = sf; stk_total_shares = (Z.sub ts bal);
              stk_self_stake = sigma.stk_self_stake; stk_delegated =
              sigma.stk_delegated; stk_min_delegated_in_cycle =
              sigma.stk_min_delegated_in_cycle; stk_snap_min =
              sigma.stk_snap_min; stk_ledger =
              (staker_update caller Big_int_Z.zero_big_int sigma.stk_ledger);
              stk_queue = ({ ureq_staker = caller; ureq_cycle = cycle;
              ureq_tez = Big_int_Z.zero_big_int } :: sigma.stk_queue);
              stk_unstaked_frz = sigma.stk_unstaked_frz; stk_initial_frz =
              sigma.stk_initial_frz; stk_forbidden = sigma.stk_forbidden;
              stk_pending = sigma.stk_pending; stk_slash_hist =
              sigma.stk_slash_hist; stk_last_activity =
              sigma.stk_last_activity; stk_deactivated =
              sigma.stk_deactivated; stk_delegated_set =
              (list_remove caller sigma.stk_delegated_set);
              stk_already_denounced = sigma.stk_already_denounced }
       else let t = do_redeem bal sf ts in
            Some { stk_staked_frozen = (Z.sub sf t); stk_total_shares =
            (Z.sub ts bal); stk_self_stake = sigma.stk_self_stake;
            stk_delegated = sigma.stk_delegated; stk_min_delegated_in_cycle =
            sigma.stk_min_delegated_in_cycle; stk_snap_min =
            sigma.stk_snap_min; stk_ledger =
            (staker_update caller Big_int_Z.zero_big_int sigma.stk_ledger);
            stk_queue = ({ ureq_staker = caller; ureq_cycle = cycle;
            ureq_tez = t } :: sigma.stk_queue); stk_unstaked_frz =
            (cmap_set cycle (Z.add (cmap_get cycle sigma.stk_unstaked_frz) t)
              sigma.stk_unstaked_frz);
            stk_initial_frz = sigma.stk_initial_frz; stk_forbidden =
            sigma.stk_forbidden; stk_pending = sigma.stk_pending;
            stk_slash_hist = sigma.stk_slash_hist; stk_last_activity =
            sigma.stk_last_activity; stk_deactivated = sigma.stk_deactivated;
            stk_delegated_set = (list_remove caller sigma.stk_delegated_set);
            stk_already_denounced = sigma.stk_already_denounced }

(** val do_set_delegate :
    address -> address -> staking_state -> staking_state option **)

let do_set_delegate delegate caller sigma =
  if address_eqb caller delegate
  then None
  else if (&&) (Z.eqb sigma.stk_staked_frozen Big_int_Z.zero_big_int)
            (Z.ltb Big_int_Z.zero_big_int sigma.stk_total_shares)
       then None
       else Some { stk_staked_frozen = sigma.stk_staked_frozen;
              stk_total_shares = sigma.stk_total_shares; stk_self_stake =
              sigma.stk_self_stake; stk_delegated = sigma.stk_delegated;
              stk_min_delegated_in_cycle = sigma.stk_min_delegated_in_cycle;
              stk_snap_min = sigma.stk_snap_min; stk_ledger =
              sigma.stk_ledger; stk_queue = sigma.stk_queue;
              stk_unstaked_frz = sigma.stk_unstaked_frz; stk_initial_frz =
              sigma.stk_initial_frz; stk_forbidden = sigma.stk_forbidden;
              stk_pending = sigma.stk_pending; stk_slash_hist =
              sigma.stk_slash_hist; stk_last_activity =
              sigma.stk_last_activity; stk_deactivated =
              sigma.stk_deactivated; stk_delegated_set =
              (list_add caller sigma.stk_delegated_set);
              stk_already_denounced = sigma.stk_already_denounced }

type consensus_history = (Big_int_Z.big_int * address) list

type network_state = { bakers : (address * staking_state) list;
                       current_cycle : Big_int_Z.big_int;
                       net_selection : (address * cmap_pair) list;
                       net_consensus : (address * consensus_history) list }

(** val bakers : network_state -> (address * staking_state) list **)

let bakers n =
  n.bakers

(** val current_cycle : network_state -> Big_int_Z.big_int **)

let current_cycle n =
  n.current_cycle

(** val net_selection : network_state -> (address * cmap_pair) list **)

let net_selection n =
  n.net_selection

(** val initial_network_state : network_state **)

let initial_network_state =
  { bakers = []; current_cycle = Big_int_Z.zero_big_int; net_selection = [];
    net_consensus = [] }

(** val net_lookup_bakers :
    address -> (address * staking_state) list -> staking_state **)

let rec net_lookup_bakers b = function
| [] -> initial_staking_state
| p :: rest ->
  let (k, s) = p in if address_eqb k b then s else net_lookup_bakers b rest

(** val net_lookup : address -> network_state -> staking_state **)

let net_lookup b n =
  net_lookup_bakers b n.bakers

(** val net_update_bakers :
    address -> staking_state -> (address * staking_state) list ->
    (address * staking_state) list **)

let rec net_update_bakers b s = function
| [] -> (b, s) :: []
| p :: rest ->
  let (k, t) = p in
  if address_eqb k b
  then (k, s) :: rest
  else (k, t) :: (net_update_bakers b s rest)

(** val net_update :
    address -> staking_state -> network_state -> network_state **)

let net_update b s n =
  { bakers = (net_update_bakers b s n.bakers); current_cycle =
    n.current_cycle; net_selection = n.net_selection; net_consensus =
    n.net_consensus }

(** val net_sel_lookup_entries :
    address -> (address * cmap_pair) list -> cmap_pair **)

let rec net_sel_lookup_entries b = function
| [] -> []
| p :: rest ->
  let (k, m) = p in
  if address_eqb k b then m else net_sel_lookup_entries b rest

(** val net_sel_lookup : address -> network_state -> cmap_pair **)

let net_sel_lookup b n =
  net_sel_lookup_entries b n.net_selection

(** val net_sel_update_entries :
    address -> cmap_pair -> (address * cmap_pair) list ->
    (address * cmap_pair) list **)

let rec net_sel_update_entries b m = function
| [] -> (b, m) :: []
| p :: rest ->
  let (k, m0) = p in
  if address_eqb k b
  then (k, m) :: rest
  else (k, m0) :: (net_sel_update_entries b m rest)

(** val net_sel_set :
    address -> Big_int_Z.big_int -> (Big_int_Z.big_int * Big_int_Z.big_int)
    -> network_state -> network_state **)

let net_sel_set b c v n =
  let m = net_sel_lookup b n in
  let m' = cmap_pair_set c v m in
  { bakers = n.bakers; current_cycle = n.current_cycle; net_selection =
  (net_sel_update_entries b m' n.net_selection); net_consensus =
  n.net_consensus }

(** val do_stake_net :
    Big_int_Z.big_int -> address -> address -> Big_int_Z.big_int ->
    network_state -> network_state option **)

let do_stake_net k b caller delta n =
  match do_stake k b caller delta (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val do_request_unstake_net :
    address -> address -> Big_int_Z.big_int -> network_state -> network_state
    option **)

let do_request_unstake_net b caller tau n =
  match do_request_unstake b caller tau n.current_cycle (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val do_attesting_reward_net :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
    Big_int_Z.big_int -> network_state -> network_state option **)

let do_attesting_reward_net g k e b rho n =
  let baker_state = net_lookup b n in
  let last_cycle = Z.sub n.current_cycle Big_int_Z.unit_big_int in
  if Z.eqb baker_state.stk_last_activity last_cycle
  then let snap = cmap_pair_get n.current_cycle (net_sel_lookup b n) in
       (match do_reward g k e snap rho baker_state with
        | Some s' -> Some (net_update b s' n)
        | None -> None)
  else Some n

(** val do_reward_net :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
    Big_int_Z.big_int -> network_state -> network_state option **)

let do_reward_net g k e b rho n =
  let snap = cmap_pair_get n.current_cycle (net_sel_lookup b n) in
  (match do_reward g k e snap rho (net_lookup b n) with
   | Some s' ->
     let s'' = { stk_staked_frozen = s'.stk_staked_frozen; stk_total_shares =
       s'.stk_total_shares; stk_self_stake = s'.stk_self_stake;
       stk_delegated = s'.stk_delegated; stk_min_delegated_in_cycle =
       s'.stk_min_delegated_in_cycle; stk_snap_min = s'.stk_snap_min;
       stk_ledger = s'.stk_ledger; stk_queue = s'.stk_queue;
       stk_unstaked_frz = s'.stk_unstaked_frz; stk_initial_frz =
       s'.stk_initial_frz; stk_forbidden = s'.stk_forbidden; stk_pending =
       s'.stk_pending; stk_slash_hist = s'.stk_slash_hist;
       stk_last_activity = n.current_cycle; stk_deactivated =
       s'.stk_deactivated; stk_delegated_set = s'.stk_delegated_set;
       stk_already_denounced = s'.stk_already_denounced }
     in
     Some (net_update b s'' n)
   | None -> None)

(** val do_denounce_net :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> address -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> misbehaviour -> address -> network_state ->
    network_state option **)

let do_denounce_net r p p_db n b m level round mb rewarded n0 =
  let is_self = address_eqb b rewarded in
  (match do_denounce r p p_db n m level round mb is_self n0.current_cycle
           (net_lookup b n0) with
   | Some s' -> Some (net_update b s' n0)
   | None -> None)

(** val do_finalize_net :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
    address -> Big_int_Z.big_int -> network_state -> network_state option **)

let do_finalize_net d r sp b staker c n =
  match do_finalize d r sp staker c n.current_cycle (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val do_change_delegate_net :
    address -> address -> network_state -> network_state option **)

let do_change_delegate_net b caller n =
  match do_change_delegate caller n.current_cycle (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val do_set_delegate_net :
    address -> address -> network_state -> network_state option **)

let do_set_delegate_net b caller n =
  match do_set_delegate b caller (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val do_reactivate_net :
    address -> network_state -> network_state option **)

let do_reactivate_net b n =
  match do_reactivate n.current_cycle (net_lookup b n) with
  | Some s' -> Some (net_update b s' n)
  | None -> None

(** val sum_rights_entries :
    ((address * Big_int_Z.big_int) * address) list -> Big_int_Z.big_int **)

let rec sum_rights_entries = function
| [] -> Big_int_Z.zero_big_int
| p :: rest ->
  let (p0, _) = p in let (_, n_i) = p0 in Z.add n_i (sum_rights_entries rest)

(** val do_denounce_batch_baker :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    ((address * Big_int_Z.big_int) * address) list -> network_state ->
    network_state option **)

let rec do_denounce_batch_baker r p p_db n m level round combined_n cycle entries n0 =
  match entries with
  | [] -> Some n0
  | p0 :: rest ->
    let (p1, rewarded) = p0 in
    let (b, _) = p1 in
    let is_self = address_eqb b rewarded in
    (match do_denounce r p p_db n m level round (Double_attestation
             combined_n) is_self cycle (net_lookup b n0) with
     | Some s' ->
       do_denounce_batch_baker r p p_db n m level round combined_n cycle rest
         (net_update b s' n0)
     | None -> None)

(** val do_denounce_batch_net :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> ((address * Big_int_Z.big_int) * address) list ->
    network_state -> network_state option **)

let do_denounce_batch_net r p p_db n m level round entries n0 =
  let combined_n = sum_rights_entries entries in
  do_denounce_batch_baker r p p_db n m level round combined_n
    n0.current_cycle entries n0

(** val consensus_lookup_entries :
    address -> (address * consensus_history) list -> consensus_history **)

let rec consensus_lookup_entries b = function
| [] -> []
| p :: rest ->
  let (k, h) = p in
  if address_eqb k b then h else consensus_lookup_entries b rest

(** val consensus_update_entries :
    address -> consensus_history -> (address * consensus_history) list ->
    (address * consensus_history) list **)

let rec consensus_update_entries b h = function
| [] -> (b, h) :: []
| p :: rest ->
  let (k, h0) = p in
  if address_eqb k b
  then (k, h) :: rest
  else (k, h0) :: (consensus_update_entries b h rest)

(** val consensus_at_or_before_aux :
    Big_int_Z.big_int -> consensus_history -> Big_int_Z.big_int -> address ->
    address **)

let rec consensus_at_or_before_aux cycle h best_key best_val =
  match h with
  | [] -> best_val
  | p :: rest ->
    let (k, v) = p in
    if Z.leb k cycle
    then if (||) (Z.ltb best_key Big_int_Z.zero_big_int) (Z.ltb best_key k)
         then consensus_at_or_before_aux cycle rest k v
         else consensus_at_or_before_aux cycle rest best_key best_val
    else consensus_at_or_before_aux cycle rest best_key best_val

(** val consensus_at_or_before :
    Big_int_Z.big_int -> consensus_history -> address -> address **)

let consensus_at_or_before cycle h fallback =
  consensus_at_or_before_aux cycle h (Big_int_Z.minus_big_int
    Big_int_Z.unit_big_int) fallback

(** val historical_consensus_pkh :
    address -> Big_int_Z.big_int -> network_state -> address **)

let historical_consensus_pkh b cycle n =
  let h = consensus_lookup_entries b n.net_consensus in
  consensus_at_or_before cycle h b

(** val do_register_consensus_update_net :
    Big_int_Z.big_int -> address -> address -> network_state -> network_state
    option **)

let do_register_consensus_update_net consensusKeyActivationDelay b new_pkh n =
  let activation_cycle =
    Z.add (Z.add n.current_cycle consensusKeyActivationDelay)
      Big_int_Z.unit_big_int
  in
  let h = consensus_lookup_entries b n.net_consensus in
  let h' = (activation_cycle, new_pkh) :: h in
  Some { bakers = n.bakers; current_cycle = n.current_cycle; net_selection =
  n.net_selection; net_consensus =
  (consensus_update_entries b h' n.net_consensus) }

(** val tick_all_bakers_with_sel :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> (address * staking_state) list ->
    (address * cmap_pair) list -> ((address * staking_state)
    list * (address * cmap_pair) list) option **)

let rec tick_all_bakers_with_sel rightsDelay tolerableInactivity g l w k e consensus_rights_delay cycle rho ps sel =
  match ps with
  | [] -> Some ([], sel)
  | p :: rest ->
    let (b, s) = p in
    let snap_in = cmap_pair_get cycle (net_sel_lookup_entries b sel) in
    (match tick_baker_cycle_end rightsDelay tolerableInactivity g k e snap_in
             cycle rho s with
     | Some s' ->
       let snap_out = snap_value g l w k s' in
       let inner = net_sel_lookup_entries b sel in
       let inner' =
         cmap_pair_set
           (Z.add (Z.add cycle Big_int_Z.unit_big_int) consensus_rights_delay)
           snap_out inner
       in
       let sel' = net_sel_update_entries b inner' sel in
       (match tick_all_bakers_with_sel rightsDelay tolerableInactivity g l w
                k e consensus_rights_delay cycle rho rest sel' with
        | Some p0 ->
          let (rest', sel'') = p0 in Some (((b, s') :: rest'), sel'')
        | None -> None)
     | None -> None)

(** val do_global_tick :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    network_state -> network_state option **)

let do_global_tick rightsDelay tolerableInactivity g l w k e consensus_rights_delay rho n =
  if Z.ltb rho Big_int_Z.zero_big_int
  then None
  else (match tick_all_bakers_with_sel rightsDelay tolerableInactivity g l w
                k e consensus_rights_delay n.current_cycle rho n.bakers
                n.net_selection with
        | Some p ->
          let (ps', sel') = p in
          Some { bakers = ps'; current_cycle =
          (Z.add n.current_cycle Big_int_Z.unit_big_int); net_selection =
          sel'; net_consensus = n.net_consensus }
        | None -> None)

type issuance_weights = { iw_base_total_issued_per_minute : Big_int_Z.big_int;
                          iw_baking_reward_fixed_portion_weight : Big_int_Z.big_int;
                          iw_baking_reward_bonus_weight : Big_int_Z.big_int;
                          iw_attesting_reward_weight : Big_int_Z.big_int;
                          iw_other_weights_sum : Big_int_Z.big_int }

(** val sum_weights : issuance_weights -> Big_int_Z.big_int **)

let sum_weights w =
  Z.add
    (Z.add
      (Z.add w.iw_baking_reward_fixed_portion_weight
        w.iw_baking_reward_bonus_weight)
      w.iw_attesting_reward_weight)
    w.iw_other_weights_sum

(** val tez_from_weights :
    issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

let tez_from_weights w weight block_delay_seconds ai_coeff_num ai_coeff_den =
  let base = w.iw_base_total_issued_per_minute in
  let sw = sum_weights w in
  let stage1_denom =
    Z.mul sw (Big_int_Z.mult_int_big_int 2 (Big_int_Z.mult_int_big_int 2
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      ((fun x -> Big_int_Z.succ_big_int (Big_int_Z.mult_int_big_int 2 x))
      Big_int_Z.unit_big_int)))))
  in
  if Z.eqb stage1_denom Big_int_Z.zero_big_int
  then Big_int_Z.zero_big_int
  else let base_rewards =
         Z.div (Z.mul (Z.mul base weight) block_delay_seconds) stage1_denom
       in
       if Z.eqb ai_coeff_den Big_int_Z.zero_big_int
       then Big_int_Z.zero_big_int
       else Z.div (Z.mul base_rewards ai_coeff_num) ai_coeff_den

(** val per_block_fixed_reward :
    issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int **)

let per_block_fixed_reward w block_delay_seconds ai_coeff_num ai_coeff_den =
  tez_from_weights w w.iw_baking_reward_fixed_portion_weight
    block_delay_seconds ai_coeff_num ai_coeff_den

(** val per_block_bonus_reward :
    issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let per_block_bonus_reward w block_delay_seconds ai_coeff_num ai_coeff_den slots_attested committee_size =
  let full =
    tez_from_weights w w.iw_baking_reward_bonus_weight block_delay_seconds
      ai_coeff_num ai_coeff_den
  in
  if Z.eqb committee_size Big_int_Z.zero_big_int
  then Big_int_Z.zero_big_int
  else Z.mul (Z.div full committee_size) slots_attested

(** val per_block_proposer_reward :
    issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let per_block_proposer_reward w block_delay_seconds ai_coeff_num ai_coeff_den slots_attested committee_size =
  Z.add
    (per_block_fixed_reward w block_delay_seconds ai_coeff_num ai_coeff_den)
    (per_block_bonus_reward w block_delay_seconds ai_coeff_num ai_coeff_den
      slots_attested committee_size)

(** val per_block_baker_reward :
    issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> Big_int_Z.big_int **)

let per_block_baker_reward w block_delay_seconds ai_coeff_num ai_coeff_den =
  Z.add
    (Z.add
      (tez_from_weights w w.iw_baking_reward_fixed_portion_weight
        block_delay_seconds ai_coeff_num ai_coeff_den)
      (tez_from_weights w w.iw_baking_reward_bonus_weight block_delay_seconds
        ai_coeff_num ai_coeff_den))
    (tez_from_weights w w.iw_attesting_reward_weight block_delay_seconds
      ai_coeff_num ai_coeff_den)

(** val baker_total_frozen : staking_state -> Big_int_Z.big_int **)

let baker_total_frozen sigma =
  Z.add sigma.stk_self_stake sigma.stk_staked_frozen

(** val baker_staking_weight : staking_state -> Big_int_Z.big_int **)

let baker_staking_weight sigma =
  Z.add (Z.add sigma.stk_self_stake sigma.stk_staked_frozen)
    sigma.stk_delegated

(** val has_minimal_frozen_stake_b :
    staking_state -> Big_int_Z.big_int -> bool **)

let has_minimal_frozen_stake_b sigma minimal_frozen_stake =
  Z.geb sigma.stk_self_stake minimal_frozen_stake

(** val has_minimal_stake_to_participate_b :
    staking_state -> Big_int_Z.big_int -> bool **)

let has_minimal_stake_to_participate_b sigma minimal_stake =
  Z.geb (baker_staking_weight sigma) minimal_stake

(** val eligible_baker :
    staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

let eligible_baker sigma minimal_frozen_stake minimal_stake =
  (&&)
    ((&&) (has_minimal_frozen_stake_b sigma minimal_frozen_stake)
      (has_minimal_stake_to_participate_b sigma minimal_stake))
    (not sigma.stk_forbidden)

(** val snap_baker_weight :
    (address * cmap_pair) list -> address -> Big_int_Z.big_int ->
    Big_int_Z.big_int **)

let snap_baker_weight sel b cycle =
  let p = cmap_pair_get cycle (net_sel_lookup_entries b sel) in
  Z.add (fst p) (snd p)

(** val stake_distribution_bakers_at :
    (address * cmap_pair) list -> (address * staking_state) list ->
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    (address * Big_int_Z.big_int) list **)

let rec stake_distribution_bakers_at sel ps cycle minimal_frozen_stake minimal_stake =
  match ps with
  | [] -> []
  | p :: rest ->
    let (a, sigma) = p in
    let tail =
      stake_distribution_bakers_at sel rest cycle minimal_frozen_stake
        minimal_stake
    in
    if eligible_baker sigma minimal_frozen_stake minimal_stake
    then (a, (snap_baker_weight sel a cycle)) :: tail
    else tail

(** val stake_distribution :
    network_state -> Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int -> (address * Big_int_Z.big_int) list **)

let stake_distribution n cycle minimal_frozen_stake minimal_stake =
  stake_distribution_bakers_at n.net_selection n.bakers cycle
    minimal_frozen_stake minimal_stake

(** val cumulative_cdf_aux :
    (address * Big_int_Z.big_int) list -> Big_int_Z.big_int ->
    (address * Big_int_Z.big_int) list **)

let rec cumulative_cdf_aux d acc =
  match d with
  | [] -> []
  | p :: rest ->
    let (a, w) = p in
    let acc' = Z.add acc w in (a, acc') :: (cumulative_cdf_aux rest acc')

(** val cumulative_cdf :
    (address * Big_int_Z.big_int) list -> (address * Big_int_Z.big_int) list **)

let cumulative_cdf d =
  cumulative_cdf_aux d Big_int_Z.zero_big_int

(** val baking_rights_sample_aux :
    (address * Big_int_Z.big_int) list -> Big_int_Z.big_int -> address option **)

let rec baking_rights_sample_aux cdf r =
  match cdf with
  | [] -> None
  | p :: rest ->
    let (a, c) = p in
    if Z.ltb r c then Some a else baking_rights_sample_aux rest r

(** val baking_rights_sample :
    (address * Big_int_Z.big_int) list -> Big_int_Z.big_int -> address option **)

let baking_rights_sample d r =
  baking_rights_sample_aux (cumulative_cdf d) r
