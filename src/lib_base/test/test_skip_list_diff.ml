(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:  Base
    Invocation: dune exec src/lib_base/test/main.exe \
                  -- --file test_skip_list_diff.ml
    Subject:    Differential test between [Skip_list] and a Rocq model of it
*)

(* [Skiplist_ref] is OCaml extracted from a Rocq model of [skip_list.ml]; see
   skiplist_ref.ml for where that model lives and how the extraction is
   refreshed. The model is where [Skip_list]'s guarantees are proved: that an
   accepted index proof pins the true index, that an accepted back path is not
   merely genuine but shortest, that an honest player can always produce a
   proof the verifier accepts. Those proofs say something about [Skip_list]
   only insofar as the two implementations agree, and that is what this file
   checks: both are run on identical inputs -- the same lists, the same
   relabellings of them, the same proofs -- and any disagreement, in either
   direction, fails the test.

   Pointers are cell indices, so a store is an array of cells and [deref] is an
   array read; a case is then linear rather than quadratic in the length of the
   list.

   The sizes below are set so that the file runs in a second or two. Each is
   overridable from the environment -- SKIPLIST_DIFF_COUNT,
   SKIPLIST_SWEEP_HEAD, SKIPLIST_COMPACT_UPTO -- which is how the model's
   repository runs this same file as a long soak. *)

module R = Skiplist_ref

let fail fmt = QCheck2.Test.fail_reportf fmt

let show_list l = String.concat ";" (List.map string_of_int l)

let show_opt_list = function
  | None -> "None"
  | Some l -> "Some [" ^ show_list l ^ "]"

let env_int name default =
  match Sys.getenv_opt name with
  | None -> default
  | Some s -> (
      match int_of_string_opt s with
      | Some n when n > 0 -> n
      | _ -> failwith (Printf.sprintf "%s: expected a positive integer" name))

module Make (P : sig
  val basis : int
end) =
struct
  include Tezos_base.Skip_list.Make (P)

  type store = (int, int) cell array

  let cell_encoding = encoding Data_encoding.int31 Data_encoding.int31

  let raw_encoding =
    Data_encoding.(
      obj3
        (req "index" n)
        (req "content" int31)
        (req "back_pointers" (list int31)))

  let make_cell index content pointers =
    Data_encoding.Json.destruct
      cell_encoding
      (Data_encoding.Json.construct raw_encoding (index, content, pointers))

  (* The same cell, with the same content and back pointers, claiming to sit at
     [new_index]. This is exactly the relabelling the hashing scheme fails to
     rule out. *)
  let relabel cell new_index =
    make_cell new_index (content cell) (back_pointers cell)

  (* [content_of i] is even, so that odd targets are guaranteed absent from the
     list and exercise the [Nearest] branch of [search]. *)
  let content_of i = 2 * i

  let history head : store =
    let cells = Array.make (head + 1) (genesis (content_of 0)) in
    for i = 1 to head do
      cells.(i) <-
        next ~prev_cell:cells.(i - 1) ~prev_cell_ptr:(i - 1) (content_of i)
    done ;
    cells

  (* [deref ~lowest store] fails below [lowest], which is how the partiality
     the [search] docstring discusses is exercised. *)
  let deref ?(lowest = 0) (store : store) p =
    if p < lowest || p < 0 || p >= Array.length store then None
    else Some store.(p)

  let index_int c = Z.to_int (index c)

  let show_cell c =
    Printf.sprintf
      "{index=%d; content=%d; bp=[%s]}"
      (index_int c)
      (content c)
      (show_list (back_pointers c))
end

let equal_ptr = Int.equal

(* Relabellings: each pair is (pointer, new index). Content and back pointers
   are left untouched, which is exactly what the hashing scheme authenticates. *)
type mutation = (int * int) list

let show_mutation = function
  | [] -> "honest"
  | l ->
      String.concat
        ", "
        (List.map (fun (p, i) -> Printf.sprintf "%d declared %d" p i) l)

