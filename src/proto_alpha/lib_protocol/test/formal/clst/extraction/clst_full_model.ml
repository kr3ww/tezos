
(** val negb : bool -> bool **)

let negb = function
| true -> false
| false -> true

type ('a, 'b) sum =
| Inl of 'a
| Inr of 'b

(** val fst : ('a1 * 'a2) -> 'a1 **)

let fst = function
| (x, _) -> x

(** val snd : ('a1 * 'a2) -> 'a2 **)

let snd = function
| (_, y) -> y

(** val length : 'a1 list -> int **)

let rec length = function
| [] -> 0
| _ :: l' -> Stdlib.succ (length l')

type comparison =
| Eq
| Lt
| Gt

module type EqLtLe =
 sig
  type t
 end

module MakeOrderTac =
 functor (O:EqLtLe) ->
 functor (P:sig
 end) ->
 struct
 end

module Nat =
 struct
  (** val compare : int -> int -> comparison **)

  let rec compare n m =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> Eq)
        (fun _ -> Lt)
        m)
      (fun n' ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> Gt)
        (fun m' -> compare n' m')
        m)
      n

  (** val eq_dec : int -> int -> bool **)

  let rec eq_dec n m =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> true)
        (fun _ -> false)
        m)
      (fun n0 ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> false)
        (fun n1 -> eq_dec n0 n1)
        m)
      n
 end

module Pos =
 struct
  (** val succ : int64 -> int64 **)

  let rec succ x =
    Clst_model_shims.pos_case
      (fun p -> Clst_model_shims.pos_double (succ p))
      (fun p -> Clst_model_shims.pos_succ_double p)
      (fun _ -> Clst_model_shims.pos_double 1L)
      x

  (** val add : int64 -> int64 -> int64 **)

  let rec add x y =
    Clst_model_shims.pos_case
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_double (add_carry p q))
        (fun q -> Clst_model_shims.pos_succ_double (add p q))
        (fun _ -> Clst_model_shims.pos_double (succ p))
        y)
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_succ_double (add p q))
        (fun q -> Clst_model_shims.pos_double (add p q))
        (fun _ -> Clst_model_shims.pos_succ_double p)
        y)
      (fun _ ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_double (succ q))
        (fun q -> Clst_model_shims.pos_succ_double q)
        (fun _ -> Clst_model_shims.pos_double 1L)
        y)
      x

  (** val add_carry : int64 -> int64 -> int64 **)

  and add_carry x y =
    Clst_model_shims.pos_case
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_succ_double (add_carry p q))
        (fun q -> Clst_model_shims.pos_double (add_carry p q))
        (fun _ -> Clst_model_shims.pos_succ_double (succ p))
        y)
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_double (add_carry p q))
        (fun q -> Clst_model_shims.pos_succ_double (add p q))
        (fun _ -> Clst_model_shims.pos_double (succ p))
        y)
      (fun _ ->
      Clst_model_shims.pos_case
        (fun q -> Clst_model_shims.pos_succ_double (succ q))
        (fun q -> Clst_model_shims.pos_double (succ q))
        (fun _ -> Clst_model_shims.pos_succ_double 1L)
        y)
      x

  (** val pred_double : int64 -> int64 **)

  let rec pred_double x =
    Clst_model_shims.pos_case
      (fun p -> Clst_model_shims.pos_succ_double (Clst_model_shims.pos_double
      p))
      (fun p -> Clst_model_shims.pos_succ_double (pred_double p))
      (fun _ -> 1L)
      x

  (** val mul : int64 -> int64 -> int64 **)

  let rec mul x y =
    Clst_model_shims.pos_case
      (fun p -> add y (Clst_model_shims.pos_double (mul p y)))
      (fun p -> Clst_model_shims.pos_double (mul p y))
      (fun _ -> y)
      x

  (** val compare_cont : comparison -> int64 -> int64 -> comparison **)

  let rec compare_cont r x y =
    Clst_model_shims.pos_case
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> compare_cont r p q)
        (fun q -> compare_cont Gt p q)
        (fun _ -> Gt)
        y)
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> compare_cont Lt p q)
        (fun q -> compare_cont r p q)
        (fun _ -> Gt)
        y)
      (fun _ ->
      Clst_model_shims.pos_case
        (fun _ -> Lt)
        (fun _ -> Lt)
        (fun _ -> r)
        y)
      x

  (** val compare : int64 -> int64 -> comparison **)

  let compare =
    compare_cont Eq

  (** val eqb : int64 -> int64 -> bool **)

  let rec eqb p q =
    Clst_model_shims.pos_case
      (fun p0 ->
      Clst_model_shims.pos_case
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        (fun _ -> false)
        q)
      (fun p0 ->
      Clst_model_shims.pos_case
        (fun _ -> false)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        q)
      (fun _ ->
      Clst_model_shims.pos_case
        (fun _ -> false)
        (fun _ -> false)
        (fun _ -> true)
        q)
      p
 end

