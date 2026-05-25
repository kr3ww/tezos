(** SwrrExtraction — Extract SwrrSpec to OCaml/Zarith.

    Mirrors the staking project's StakingModelExtraction.v pattern:
    - Z, positive, N → Zarith [Big_int_Z.big_int]
    - nat → OCaml [int] (used only as fuel for [precompute_aux] +
            as the [delegate] identifier)
    - Output directory: ./extraction/

    Output files: extraction/SwrrModelZ.ml + extraction/SwrrModelZ.mli.
    Both are auto-generated; do not edit by hand.  A thin hand-written
    facade [extraction/SwrrModel.ml] gives the conformance harness a
    friendlier API. *)

From Stdlib Require Import ZArith List Bool Extraction.
From Stdlib Require Import ExtrOcamlBasic ExtrOcamlZBigInt.
Require Import SwrrSpec.SwrrSpec.

(* nat is used as fuel for [precompute_aux] and as the [delegate]
   identifier — keep as native OCaml int.  Big-int fuel is overkill;
   [delegate] ids fit comfortably in 63-bit ints. *)
Extract Inductive nat => "int" ["0" "(fun x -> x + 1)"]
  "(fun fz fs n -> if n = 0 then fz () else fs (n - 1))".
Extract Inlined Constant Nat.add => "(+)".
Extract Inlined Constant Nat.eqb => "(=)".
Extract Inlined Constant Z.to_nat =>
  "(fun z -> if Big_int_Z.sign_big_int z <= 0 then 0
             else Big_int_Z.int_of_big_int z)".

(* Booleans and list combinators — native OCaml.  [ExtrOcamlZBigInt]
   already handles Z/N/positive arithmetic, so no extras needed for
   [Z.add], [Z.sub], [Z.max], [Z.modulo], [Z.eqb], etc. *)
Extract Inlined Constant negb => "not".
Extract Inlined Constant andb => "(&&)".
Extract Inlined Constant orb  => "(||)".

Extract Inlined Constant List.filter => "List.filter".
Extract Inlined Constant List.fold_left =>
  "(fun f l a -> List.fold_left f a l)".
Extract Inlined Constant List.fold_right =>
  "(fun f init l -> List.fold_right f l init)".

(* Output configuration *)

Set Extraction Output Directory "extraction".
Extraction Language OCaml.

(* The extracted model exposes the operational semantics of §3 to OCaml.
   Property statements from §4 are NOT extracted — they live in [Prop] and
   are discharged at the Rocq level. *)
Extraction "SwrrModelZ"
  total_stake
  credit_increment
  pick_winner
  tick
  precompute_cycle
  selected_of
  final_credits_of
  baker_at
  cycle_transition
  deactivation_reset.