(* Compare the real implementation and the extracted reference on one case. *)
let compare_case ~basis ~head ~target ~(mutation : mutation) =
  let module M = Make (struct
    let basis = basis
  end) in
  let where fmt =
    Format.kasprintf
      (fun s ->
        fail
          "basis=%d head=%d target=%d [%s]: %s"
          basis
          head
          target
          (show_mutation mutation)
          s)
      fmt
  in
  let honest_store = M.history head in
  let store = Array.copy honest_store in
  List.iter
    (fun (p, new_index) ->
      if p >= 0 && p <= head then
        store.(p) <- M.relabel store.(p) (Z.of_int new_index))
    mutation ;
  let to_ref c : (int, int) R.cell =
    {
      R.cell_content = M.content c;
      R.cell_back_pointers = M.back_pointers c;
      R.cell_index = M.index_int c;
    }
  in
  let ref_store = Array.map to_ref store in
  let ref_honest_store = Array.map to_ref honest_store in
  let deref p = M.deref store p in
  let honest_deref p = M.deref honest_store p in
  let ref_deref p =
    if p < 0 || p >= Array.length ref_store then None else Some ref_store.(p)
  in
  let ref_honest_deref p =
    if p < 0 || p >= Array.length ref_honest_store then None
    else Some ref_honest_store.(p)
  in
  (* [genesis] and [next] agree, cell by cell. *)
  let prev = ref None in
  Array.iteri
    (fun i c ->
      let rc =
        match !prev with
        | None -> R.genesis (M.content_of 0)
        | Some p -> R.next basis p (i - 1) (M.content_of i)
      in
      prev := Some rc ;
      if to_ref c <> rc then
        where "extracted [next] disagrees with the real one at cell %d" i)
    honest_store ;
  (* --- the basis probe (BasisProbe.v): the cell at index [b - 1] holds one
     back pointer and the one at index [b] holds two, for exactly one [b].
     Checked here against the real [next], for every candidate [b] the list is
     long enough to reach. *)
  (let pointers_at i = List.length (M.back_pointers honest_store.(i)) in
   for b = 2 to min 16 head do
     let passes = pointers_at (b - 1) = 1 && pointers_at b = 2 in
     if passes <> Int.equal b basis then
       where
         "basis probe: candidate %d %s but the basis is %d"
         b
         (if passes then "passes" else "fails")
         basis
   done) ;
  let fuel = head + 2 in
  (* --- produce_index_proof --- *)
  let real_produce = M.produce_index_proof ~equal_ptr ~deref ~cell_ptr:head in
  let ref_produce = R.produce_index_proof equal_ptr ref_deref fuel head in
  if real_produce <> ref_produce then
    where
      "produce_index_proof: real=%s ref=%s"
      (show_opt_list real_produce)
      (show_opt_list ref_produce) ;
  (* The proofs a prover would submit are built on the honest store; the
     verifier then sees the (possibly relabelled) one. *)
  let index_proof =
    match
      M.produce_index_proof ~equal_ptr ~deref:honest_deref ~cell_ptr:head
    with
    | Some p -> p
    | None -> where "could not produce an index proof on the honest store"
  in
  let inclusion_proof =
    match
      M.back_path
        ~deref:honest_deref
        ~cell_ptr:head
        ~target_index:(Z.of_int target)
    with
    | Some p -> p
    | None -> where "could not produce an inclusion proof on the honest store"
  in
  (* --- verify_index_proof, on several proof shapes --- *)
  let drop_last l = match List.rev l with _ :: r -> List.rev r | [] -> [] in
  let swap = function a :: b :: rest -> b :: a :: rest | l -> l in
  List.iter
    (fun (name, proof, incl) ->
      let real =
        M.verify_index_proof
          ~equal_ptr
          ~deref
          ~cell_ptr:head
          ~inclusion_proof:incl
          proof
      in
      let reference =
        R.verify_index_proof basis equal_ptr ref_deref head incl proof
      in
      if real <> reference then
        where
          "verify_index_proof [%s]: real=%b ref=%b (proof=[%s] incl=[%s])"
          name
          real
          reference
          (show_list proof)
          (show_list incl))
    [
      ("honest", index_proof, inclusion_proof);
      ("truncated proof", drop_last index_proof, inclusion_proof);
      ("extended proof", index_proof @ [head], inclusion_proof);
      ("swapped proof", swap index_proof, inclusion_proof);
      ("truncated inclusion", index_proof, drop_last inclusion_proof);
      ("extended inclusion", index_proof, inclusion_proof @ [target]);
      ("swapped inclusion", index_proof, swap inclusion_proof);
      ("empty proof", [], inclusion_proof);
      ("empty inclusion", index_proof, []);
      ("inclusion as index proof", inclusion_proof, inclusion_proof);
    ] ;
  (* --- valid_back_path_indices --- *)
  List.iter
    (fun (name, start_index, path) ->
      let real =
        M.valid_back_path_indices
          ~equal_ptr
          ~deref
          ~start_index:(Z.of_int start_index)
          path
      in
      let reference =
        R.valid_back_path_indices basis equal_ptr ref_deref start_index path
      in
      if real <> reference then
        where
          "valid_back_path_indices [%s] start=%d: real=%b ref=%b (path=[%s])"
          name
          start_index
          real
          reference
          (show_list path))
    [
      ("inclusion", head, inclusion_proof);
      ("index", head, index_proof);
      ("off-by-one anchor", max 0 (head - 1), inclusion_proof);
      ("zero anchor", 0, inclusion_proof);
      ("truncated", head, drop_last inclusion_proof);
      ("extended", head, inclusion_proof @ [target]);
      ("swapped", head, swap inclusion_proof);
      ("singleton", head, [head]);
      ("empty", head, []);
    ] ;
  (* --- valid_back_path: validity *and* minimality --- *)
  let one_by_one = List.init (head - target + 1) (fun i -> head - i) in
  List.iter
    (fun (name, tgt, path) ->
      let real =
        M.valid_back_path ~equal_ptr ~deref ~cell_ptr:head ~target_ptr:tgt path
      in
      let reference =
        R.valid_back_path basis equal_ptr ref_deref head tgt path
      in
      if real <> reference then
        where
          "valid_back_path [%s] target=%d: real=%b ref=%b (path=[%s])"
          name
          tgt
          real
          reference
          (show_list path))
    [
      ("minimal", target, inclusion_proof);
      ("one cell at a time", target, one_by_one);
      ("truncated", target, drop_last inclusion_proof);
      ("extended", target, inclusion_proof @ [target]);
      ("swapped", target, swap inclusion_proof);
      ("singleton", head, [head]);
      ("empty", target, []);
      ("wrong target", max 0 (target - 1), inclusion_proof);
    ] ;
  (* --- back_path: the producer's own walk, which [Converse.v] reasons about.
     The checker is tested above; this pins the walk that feeds it, on the
     honest store and on the relabelled one, since a relabelled cell steers
     [best_skip] and so changes the path that comes out. *)
  List.iter
    (fun (name, real_deref, reference_deref, tgt) ->
      let real =
        M.back_path
          ~deref:real_deref
          ~cell_ptr:head
          ~target_index:(Z.of_int tgt)
      in
      let reference = R.back_path_bs basis reference_deref fuel tgt head in
      if real <> reference then
        where
          "back_path [%s] target=%d: real=%s ref=%s"
          name
          tgt
          (show_opt_list real)
          (show_opt_list reference))
    [
      ("honest", honest_deref, ref_honest_deref, target);
      ("honest, head", honest_deref, ref_honest_deref, head);
      ("honest, genesis", honest_deref, ref_honest_deref, 0);
      ("honest, above head", honest_deref, ref_honest_deref, head + 1);
      ("relabelled", deref, ref_deref, target);
      ("relabelled, head", deref, ref_deref, head);
      ("relabelled, genesis", deref, ref_deref, 0);
      ("relabelled, one below", deref, ref_deref, max 0 (target - 1));
      ("relabelled, above head", deref, ref_deref, head + 1);
    ] ;
  (* The comparison above would be vacuous for the [Deref_returned_none]
     branch if nothing reached it, so pin that it does. *)
  (if target < head then
     let r =
       M.search
         ~deref:(M.deref ~lowest:(target + 1) honest_store)
         ~compare:(fun c -> Stdlib.compare c (2 * target))
         ~cell:honest_store.(head)
     in
     match r.M.last_cell with
     | M.Deref_returned_none -> ()
     | _ -> where "a floor above the target did not reach Deref_returned_none") ;
  (* --- find, which is the same walk returning the cell it ends at --- *)
  List.iter
    (fun (name, real_deref, reference_deref, tgt) ->
      let real =
        M.find ~deref:real_deref ~cell_ptr:head ~target_index:(Z.of_int tgt)
      in
      let reference = R.find basis reference_deref fuel tgt head in
      let of_real c = (M.index_int c, M.content c, M.back_pointers c) in
      let of_ref (c : (int, int) R.cell) =
        (c.R.cell_index, c.R.cell_content, c.R.cell_back_pointers)
      in
      if Option.map of_real real <> Option.map of_ref reference then
        where "find [%s] target=%d: real and model disagree" name tgt)
    [
      ("honest", honest_deref, ref_honest_deref, target);
      ("honest, head", honest_deref, ref_honest_deref, head);
      ("honest, genesis", honest_deref, ref_honest_deref, 0);
      ("honest, above head", honest_deref, ref_honest_deref, head + 1);
      ("relabelled", deref, ref_deref, target);
      ("relabelled, genesis", deref, ref_deref, 0);
      ("relabelled, above head", deref, ref_deref, head + 1);
    ] ;
  (* --- the length bound proved in Length.v, in its integer form: the least
     [k] with [basis ^ k > head - target]. test_skip_list.ml computes the same
     number through floating-point [log], so this also checks the two agree. *)
  (match
     M.back_path
       ~deref:honest_deref
       ~cell_ptr:head
       ~target_index:(Z.of_int target)
   with
  | None -> where "no honest path from %d to %d" head target
  | Some path ->
      let d = head - target in
      let k = ref 0 and p = ref 1 in
      while !p <= d do
        incr k ;
        p := !p * basis
      done ;
      let bound = max 1 (!k * basis) in
      let cells = List.length path in
      if cells > bound then
        where
          "path from %d to %d holds %d cells, bound %d"
          head
          target
          cells
          bound) ;
  (* --- search, on compares in and out of spec.
     The model must track the implementation whatever [compare] does: the
     sign-monotonicity precondition is what the *theorems* assume, not what the
     code checks. Two of the compares below violate it -- they are the
     witnesses pinned in the [search] docstring. *)
  let to_cmp f c : R.comparison =
    let v = f c in
    if v = 0 then R.Eq else if v < 0 then R.Lt else R.Gt
  in
  let canon_real (r : (int, int) M.search_result) =
    let of_cell c = (M.index_int c, M.content c) in
    ( List.map of_cell r.M.rev_path,
      match r.M.last_cell with
      | M.Found c -> ("Found", [of_cell c])
      | M.Nearest {lower; upper} ->
          ( "Nearest",
            of_cell lower
            :: (match upper with None -> [] | Some u -> [of_cell u]) )
      | M.No_exact_or_lower_ptr -> ("NoExact", [])
      | M.Deref_returned_none -> ("DerefNone", []) )
  in
  let canon_ref (r : (int, int) R.search_result) =
    let of_cell (c : (int, int) R.cell) = (c.R.cell_index, c.R.cell_content) in
    ( List.map of_cell r.R.rev_path,
      match r.R.last_cell with
      | R.Found c -> ("Found", [of_cell c])
      | R.Nearest (l, u) ->
          ( "Nearest",
            of_cell l :: (match u with None -> [] | Some u -> [of_cell u]) )
      | R.No_exact_or_lower_ptr -> ("NoExact", [])
      | R.Deref_returned_none -> ("DerefNone", []) )
  in
  let search_fuel = ((head + 2) * (head + 3)) + 2 in
  List.iter
    (fun (name, real_deref, reference_deref, cmp) ->
      let real = M.search ~deref:real_deref ~compare:cmp ~cell:store.(head) in
      match
        R.search reference_deref (to_cmp cmp) search_fuel ref_store.(head)
      with
      | None -> where "search [%s]: the model ran out of fuel" name
      | Some reference ->
          if canon_real real <> canon_ref reference then
            where "search [%s]: real and model disagree" name)
    [
      (* in spec: contents are [2 * index], so comparing contents is comparing
         indices, which is the order the list is built in *)
      ("in spec", deref, ref_deref, fun c -> Stdlib.compare c (2 * target));
      ( "in spec, honest",
        honest_deref,
        ref_honest_deref,
        fun c -> Stdlib.compare c (2 * target) );
      ( "in spec, absent target",
        deref,
        ref_deref,
        fun c -> Stdlib.compare c ((2 * target) + 1) );
      ( "in spec, above head",
        deref,
        ref_deref,
        fun c -> Stdlib.compare c ((2 * head) + 2) );
      ( "in spec, below genesis",
        deref,
        ref_deref,
        fun c -> Stdlib.compare c (-1) );
      (* partial deref, which is what [Deref_returned_none] is for *)
      ( "partial deref",
        M.deref ~lowest:(max 1 (target / 2)) store,
        (fun p -> if p < max 1 (target / 2) then None else ref_deref p),
        fun c -> Stdlib.compare c (2 * target) );
      (* the store floor sits exactly at the target, so the target is known
         and everything strictly below it is not. This is the hypothesis
         Search.v's [search_found] is stated under, and the case the [search]
         docstring singles out -- and it is the one that separates the two
         implementations most sharply: a walk that gives up on the first
         unreadable pointer answers [Deref_returned_none] here, where the
         target is in fact reachable. *)
      ( "floor at target",
        M.deref ~lowest:target store,
        (fun p -> if p < target then None else ref_deref p),
        fun c -> Stdlib.compare c (2 * target) );
      (* the store floor sits above the target, so the walk must run off the
         bottom of it: this is the case Search.v's
         [search_deref_returned_none] is about *)
      ( "floor above target",
        M.deref ~lowest:(target + 1) store,
        (fun p -> if p < target + 1 then None else ref_deref p),
        fun c -> Stdlib.compare c (2 * target) );
      (* out of spec: the two witnesses from the docstring *)
      ("mod 3 vs 2", deref, ref_deref, fun c -> Stdlib.compare (c mod 3) 2);
      ("mod 8 vs 1", deref, ref_deref, fun c -> Stdlib.compare (c mod 8) 1);
      ("always above", deref, ref_deref, fun _ -> 1);
      ("always below", deref, ref_deref, fun _ -> -1);
    ] ;
  (* --- valid_indices, on every cell of the store --- *)
  Array.iteri
    (fun i c ->
      let real = M.valid_indices ~deref c in
      let reference = R.valid_indices basis ref_deref ref_store.(i) in
      if real <> reference then
        where "valid_indices at %d: real=%b ref=%b" i real reference)
    store ;
  true

