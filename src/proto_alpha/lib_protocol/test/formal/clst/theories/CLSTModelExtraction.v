(** CLSTModelExtraction — Extract CLSTModel (rate-aware) to OCaml.

    All Rocq integer types are mapped to OCaml [int].
    [ExtrOcamlBasic] maps bool/option/prod/list to their native OCaml
    equivalents so the extracted code needs no shim modules.

    Extracted functions include the shared ledger helpers from CLSTSpec
    and all six rate-aware transitions from CLSTModel:
      T1 do_deposit  (mint_tokens)
      T2 do_reward
      T3 do_redeem   (token_to_tez)
      FA2.1 do_transfer
      T4 do_finalize
      T5 do_slash    (slash_frozen)
*)

From Stdlib Require Import ZArith List Bool Extraction ExtrOcamlBasic.
Require Import CLSTSpec.CLSTSpec.
Require Import CLSTSpec.CLSTModel.

(* Map Rocq integer types to OCaml int *)
Extract Inductive Z => "int"
  [ "0" "(fun x -> x)" "(fun x -> -x)" ]
  "(fun fz fp fn z -> if z = 0 then fz () else if z > 0 then fp z else fn (-z))".
Extract Inductive positive => "int"
  [ "(fun x -> 2*x+1)" "(fun x -> 2*x)" "1" ]
  "(fun fp2p1 fp2 f1 p ->
       if p = 1 then f1 ()
       else if p mod 2 = 1 then fp2p1 (p/2)
       else fp2 (p/2))".

(* Arithmetic *)
Extract Inlined Constant Z.add     => "(+)".
Extract Inlined Constant Z.sub     => "(-)".
Extract Inlined Constant Z.mul     => "( * )".
Extract Inlined Constant Z.div     => "(/)".
Extract Inlined Constant Z.opp     => "(fun x -> -x)".
Extract Inlined Constant Z.eqb     => "(=)".
Extract Inlined Constant Z.ltb     => "(<)".
Extract Inlined Constant Z.leb     => "(<=)".
Extract Inlined Constant Z.compare => "Int.compare".
Extract Inlined Constant Z.succ    => "(fun x -> x+1)".
Extract Inlined Constant Z.pred    => "(fun x -> x-1)".

(* Boolean operations *)
Extract Inlined Constant negb => "not".
Extract Inlined Constant andb => "(&&)".
Extract Inlined Constant orb  => "(||)".

(* List operations — use OCaml stdlib equivalents *)
Extract Inlined Constant List.filter     => "List.filter".
Extract Inlined Constant List.fold_right =>
  "(fun f init l -> List.fold_right f l init)".

Extraction Language OCaml.
Extraction "extraction/CLSTModel"
  ledger_get
  ledger_set
  ledger_sum
  mint_tokens
  token_to_tez
  do_deposit
  do_reward
  do_redeem
  do_transfer
  do_finalize
  do_slash
  empty_clst.
