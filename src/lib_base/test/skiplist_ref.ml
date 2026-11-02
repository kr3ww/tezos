(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* GENERATED FILE -- do not edit.

   OCaml extracted from the Rocq model of [Skip_list] at
   https://github.com/trilitech/skiplist-rocq, by [extraction/Extract.v].
   Refresh it with [make difftest] there; see test_skip_list_diff.ml. *)

(* Rocq's extraction emits [let rec] on non-recursive definitions. *)
[@@@warning "-39"]

(** val option_map : ('a1 -> 'a2) -> 'a1 option -> 'a2 option **)

let option_map f = function Some a -> Some (f a) | None -> None

(** val fst : ('a1 * 'a2) -> 'a1 **)

let fst = function x, _ -> x

(** val snd : ('a1 * 'a2) -> 'a2 **)

let snd = function _, y -> y

(** val length : 'a1 list -> int **)

let rec length = function [] -> 0 | _ :: l' -> Stdlib.Int.succ (length l')

type comparison = Eq | Lt | Gt

(** val add : int -> int -> int **)

let rec add = ( + )

(** val mul : int -> int -> int **)

let rec mul = ( * )

(** val sub : int -> int -> int **)

let rec sub = fun n m -> Stdlib.max 0 (n - m)

module Nat = struct
  (** val add : int -> int -> int **)

  let rec add n m =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> m)
      (fun p -> Stdlib.Int.succ (add p m))
      n

  (** val mul : int -> int -> int **)

  let rec mul n m =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> 0)
      (fun p -> add m (mul p m))
      n

  (** val sub : int -> int -> int **)

  let rec sub n m =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> n)
      (fun k ->
        (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
          (fun _ -> n)
          (fun l -> sub k l)
          m)
      n

  (** val ltb : int -> int -> bool **)

  let ltb n m = Stdlib.Int.succ n <= m

  (** val pow : int -> int -> int **)

  let rec pow n m =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> Stdlib.Int.succ 0)
      (fun m0 -> mul n (pow n m0))
      m

  (** val divmod : int -> int -> int -> int -> int * int **)

  let rec divmod x y q u =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> (q, u))
      (fun x' ->
        (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
          (fun _ -> divmod x' y (Stdlib.Int.succ q) y)
          (fun u' -> divmod x' y q u')
          u)
      x

  (** val div : int -> int -> int **)

  let div x y =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> y)
      (fun y' -> fst (divmod x y' 0 y'))
      y

  (** val modulo : int -> int -> int **)

  let modulo x y =
    (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
      (fun _ -> x)
      (fun y' -> sub y' (snd (divmod x y' 0 y')))
      y
end

(** val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list **)

let rec map f = function [] -> [] | a :: l0 -> f a :: map f l0

(** val seq : int -> int -> int list **)

let rec seq start len =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> [])
    (fun len0 -> start :: seq (Stdlib.Int.succ start) len0)
    len

(** val nth : int -> 'a1 list -> 'a1 -> 'a1 **)

let rec nth n l default =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> match l with [] -> default | x :: _ -> x)
    (fun m -> match l with [] -> default | _ :: l' -> nth m l' default)
    n

(** val tl : 'a1 list -> 'a1 list **)

let tl = function [] -> [] | _ :: l' -> l'

(** val nth_error : 'a1 list -> int -> 'a1 option **)

let rec nth_error l n =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> match l with [] -> None | x :: _ -> Some x)
    (fun n0 -> match l with [] -> None | _ :: l' -> nth_error l' n0)
    n

(** val last : 'a1 list -> 'a1 -> 'a1 **)

let rec last l d =
  match l with
  | [] -> d
  | a :: l' -> ( match l' with [] -> a | _ :: _ -> last l' d)

(** val existsb : ('a1 -> bool) -> 'a1 list -> bool **)

let rec existsb f = function [] -> false | a :: l0 -> f a || existsb f l0

(** val forallb : ('a1 -> bool) -> 'a1 list -> bool **)

let rec forallb f = function [] -> true | a :: l0 -> f a && forallb f l0

type ('content, 'ptr) cell = {
  cell_content : 'content;
  cell_back_pointers : 'ptr list;
  cell_index : int;
}

(** val back_pointer : ('a1, 'a2) cell -> int -> 'a2 option **)

let back_pointer c i = nth_error c.cell_back_pointers i

(** val valid_indices_aux :
    int -> ('a2 -> ('a1, 'a2) cell option) -> int -> int -> 'a2 list -> bool **)

let rec valid_indices_aux basis deref n power bps =
  if Nat.ltb n power then match bps with [] -> true | _ :: _ -> false
  else
    match bps with
    | [] -> false
    | p :: bps' -> (
        match deref p with
        | Some t ->
            add (add t.cell_index (Stdlib.Int.succ 0)) (Nat.modulo n power) = n
            && valid_indices_aux basis deref n (mul power basis) bps'
        | None -> false)

(** val valid_indices :
    int -> ('a2 -> ('a1, 'a2) cell option) -> ('a1, 'a2) cell -> bool **)

let valid_indices basis deref c =
  valid_indices_aux
    basis
    deref
    c.cell_index
    (Stdlib.Int.succ 0)
    c.cell_back_pointers

(** val valid_count_aux : int -> int -> int -> 'a1 list -> bool **)

let rec valid_count_aux basis n power bps =
  if Nat.ltb n power then match bps with [] -> true | _ :: _ -> false
  else
    match bps with
    | [] -> false
    | _ :: bps' -> valid_count_aux basis n (mul power basis) bps'

(** val valid_count : int -> ('a1, 'a2) cell -> bool **)

let valid_count basis c =
  valid_count_aux basis c.cell_index (Stdlib.Int.succ 0) c.cell_back_pointers

(** val valid_step_aux :
    int -> ('a1 -> 'a1 -> bool) -> int -> int -> 'a1 list -> 'a1 -> int ->
    bool **)

let rec valid_step_aux basis equal_ptr n power bps p nidx =
  match bps with
  | [] -> false
  | q :: bps' ->
      add (add nidx (Stdlib.Int.succ 0)) (Nat.modulo n power) = n
      && equal_ptr q p
      || valid_step_aux basis equal_ptr n (mul power basis) bps' p nidx

(** val valid_step :
    int -> ('a2 -> 'a2 -> bool) -> ('a1, 'a2) cell -> 'a2 -> ('a1, 'a2) cell
    -> bool **)

let valid_step basis equal_ptr c p nc =
  valid_step_aux
    basis
    equal_ptr
    c.cell_index
    (Stdlib.Int.succ 0)
    c.cell_back_pointers
    p
    nc.cell_index

(** val vbpi_check :
    int -> ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> ('a1,
    'a2) cell -> 'a2 list -> bool **)

let rec vbpi_check basis equal_ptr deref c = function
  | [] -> valid_count basis c
  | p :: rest -> (
      valid_count basis c
      &&
      match deref p with
      | Some nc ->
          valid_step basis equal_ptr c p nc
          && vbpi_check basis equal_ptr deref nc rest
      | None -> false)

(** val valid_back_path_indices :
    int -> ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> int ->
    'a2 list -> bool **)

let valid_back_path_indices basis equal_ptr deref start_index = function
  | [] -> false
  | p :: rest -> (
      match deref p with
      | Some c ->
          c.cell_index = start_index && vbpi_check basis equal_ptr deref c rest
      | None -> false)

(** val next_full_hop_index :
    ('a2 -> 'a2 -> bool) -> ('a1, 'a2) cell -> int -> 'a2 -> int **)

let next_full_hop_index equal_ptr c k p =
  match back_pointer c (Stdlib.Int.succ k) with
  | Some q -> if equal_ptr p q then Stdlib.Int.succ k else k
  | None -> k

(** val collect :
    ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> int -> int ->
    'a2 -> 'a2 list option **)

let rec collect equal_ptr deref fuel k p =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> None)
    (fun f ->
      match deref p with
      | Some c -> (
          match back_pointer c k with
          | Some q ->
              option_map
                (fun x -> p :: x)
                (collect
                   equal_ptr
                   deref
                   f
                   (next_full_hop_index equal_ptr c k q)
                   q)
          | None -> Some (p :: []))
      | None -> None)
    fuel

(** val produce_index_proof :
    ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> int -> 'a2 ->
    'a2 list option **)

let produce_index_proof equal_ptr deref fuel cell_ptr =
  collect equal_ptr deref fuel 0 cell_ptr

(** val derive :
    int -> ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> int ->
    int -> int -> (('a1, 'a2) cell * int) list -> 'a2 -> 'a2 list -> int
    option **)

let rec derive basis equal_ptr deref k hop distance visited p rest =
  match deref p with
  | Some c -> (
      let visited0 = (c, distance) :: visited in
      match back_pointer c k with
      | Some q -> (
          match rest with
          | [] -> None
          | next0 :: rest' ->
              if equal_ptr q next0 then
                let k' = next_full_hop_index equal_ptr c k q in
                let hop' = if k' = k then hop else mul hop basis in
                derive
                  basis
                  equal_ptr
                  deref
                  k'
                  hop'
                  (add distance hop)
                  visited0
                  next0
                  rest'
              else None)
      | None -> (
          match rest with
          | [] ->
              let head_index = add distance (sub hop (Stdlib.Int.succ 0)) in
              if
                forallb
                  (fun cd -> add (fst cd).cell_index (snd cd) = head_index)
                  visited0
              then Some head_index
              else None
          | _ :: _ -> None))
  | None -> None

(** val verify_index_proof :
    int -> ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> 'a2 ->
    'a2 list -> 'a2 list -> bool **)

let verify_index_proof basis equal_ptr deref cell_ptr inclusion_proof proof =
  match proof with
  | [] -> false
  | first :: rest ->
      if equal_ptr first cell_ptr then
        match
          derive basis equal_ptr deref 0 (Stdlib.Int.succ 0) 0 [] first rest
        with
        | Some head_index -> (
            valid_back_path_indices basis equal_ptr deref head_index proof
            &&
            match inclusion_proof with
            | [] -> false
            | first' :: _ ->
                if equal_ptr first' cell_ptr then
                  valid_back_path_indices
                    basis
                    equal_ptr
                    deref
                    head_index
                    inclusion_proof
                else false)
        | None -> false
      else false

(** val powers_of : int -> int -> int list **)

let powers_of basis len = map (fun i -> Nat.pow basis i) (seq 0 len)

(** val list_powers : int -> ('a1, 'a2) cell -> int list **)

let list_powers basis c = powers_of basis (length c.cell_back_pointers)

(** val pointed_at : int list -> int -> int -> int option **)

let pointed_at powers n i =
  let p = nth i powers 0 in
  if p <= n then Some (sub (sub n (Nat.modulo n p)) (Stdlib.Int.succ 0))
  else None

(** val pt_eqb : int option -> int -> bool **)

let pt_eqb o t = match o with Some v -> v = t | None -> false

(** val pt_ltb : int option -> int -> bool **)

let pt_ltb o t = match o with Some v -> Nat.ltb v t | None -> true

(** val binary_search :
    int -> (int -> int option) -> int -> int -> int -> int option **)

let rec binary_search fuel pointed target_index start_idx end_idx =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> None)
    (fun f ->
      if end_idx <= start_idx then Some start_idx
      else
        let mid =
          add
            start_idx
            (Nat.div
               (sub end_idx start_idx)
               (Stdlib.Int.succ (Stdlib.Int.succ 0)))
        in
        if pt_eqb (pointed mid) target_index then Some mid
        else if pt_ltb (pointed mid) target_index then
          binary_search
            f
            pointed
            target_index
            start_idx
            (sub mid (Stdlib.Int.succ 0))
        else if pt_eqb (pointed (add mid (Stdlib.Int.succ 0))) target_index then
          Some (add mid (Stdlib.Int.succ 0))
        else if pt_ltb (pointed (add mid (Stdlib.Int.succ 0))) target_index then
          Some mid
        else
          binary_search
            f
            pointed
            target_index
            (add mid (Stdlib.Int.succ 0))
            end_idx)
    fuel

(** val best_skip : int list -> ('a1, 'a2) cell -> int -> int option **)

let best_skip powers c target_index =
  let len = length c.cell_back_pointers in
  binary_search
    (Stdlib.Int.succ len)
    (pointed_at powers c.cell_index)
    target_index
    0
    (sub len (Stdlib.Int.succ 0))

(** val mem_ptr : ('a1 -> 'a1 -> bool) -> 'a1 -> 'a1 list -> bool **)

let mem_ptr equal_ptr p l = existsb (fun q -> equal_ptr p q) l

(** val valid_path :
    ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> int list ->
    'a2 -> int -> int -> 'a2 -> 'a2 list -> bool **)

let rec valid_path equal_ptr deref powers target_ptr target_index idx cell_ptr =
  function
  | [] -> equal_ptr target_ptr cell_ptr && idx = target_index
  | p' :: path' -> (
      match deref cell_ptr with
      | Some c -> (
          match deref p' with
          | Some c' ->
              if mem_ptr equal_ptr p' c.cell_back_pointers then
                match best_skip powers c target_index with
                | Some bi -> (
                    match back_pointer c bi with
                    | Some bptr ->
                        if equal_ptr bptr p' then
                          valid_path
                            equal_ptr
                            deref
                            powers
                            target_ptr
                            target_index
                            c'.cell_index
                            p'
                            path'
                        else false
                    | None -> false)
                | None -> false
              else false
          | None -> false)
      | None -> false)

(** val valid_back_path :
    int -> ('a2 -> 'a2 -> bool) -> ('a2 -> ('a1, 'a2) cell option) -> 'a2 ->
    'a2 -> 'a2 list -> bool **)

let valid_back_path basis equal_ptr deref cell_ptr target_ptr path =
  match deref target_ptr with
  | Some target -> (
      match deref cell_ptr with
      | Some c -> (
          match path with
          | [] -> false
          | first :: rest ->
              if equal_ptr first cell_ptr then
                valid_path
                  equal_ptr
                  deref
                  (list_powers basis c)
                  target_ptr
                  target.cell_index
                  c.cell_index
                  cell_ptr
                  rest
              else false)
      | None -> false)
  | None -> false

(** val back_path_bs_from :
    ('a2 -> ('a1, 'a2) cell option) -> int -> int list -> int -> 'a2 -> 'a2
    list option **)

let rec back_path_bs_from deref fuel powers target_index p =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> None)
    (fun f ->
      match deref p with
      | Some c -> (
          if target_index = c.cell_index then Some (p :: [])
          else if Nat.ltb c.cell_index target_index then None
          else
            match best_skip powers c target_index with
            | Some bi -> (
                match back_pointer c bi with
                | Some q ->
                    option_map
                      (fun x -> p :: x)
                      (back_path_bs_from deref f powers target_index q)
                | None -> None)
            | None -> None)
      | None -> None)
    fuel

(** val back_path_bs :
    int -> ('a2 -> ('a1, 'a2) cell option) -> int -> int -> 'a2 -> 'a2 list
    option **)

let back_path_bs basis deref fuel target_index cell_ptr =
  match deref cell_ptr with
  | Some c ->
      back_path_bs_from deref fuel (list_powers basis c) target_index cell_ptr
  | None -> None

(** val find :
    int -> ('a2 -> ('a1, 'a2) cell option) -> int -> int -> 'a2 -> ('a1, 'a2)
    cell option **)

let find basis deref fuel target_index cell_ptr =
  match back_path_bs basis deref fuel target_index cell_ptr with
  | Some l -> ( match l with [] -> None | p :: rest -> deref (last rest p))
  | None -> None

(** val genesis : 'a1 -> ('a1, 'a2) cell **)

let genesis c = {cell_content = c; cell_back_pointers = []; cell_index = 0}

(** val next_bp : int -> int -> int -> int -> 'a1 -> 'a1 list -> 'a1 list **)

let rec next_bp basis fuel index power prev_ptr prev_bps =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> [])
    (fun f ->
      if Nat.ltb index power then []
      else
        (match prev_bps with
        | [] -> prev_ptr
        | q :: _ -> if Nat.modulo index power = 0 then prev_ptr else q)
        :: next_bp basis f index (mul power basis) prev_ptr (tl prev_bps))
    fuel

(** val next : int -> ('a1, 'a2) cell -> 'a2 -> 'a1 -> ('a1, 'a2) cell **)

let next basis prev_cell prev_cell_ptr c =
  let index = Stdlib.Int.succ prev_cell.cell_index in
  {
    cell_content = c;
    cell_back_pointers =
      next_bp
        basis
        (Stdlib.Int.succ index)
        index
        (Stdlib.Int.succ 0)
        prev_cell_ptr
        prev_cell.cell_back_pointers;
    cell_index = index;
  }

type ('content, 'ptr) search_cell_result =
  | Found of ('content, 'ptr) cell
  | Nearest of ('content, 'ptr) cell * ('content, 'ptr) cell option
  | No_exact_or_lower_ptr
  | Deref_returned_none

type ('content, 'ptr) search_result = {
  rev_path : ('content, 'ptr) cell list;
  last_cell : ('content, 'ptr) search_cell_result;
}

(** val search_aux :
    ('a2 -> ('a1, 'a2) cell option) -> ('a1 -> comparison) -> int -> ('a1,
    'a2) cell list -> ('a1, 'a2) cell -> ('a1, 'a2) cell option -> int ->
    ('a1, 'a2) search_result option **)

let rec search_aux deref compare fuel rp c last_candidate ix =
  (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
    (fun _ -> None)
    (fun f ->
      (fun fO fS n -> if n = 0 then fO () else fS (n - 1))
        (fun _ -> Some {rev_path = rp; last_cell = No_exact_or_lower_ptr})
        (fun len_pred ->
          match back_pointer c ix with
          | Some candidate_ptr -> (
              match deref candidate_ptr with
              | Some next_cell -> (
                  match compare next_cell.cell_content with
                  | Eq ->
                      Some
                        {
                          rev_path = next_cell :: rp;
                          last_cell = Found next_cell;
                        }
                  | Lt -> (
                      if ix = 0 then
                        Some
                          {
                            rev_path = next_cell :: rp;
                            last_cell = Nearest (next_cell, Some c);
                          }
                      else
                        match back_pointer c (sub ix (Stdlib.Int.succ 0)) with
                        | Some good_ptr -> (
                            match deref good_ptr with
                            | Some good_cell ->
                                search_aux
                                  deref
                                  compare
                                  f
                                  (good_cell :: rp)
                                  good_cell
                                  None
                                  0
                            | None -> None)
                        | None -> None)
                  | Gt ->
                      if Nat.ltb ix len_pred then
                        search_aux
                          deref
                          compare
                          f
                          rp
                          c
                          (Some next_cell)
                          (Stdlib.Int.succ ix)
                      else
                        search_aux
                          deref
                          compare
                          f
                          (next_cell :: rp)
                          next_cell
                          None
                          0)
              | None -> (
                  match last_candidate with
                  | Some next_cell ->
                      search_aux
                        deref
                        compare
                        f
                        (next_cell :: rp)
                        next_cell
                        None
                        0
                  | None ->
                      Some {rev_path = rp; last_cell = Deref_returned_none}))
          | None -> None)
        (length c.cell_back_pointers))
    fuel

(** val search :
    ('a2 -> ('a1, 'a2) cell option) -> ('a1 -> comparison) -> int -> ('a1,
    'a2) cell -> ('a1, 'a2) search_result option **)

let search deref compare fuel c =
  match compare c.cell_content with
  | Eq -> Some {rev_path = c :: []; last_cell = Found c}
  | Lt -> Some {rev_path = c :: []; last_cell = Nearest (c, None)}
  | Gt -> search_aux deref compare fuel (c :: []) c None 0