(* ------------------------------------------------------------------ *)
(* Generators                                                          *)
(* ------------------------------------------------------------------ *)

let count basis n =
  let rec go k p = if p > n then k else go (k + 1) (p * basis) in
  go 0 1

(* The band [basis^(L-1) .. basis^L - 1] that [n] belongs to: every index in it
   has the same number of back pointers, so the pointer-count check cannot tell
   them apart. This is the sibling-index shape, generalised. *)
let band basis n =
  let c = count basis n in
  if c = 0 then (0, 0)
  else
    let rec pow k acc = if k = 0 then acc else pow (k - 1) (acc * basis) in
    let lo = pow (c - 1) 1 in
    (lo, (lo * basis) - 1)

let gen_size =
  QCheck2.Gen.(
    let* basis = frequency [(4, pure 4); (1, pure 2); (3, 2 -- 16)] in
    let* head = frequency [(2, 0 -- 60); (3, 0 -- 400); (2, 0 -- 2000)] in
    let* target = 0 -- head in
    return (basis, head, target))

let gen_mutation basis head =
  QCheck2.Gen.(
    let* ptr = 0 -- head in
    let* kind = 0 -- 3 in
    match kind with
    | 0 -> return []
    | 1 ->
        (* small and basis-sized shifts *)
        let* delta = oneofl [-1; 1; basis; -basis; basis * basis] in
        return (if ptr + delta < 0 then [] else [(ptr, ptr + delta)])
    | 2 ->
        (* a sibling: another index with the same back pointer count *)
        let lo, hi = band basis ptr in
        let* q = lo -- hi in
        return [(ptr, q)]
    | _ ->
        (* two cells at once *)
        let* ptr' = 0 -- head in
        let lo, hi = band basis ptr in
        let* q = lo -- hi in
        let* delta = oneofl [-1; 1; basis] in
        return
          (if ptr' + delta < 0 then [(ptr, q)]
           else [(ptr, q); (ptr', ptr' + delta)]))