module Z =
 struct
  (** val double : int64 -> int64 **)

  let double x =
    Clst_model_shims.z_case
      (fun _ -> 0L)
      (fun p -> (Clst_model_shims.pos_double p))
      (fun p -> Int64.neg (Clst_model_shims.pos_double p))
      x

  (** val succ_double : int64 -> int64 **)

  let succ_double x =
    Clst_model_shims.z_case
      (fun _ -> 1L)
      (fun p -> (Clst_model_shims.pos_succ_double p))
      (fun p -> Int64.neg (Pos.pred_double p))
      x

  (** val pred_double : int64 -> int64 **)

  let pred_double x =
    Clst_model_shims.z_case
      (fun _ -> Int64.neg 1L)
      (fun p -> (Pos.pred_double p))
      (fun p -> Int64.neg (Clst_model_shims.pos_succ_double p))
      x

  (** val pos_sub : int64 -> int64 -> int64 **)

  let rec pos_sub x y =
    Clst_model_shims.pos_case
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> double (pos_sub p q))
        (fun q -> succ_double (pos_sub p q))
        (fun _ -> (Clst_model_shims.pos_double p))
        y)
      (fun p ->
      Clst_model_shims.pos_case
        (fun q -> pred_double (pos_sub p q))
        (fun q -> double (pos_sub p q))
        (fun _ -> (Pos.pred_double p))
        y)
      (fun _ ->
      Clst_model_shims.pos_case
        (fun q -> Int64.neg (Clst_model_shims.pos_double q))
        (fun q -> Int64.neg (Pos.pred_double q))
        (fun _ -> 0L)
        y)
      x

  (** val opp : int64 -> int64 **)

  let opp x =
    Clst_model_shims.z_case
      (fun _ -> 0L)
      (fun x0 -> Int64.neg x0)
      (fun x0 -> x0)
      x

  (** val pos_div_eucl : int64 -> int64 -> int64 * int64 **)

  let rec pos_div_eucl a b =
    Clst_model_shims.pos_case
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' =
        Clst_model_shims.z_add
          (Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) r) 1L
      in
      if Clst_model_shims.z_ltb r' b
      then ((Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) q), r')
      else ((Clst_model_shims.z_add
              (Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) q) 1L),
             (Clst_model_shims.z_sub r' b)))
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' = Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) r in
      if Clst_model_shims.z_ltb r' b
      then ((Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) q), r')
      else ((Clst_model_shims.z_add
              (Clst_model_shims.z_mul (Clst_model_shims.pos_double 1L) q) 1L),
             (Clst_model_shims.z_sub r' b)))
      (fun _ ->
      if Clst_model_shims.z_leb (Clst_model_shims.pos_double 1L) b
      then (0L, 1L)
      else (1L, 0L))
      a

  (** val div_eucl : int64 -> int64 -> int64 * int64 **)

  let div_eucl a b =
    Clst_model_shims.z_case
      (fun _ -> (0L, 0L))
      (fun a' ->
      Clst_model_shims.z_case
        (fun _ -> (0L, a))
        (fun _ -> pos_div_eucl a' b)
        (fun b' ->
        let (q, r) = pos_div_eucl a' b' in
        (Clst_model_shims.z_case
           (fun _ -> ((opp q), 0L))
           (fun _ -> ((opp (Clst_model_shims.z_add q 1L)),
           (Clst_model_shims.z_add b r)))
           (fun _ -> ((opp (Clst_model_shims.z_add q 1L)),
           (Clst_model_shims.z_add b r)))
           r))
        b)
      (fun a' ->
      Clst_model_shims.z_case
        (fun _ -> (0L, a))
        (fun _ ->
        let (q, r) = pos_div_eucl a' b in
        (Clst_model_shims.z_case
           (fun _ -> ((opp q), 0L))
           (fun _ -> ((opp (Clst_model_shims.z_add q 1L)),
           (Clst_model_shims.z_sub b r)))
           (fun _ -> ((opp (Clst_model_shims.z_add q 1L)),
           (Clst_model_shims.z_sub b r)))
           r))
        (fun b' -> let (q, r) = pos_div_eucl a' b' in (q, (opp r)))
        b)
      a
 end

(** val fold_right : ('a2 -> 'a1 -> 'a1) -> 'a1 -> 'a2 list -> 'a1 **)

let rec fold_right f a0 = function
| [] -> a0
| b :: l0 -> f b (fold_right f a0 l0)

type 'x compare0 =
| LT
| EQ
| GT

module type OrderedType =
 sig
  type t

  val compare : t -> t -> t compare0

  val eq_dec : t -> t -> bool
 end

module OrderedTypeFacts =
 functor (O:OrderedType) ->
 struct
  module TO =
   struct
    type t = O.t
   end

  module IsTO =
   struct
   end

  module OrderTac = MakeOrderTac(TO)(IsTO)

  (** val eq_dec : O.t -> O.t -> bool **)

  let eq_dec =
    O.eq_dec

  (** val lt_dec : O.t -> O.t -> bool **)

  let lt_dec x y =
    match O.compare x y with
    | LT -> true
    | _ -> false

  (** val eqb : O.t -> O.t -> bool **)

  let eqb x y =
    if eq_dec x y then true else false
 end

module KeyOrderedType =
 functor (O:OrderedType) ->
 struct
  module MO = OrderedTypeFacts(O)
 end

module Raw =
 functor (X:OrderedType) ->
 struct
  module MX = OrderedTypeFacts(X)

  module PX = KeyOrderedType(X)

  type key = X.t

  type 'elt t = (X.t * 'elt) list

  (** val empty : 'a1 t **)

  let empty =
    []

  (** val is_empty : 'a1 t -> bool **)

  let is_empty = function
  | [] -> true
  | _ :: _ -> false

  (** val mem : key -> 'a1 t -> bool **)

  let rec mem k = function
  | [] -> false
  | p :: l ->
    let (k', _) = p in
    (match X.compare k k' with
     | LT -> false
     | EQ -> true
     | GT -> mem k l)

  (** val find : key -> 'a1 t -> 'a1 option **)

  let rec find k = function
  | [] -> None
  | p :: s' ->
    let (k', x) = p in
    (match X.compare k k' with
     | LT -> None
     | EQ -> Some x
     | GT -> find k s')

  (** val add : key -> 'a1 -> 'a1 t -> 'a1 t **)

  let rec add k x s = match s with
  | [] -> (k, x) :: []
  | p :: l ->
    let (k', y) = p in
    (match X.compare k k' with
     | LT -> (k, x) :: s
     | EQ -> (k, x) :: l
     | GT -> (k', y) :: (add k x l))

  (** val remove : key -> 'a1 t -> 'a1 t **)

  let rec remove k s = match s with
  | [] -> []
  | p :: l ->
    let (k', x) = p in
    (match X.compare k k' with
     | LT -> s
     | EQ -> l
     | GT -> (k', x) :: (remove k l))

  (** val elements : 'a1 t -> 'a1 t **)

  let elements m =
    m

  (** val fold : (key -> 'a1 -> 'a2 -> 'a2) -> 'a1 t -> 'a2 -> 'a2 **)

  let rec fold f m acc =
    match m with
    | [] -> acc
    | p :: m' -> let (k, e) = p in fold f m' (f k e acc)

  (** val equal : ('a1 -> 'a1 -> bool) -> 'a1 t -> 'a1 t -> bool **)

  let rec equal cmp m m' =
    match m with
    | [] -> (match m' with
             | [] -> true
             | _ :: _ -> false)
    | p :: l ->
      let (x, e) = p in
      (match m' with
       | [] -> false
       | p0 :: l' ->
         let (x', e') = p0 in
         (match X.compare x x' with
          | EQ -> (&&) (cmp e e') (equal cmp l l')
          | _ -> false))

  (** val map : ('a1 -> 'a2) -> 'a1 t -> 'a2 t **)

  let rec map f = function
  | [] -> []
  | p :: m' -> let (k, e) = p in (k, (f e)) :: (map f m')

  (** val mapi : (key -> 'a1 -> 'a2) -> 'a1 t -> 'a2 t **)

  let rec mapi f = function
  | [] -> []
  | p :: m' -> let (k, e) = p in (k, (f k e)) :: (mapi f m')

  (** val option_cons :
      key -> 'a1 option -> (key * 'a1) list -> (key * 'a1) list **)

  let option_cons k o l =
    match o with
    | Some e -> (k, e) :: l
    | None -> l

  (** val map2_l :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a1 t -> 'a3 t **)

  let rec map2_l f = function
  | [] -> []
  | p :: l -> let (k, e) = p in option_cons k (f (Some e) None) (map2_l f l)

  (** val map2_r :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a2 t -> 'a3 t **)

  let rec map2_r f = function
  | [] -> []
  | p :: l' ->
    let (k, e') = p in option_cons k (f None (Some e')) (map2_r f l')

  (** val map2 :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a1 t -> 'a2 t -> 'a3 t **)

  let rec map2 f m = match m with
  | [] -> map2_r f
  | p :: l ->
    let (k, e) = p in
    let rec map2_aux m' = match m' with
    | [] -> map2_l f m
    | p0 :: l' ->
      let (k', e') = p0 in
      (match X.compare k k' with
       | LT -> option_cons k (f (Some e) None) (map2 f l m')
       | EQ -> option_cons k (f (Some e) (Some e')) (map2 f l l')
       | GT -> option_cons k' (f None (Some e')) (map2_aux l'))
    in map2_aux

  (** val combine : 'a1 t -> 'a2 t -> ('a1 option * 'a2 option) t **)

  let rec combine m = match m with
  | [] -> map (fun e' -> (None, (Some e')))
  | p :: l ->
    let (k, e) = p in
    let rec combine_aux m' = match m' with
    | [] -> map (fun e0 -> ((Some e0), None)) m
    | p0 :: l' ->
      let (k', e') = p0 in
      (match X.compare k k' with
       | LT -> (k, ((Some e), None)) :: (combine l m')
       | EQ -> (k, ((Some e), (Some e'))) :: (combine l l')
       | GT -> (k', (None, (Some e'))) :: (combine_aux l'))
    in combine_aux

  (** val fold_right_pair :
      ('a1 -> 'a2 -> 'a3 -> 'a3) -> ('a1 * 'a2) list -> 'a3 -> 'a3 **)

  let fold_right_pair f l i =
    fold_right (fun p -> f (fst p) (snd p)) i l

  (** val map2_alt :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a1 t -> 'a2 t ->
      (key * 'a3) list **)

  let map2_alt f m m' =
    let m0 = combine m m' in
    let m1 = map (fun p -> f (fst p) (snd p)) m0 in
    fold_right_pair option_cons m1 []

  (** val at_least_one :
      'a1 option -> 'a2 option -> ('a1 option * 'a2 option) option **)

  let at_least_one o o' =
    match o with
    | Some _ -> Some (o, o')
    | None -> (match o' with
               | Some _ -> Some (o, o')
               | None -> None)

  (** val at_least_one_then_f :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a1 option -> 'a2 option ->
      'a3 option **)

  let at_least_one_then_f f o o' =
    match o with
    | Some _ -> f o o'
    | None -> (match o' with
               | Some _ -> f o o'
               | None -> None)
 end

module Make =
 functor (X:OrderedType) ->
 struct
  module Raw = Raw(X)

  module E = X

  type key = E.t

  type 'elt slist =
    'elt Raw.t
    (* singleton inductive, whose constructor was Build_slist *)

  (** val this : 'a1 slist -> 'a1 Raw.t **)

  let this s =
    s

  type 'elt t = 'elt slist

  (** val empty : 'a1 t **)

  let empty =
    Raw.empty

  (** val is_empty : 'a1 t -> bool **)

  let is_empty =
    Raw.is_empty

  (** val add : key -> 'a1 -> 'a1 t -> 'a1 t **)

  let add =
    Raw.add

  (** val find : key -> 'a1 t -> 'a1 option **)

  let find =
    Raw.find

  (** val remove : key -> 'a1 t -> 'a1 t **)

  let remove =
    Raw.remove

  (** val mem : key -> 'a1 t -> bool **)

  let mem =
    Raw.mem

  (** val map : ('a1 -> 'a2) -> 'a1 t -> 'a2 t **)

  let map =
    Raw.map

  (** val mapi : (key -> 'a1 -> 'a2) -> 'a1 t -> 'a2 t **)

  let mapi =
    Raw.mapi

  (** val map2 :
      ('a1 option -> 'a2 option -> 'a3 option) -> 'a1 t -> 'a2 t -> 'a3 t **)

  let map2 =
    Raw.map2

  (** val elements : 'a1 t -> (key * 'a1) list **)

  let elements =
    Raw.elements

  (** val cardinal : 'a1 t -> int **)

  let cardinal =
    length

  (** val fold : (key -> 'a1 -> 'a2 -> 'a2) -> 'a1 t -> 'a2 -> 'a2 **)

  let fold =
    Raw.fold

  (** val equal : ('a1 -> 'a1 -> bool) -> 'a1 t -> 'a1 t -> bool **)

  let equal =
    Raw.equal
 end

module Nat_as_OT =
 struct
  type t = int

  (** val compare : int -> int -> int compare0 **)

  let compare x y =
    match Nat.compare x y with
    | Eq -> EQ
    | Lt -> LT
    | Gt -> GT

  (** val eq_dec : int -> int -> bool **)

  let eq_dec =
    Nat.eq_dec
 end

type address = int

type amount = int64

(** val clst_token_id : int **)

let clst_token_id =
  0

module AddrMap = Make(Nat_as_OT)

type ledger = amount AddrMap.t

type tx_dest = { txd_to : address; txd_token_id : int; txd_amount : amount }

type tx_item = { txi_from : address; txi_txs : tx_dest list }

type clst_error =
| ErrEmptyTransfer
| ErrNonEmptyTransfer
| ErrNonImplicitContract
| ErrBalanceTooLow
| ErrAmountTooLarge
| ErrFA2TokenUndefined
| ErrFA2NotOperator
| ErrFA2InsufficientBalance
| ErrFA2InsufficientAllowance
| ErrTotalSupplyUnderflow

type 'a result = ('a, clst_error) sum

(** val ok : 'a1 -> 'a1 result **)

let ok a =
  Inl a

(** val err : clst_error -> 'a1 result **)

let err e =
  Inr e

(** val bind : 'a1 result -> ('a1 -> 'a2 result) -> 'a2 result **)

let bind r f =
  match r with
  | Inl a -> f a
  | Inr e -> Inr e

(** val get_balance : address -> ledger -> amount **)

let get_balance addr l =
  match AddrMap.find addr l with
  | Some bal -> bal
  | None -> 0L

(** val int64_max : int64 **)

let int64_max =
  (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    (Clst_model_shims.pos_succ_double (Clst_model_shims.pos_succ_double
    1L))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))

type cycle = int

type allowance_value = amount option

type operators_table = allowance_value AddrMap.t AddrMap.t

type full_storage = { fst_ledger : ledger; fst_total_supply : amount;
                      fst_pool_tez : amount; fst_frozen : amount AddrMap.t;
                      fst_finalizable : amount;
                      fst_allowances : operators_table; fst_tickets : 
                      amount }

(** val get_allowance :
    address -> address -> operators_table -> allowance_value option **)

let get_allowance owner spender ops =
  match AddrMap.find owner ops with
  | Some spender_map -> AddrMap.find spender spender_map
  | None -> None

(** val set_allowance :
    address -> address -> allowance_value option -> operators_table ->
    operators_table **)

let set_allowance owner spender av ops =
  let spender_map =
    match AddrMap.find owner ops with
    | Some m -> m
    | None -> AddrMap.empty
  in
  let new_spender_map =
    match av with
    | Some v -> AddrMap.add spender v spender_map
    | None -> AddrMap.remove spender spender_map
  in
  AddrMap.add owner new_spender_map ops

(** val get_frozen : cycle -> amount AddrMap.t -> amount **)

let get_frozen c f =
  match AddrMap.find c f with
  | Some v -> v
  | None -> 0L

(** val full_deposit : address -> amount -> full_storage -> full_storage **)

let full_deposit sender _UU0394_ st =
  let l = st.fst_pool_tez in
  let s = st.fst_total_supply in
  let tokens_minted =
    if (||) (Clst_model_shims.z_eqb l 0L) (Clst_model_shims.z_eqb s 0L)
    then _UU0394_
    else Clst_model_shims.z_div (Clst_model_shims.z_mul _UU0394_ s) l
  in
  let cur_bal = get_balance sender st.fst_ledger in
  { fst_ledger =
  (AddrMap.add sender (Clst_model_shims.z_add cur_bal tokens_minted)
    st.fst_ledger);
  fst_total_supply = (Clst_model_shims.z_add s tokens_minted); fst_pool_tez =
  (Clst_model_shims.z_add l _UU0394_); fst_frozen = st.fst_frozen;
  fst_finalizable = st.fst_finalizable; fst_allowances = st.fst_allowances;
  fst_tickets = st.fst_tickets }

(** val full_redeem :
    address -> amount -> cycle -> full_storage -> full_storage **)

let full_redeem sender u c st =
  let l = st.fst_pool_tez in
  let s = st.fst_total_supply in
  let bal = get_balance sender st.fst_ledger in
  let tez_value = Clst_model_shims.z_div (Clst_model_shims.z_mul u l) s in
  { fst_ledger =
  (AddrMap.add sender (Clst_model_shims.z_sub bal u) st.fst_ledger);
  fst_total_supply = (Clst_model_shims.z_sub s u); fst_pool_tez =
  (Clst_model_shims.z_sub l tez_value); fst_frozen =
  (AddrMap.add c
    (Clst_model_shims.z_add (get_frozen c st.fst_frozen) tez_value)
    st.fst_frozen);
  fst_finalizable = st.fst_finalizable; fst_allowances = st.fst_allowances;
  fst_tickets = st.fst_tickets }

(** val full_finalize : cycle -> full_storage -> full_storage **)

let full_finalize k st =
  let bucket = get_frozen k st.fst_frozen in
  { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
  fst_pool_tez = st.fst_pool_tez; fst_frozen =
  (AddrMap.add k 0L st.fst_frozen); fst_finalizable =
  (Clst_model_shims.z_add st.fst_finalizable bucket); fst_allowances =
  st.fst_allowances; fst_tickets = st.fst_tickets }

(** val full_release : amount -> full_storage -> full_storage **)

let full_release a st =
  { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
    fst_pool_tez = st.fst_pool_tez; fst_frozen = st.fst_frozen;
    fst_finalizable = (Clst_model_shims.z_sub st.fst_finalizable a);
    fst_allowances = st.fst_allowances; fst_tickets = st.fst_tickets }

(** val full_reward : amount -> full_storage -> full_storage **)

let full_reward _UU0394_ st =
  { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
    fst_pool_tez = (Clst_model_shims.z_add st.fst_pool_tez _UU0394_);
    fst_frozen = st.fst_frozen; fst_finalizable = st.fst_finalizable;
    fst_allowances = st.fst_allowances; fst_tickets = st.fst_tickets }

(** val full_slash : amount -> amount -> full_storage -> full_storage **)

let full_slash p_num p_den st =
  let penalty_L =
    Clst_model_shims.z_div (Clst_model_shims.z_mul st.fst_pool_tez p_num)
      p_den
  in
  { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
  fst_pool_tez = (Clst_model_shims.z_sub st.fst_pool_tez penalty_L);
  fst_frozen =
  (AddrMap.map (fun v ->
    Clst_model_shims.z_sub v
      (Clst_model_shims.z_div (Clst_model_shims.z_mul v p_num) p_den))
    st.fst_frozen);
  fst_finalizable = st.fst_finalizable; fst_allowances = st.fst_allowances;
  fst_tickets = st.fst_tickets }

(** val check_and_consume_allowance :
    address -> address -> amount -> full_storage -> full_storage result **)

let check_and_consume_allowance sender from_ amount0 st =
  if (=) sender from_
  then ok st
  else (match get_allowance from_ sender st.fst_allowances with
        | Some a ->
          (match a with
           | Some allowance ->
             if Clst_model_shims.z_ltb allowance amount0
             then err ErrFA2InsufficientAllowance
             else ok { fst_ledger = st.fst_ledger; fst_total_supply =
                    st.fst_total_supply; fst_pool_tez = st.fst_pool_tez;
                    fst_frozen = st.fst_frozen; fst_finalizable =
                    st.fst_finalizable; fst_allowances =
                    (set_allowance from_ sender (Some (Some
                      (Clst_model_shims.z_sub allowance amount0)))
                      st.fst_allowances);
                    fst_tickets = st.fst_tickets }
           | None -> ok st)
        | None -> err ErrFA2NotOperator)

(** val execute_one_full_transfer :
    address -> address -> tx_dest -> full_storage -> full_storage result **)

let execute_one_full_transfer sender from_ dest st =
  if negb ((=) dest.txd_token_id clst_token_id)
  then err ErrFA2TokenUndefined
  else let amount0 = dest.txd_amount in
       let to_ = dest.txd_to in
       bind (check_and_consume_allowance sender from_ amount0 st) (fun st' ->
         let bal_from = get_balance from_ st'.fst_ledger in
         if Clst_model_shims.z_ltb bal_from amount0
         then err ErrFA2InsufficientBalance
         else let new_bal_from = Clst_model_shims.z_sub bal_from amount0 in
              let ledger1 = AddrMap.add from_ new_bal_from st'.fst_ledger in
              let bal_to = get_balance to_ ledger1 in
              let new_bal_to = Clst_model_shims.z_add bal_to amount0 in
              let ledger2 = AddrMap.add to_ new_bal_to ledger1 in
              ok { fst_ledger = ledger2; fst_total_supply =
                st'.fst_total_supply; fst_pool_tez = st'.fst_pool_tez;
                fst_frozen = st'.fst_frozen; fst_finalizable =
                st'.fst_finalizable; fst_allowances = st'.fst_allowances;
                fst_tickets = st'.fst_tickets })

(** val execute_full_txs :
    address -> address -> tx_dest list -> full_storage -> full_storage result **)

let rec execute_full_txs sender from_ dests st =
  match dests with
  | [] -> ok st
  | d :: rest ->
    bind (execute_one_full_transfer sender from_ d st) (fun st' ->
      execute_full_txs sender from_ rest st')

(** val execute_full_items :
    address -> tx_item list -> full_storage -> full_storage result **)

let rec execute_full_items sender items st =
  match items with
  | [] -> ok st
  | it :: rest ->
    bind (execute_full_txs sender it.txi_from it.txi_txs st) (fun st' ->
      execute_full_items sender rest st')

(** val full_transfer_batch :
    address -> tx_item list -> amount -> full_storage -> full_storage result **)

let full_transfer_batch sender batch attached_tez st =
  if negb (Clst_model_shims.z_eqb attached_tez 0L)
  then err ErrNonEmptyTransfer
  else execute_full_items sender batch st

(** val approve_delta : type for approve operation direction **)

type approve_delta =
| Increase of amount
| Decrease of amount

(** val full_approve :
    address -> address -> approve_delta -> full_storage -> full_storage result **)

let full_approve owner spender d st =
  let cur = get_allowance owner spender st.fst_allowances in
  let new_av =
    match (cur, d) with
    | (Some None, _) -> None
    | (Some (Some a), Increase n) -> Some (Some (Clst_model_shims.z_add a n))
    | (Some (Some a), Decrease n) ->
      Some (Some (if Clst_model_shims.z_ltb a n then 0L
                  else Clst_model_shims.z_sub a n))
    | (None, Increase n) -> Some (Some n)
    | (None, Decrease _) -> Some (Some 0L)
  in
  ok { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
       fst_pool_tez = st.fst_pool_tez; fst_frozen = st.fst_frozen;
       fst_finalizable = st.fst_finalizable;
       fst_allowances = (set_allowance owner spender new_av st.fst_allowances);
       fst_tickets = st.fst_tickets }

(** val full_update_operator :
    address -> address -> bool -> full_storage -> full_storage **)

let full_update_operator owner spender add st =
  let new_allowances =
    if add
    then set_allowance owner spender (Some None) st.fst_allowances
    else set_allowance owner spender None st.fst_allowances
  in
  { fst_ledger = st.fst_ledger; fst_total_supply = st.fst_total_supply;
    fst_pool_tez = st.fst_pool_tez; fst_frozen = st.fst_frozen;
    fst_finalizable = st.fst_finalizable; fst_allowances = new_allowances;
    fst_tickets = st.fst_tickets }

(** val full_export_ticket :
    address -> address -> amount -> full_storage -> full_storage result **)

let full_export_ticket sender from_ amount0 st =
  bind (check_and_consume_allowance sender from_ amount0 st) (fun st' ->
    let bal_from = get_balance from_ st'.fst_ledger in
    if Clst_model_shims.z_ltb bal_from amount0
    then err ErrFA2InsufficientBalance
    else
      let new_bal = Clst_model_shims.z_sub bal_from amount0 in
      let new_ledger = AddrMap.add from_ new_bal st'.fst_ledger in
      ok { fst_ledger = new_ledger; fst_total_supply = st'.fst_total_supply;
           fst_pool_tez = st'.fst_pool_tez; fst_frozen = st'.fst_frozen;
           fst_finalizable = st'.fst_finalizable;
           fst_allowances = st'.fst_allowances;
           fst_tickets = (Clst_model_shims.z_add st'.fst_tickets amount0) })

(** val full_import_ticket :
    address -> amount -> full_storage -> full_storage result **)

let full_import_ticket to_ amount0 st =
  if Clst_model_shims.z_ltb st.fst_tickets amount0
  then err ErrFA2InsufficientBalance
  else
    let bal_to = get_balance to_ st.fst_ledger in
    let new_ledger =
      AddrMap.add to_ (Clst_model_shims.z_add bal_to amount0) st.fst_ledger
    in
    ok { fst_ledger = new_ledger; fst_total_supply = st.fst_total_supply;
         fst_pool_tez = st.fst_pool_tez; fst_frozen = st.fst_frozen;
         fst_finalizable = st.fst_finalizable; fst_allowances = st.fst_allowances;
         fst_tickets = (Clst_model_shims.z_sub st.fst_tickets amount0) }

(** Delegate operations: no-ops on full_storage (parameters live in ctxt). **)

let full_register_delegate st = st

let full_update_delegate_parameters st = st

let full_unregister_delegate st = st

(** ImportTicketFromImplicit: same state transition as ImportTicket. **)

let full_import_ticket_from_implicit = full_import_ticket