let gen_case =
  QCheck2.Gen.(
    let* basis, head, target = gen_size in
    let* mutation = gen_mutation basis head in
    return (basis, head, target, mutation))

let print_case (basis, head, target, mutation) =
  Printf.sprintf
    "basis=%d head=%d target=%d mutation=[%s]"
    basis
    head
    target
    (show_mutation mutation)

let test_random =
  QCheck2.Test.make
    ~name:"skip_list diff: random lists, honest and relabelled"
    ~count:(env_int "SKIPLIST_DIFF_COUNT" 200)
    ~print:print_case
    gen_case
  @@ fun (basis, head, target, mutation) ->
  compare_case ~basis ~head ~target ~mutation

(* The sibling-index shape of [test_skip_list.ml]: cell 100 in base 4 points to
   {99, 99, 95, 63}; a path traversing slot 2 reaches 95, which has the same
   number of back pointers as 99. Only the pointer identity check rejects the
   relabelling. *)
let test_sibling =
  QCheck2.Test.make
    ~name:"skip_list diff: sibling relabelling"
    ~count:1
    QCheck2.Gen.unit
  @@ fun () ->
  compare_case ~basis:4 ~head:100 ~target:95 ~mutation:[(95, 99)]
  && compare_case ~basis:2 ~head:7 ~target:5 ~mutation:[(5, 6)]

(* Exhaustive over every (target, relabelled cell, new index in the same band)
   for a small list, plus the small deltas. *)
let test_sweep =
  QCheck2.Test.make
    ~name:"skip_list diff: exhaustive sweep"
    ~count:1
    QCheck2.Gen.unit
  @@ fun () ->
  let head = env_int "SKIPLIST_SWEEP_HEAD" 8 in
  List.for_all
    (fun basis ->
      List.for_all
        (fun target ->
          compare_case ~basis ~head ~target ~mutation:[]
          && List.for_all
               (fun ptr ->
                 let lo, hi = band basis ptr in
                 let siblings = List.init (hi - lo + 1) (fun i -> lo + i) in
                 let deltas =
                   List.filter_map
                     (fun d -> if ptr + d < 0 then None else Some (ptr + d))
                     [-1; 1; basis; -basis]
                 in
                 List.for_all
                   (fun q ->
                     compare_case ~basis ~head ~target ~mutation:[(ptr, q)])
                   (siblings @ deltas))
               (List.init (head + 1) Fun.id))
        (List.init (head + 1) Fun.id))
    [2; 3; 4; 16]

(* ------------------------------------------------------------------ *)
(* The compactness bound, measured on the real implementation          *)
(* ------------------------------------------------------------------ *)

let proof_length basis head =
  let module M = Make (struct
    let basis = basis
  end) in
  let store = M.history head in
  let deref p = M.deref store p in
  match M.produce_index_proof ~equal_ptr ~deref ~cell_ptr:head with
  | Some p -> List.length p
  | None -> fail "no index proof for basis=%d head=%d" basis head

(* The proof of cell [n] holds at most [basis * count n] cells, and *not*
   [(basis - 1) * count n + 1]: for basis 2 the first counterexample is
   n = 13, whose proof holds 6 cells. *)
let test_compactness =
  QCheck2.Test.make
    ~name:"skip_list diff: compactness bound"
    ~count:1
    QCheck2.Gen.unit
  @@ fun () ->
  let upto = env_int "SKIPLIST_COMPACT_UPTO" 300 in
  List.iter
    (fun basis ->
      for head = 1 to upto do
        let len = proof_length basis head in
        let c = count basis head in
        if len > basis * c then
          fail
            "basis=%d head=%d: proof of %d cells exceeds basis * count = %d"
            basis
            head
            len
            (basis * c)
      done)
    [2; 3; 4; 16] ;
  (* The handoff's bound, refuted. *)
  let len = proof_length 2 13 in
  let c = count 2 13 in
  if len <> 6 || c <> 4 then
    fail "expected 6 cells and count 4 for basis=2 head=13, got %d and %d" len c ;
  if len <= ((2 - 1) * c) + 1 then
    fail "basis=2 head=13 no longer refutes (basis-1)*count+1" ;
  true

(* [valid_back_path] computes the [powers] array once, from the cell the path
   starts from, and reuses it for every later cell. Reading it past its end
   yields the fallback [0], and [Z.rem _ 0] raises. A path whose second cell
   has more back pointers than the first therefore makes the *verifier* raise
   rather than return [false].

   Under content addressing this is unreachable: the cells a path traverses are
   genuine ancestors, which have no more slots. The test pins the behaviour so
   that a change on either side is noticed. *)
let test_powers_out_of_range =
  QCheck2.Test.make
    ~name:"skip_list: valid_back_path with an over-wide second cell"
    ~count:1
    QCheck2.Gen.unit
  @@ fun () ->
  let module M = Make (struct
    let basis = 4
  end) in
  let start = M.make_cell (Z.of_int 100) 0 [200] in
  let wide = M.make_cell (Z.of_int 50) 0 [300; 300; 300] in
  let target = M.make_cell Z.zero 0 [] in
  let deref = function
    | 100 -> Some start
    | 200 -> Some wide
    | 300 -> Some target
    | _ -> None
  in
  match
    M.valid_back_path
      ~equal_ptr
      ~deref
      ~cell_ptr:100
      ~target_ptr:300
      [100; 200; 300]
  with
  | (_ : bool) ->
      fail
        "valid_back_path no longer raises on an over-wide second cell; the \
         report needs updating"
  | exception Division_by_zero -> true

let () =
  List.iter
    (Qcheck_tezt.register ~__FILE__ ~tags:Tezos_test_helpers.Tag.[layer1; base])
    [
      test_random;
      test_sibling;
      test_sweep;
      test_compactness;
      test_powers_out_of_range;
    ]
