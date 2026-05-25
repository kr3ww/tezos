(** TokenExtraction — Extraction directives for the Token model.

    Extracts the executable parts to OCaml, mapping:
    - Z → int  (inline arithmetic; no external BinInt module needed)
    - bool, list, option, prod, unit → standard OCaml (via ExtrOcamlBasic)
    - sum → tres_result (custom type in token_model_shims.ml)
*)

From TokenSpec Require Import TokenTypes.
From Stdlib Require Extraction.
From Stdlib Require Import ExtrOcamlBasic ZArith NArith.

(** ---- Z → int ---- *)
Extract Inductive Z => "int" [ "0" "" "(~-)" ]
  "(fun f0 fp fn z -> if z=0 then f0 () else if z>0 then fp z else fn (-z))".

Extract Inductive positive => "int"
  [ "(fun p->1+2*p)" "(fun p->2*p)" "1" ]
  "(fun f2p1 f2p f1 p ->
    if p<=1 then f1 () else if p mod 2 = 0 then f2p (p/2) else f2p1 (p/2))".

Extract Inductive N => "int" [ "0" "" ]
  "(fun f0 fp n -> if n=0 then f0 () else fp n)".

Extract Inlined Constant Z.add     => "(+)".
Extract Inlined Constant Z.sub     => "(-)".
Extract Inlined Constant Z.mul     => "( * )".
Extract Inlined Constant Z.opp     => "(~-)".
Extract Inlined Constant Z.abs     => "Stdlib.Int.abs".
Extract Inlined Constant Z.min     => "Stdlib.min".
Extract Inlined Constant Z.max     => "Stdlib.max".
Extract Inlined Constant Z.succ    => "Stdlib.Int.succ".
Extract Inlined Constant Z.pred    => "Stdlib.Int.pred".
Extract Inlined Constant Z.eqb     => "(=)".
Extract Inlined Constant Z.ltb     => "(<)".
Extract Inlined Constant Z.leb     => "(<=)".
Extract Inlined Constant Z.gtb     => "(>)".
Extract Inlined Constant Z.geb     => "(>=)".
Extract Inlined Constant Z.compare =>
  "(fun x y -> if x=y then Eq else if x<y then Lt else Gt)".
Extract Inlined Constant Z.of_nat  => "(fun n -> n)".

(** ---- bool: inline negb since ExtrOcamlBasic handles constructors ---- *)
Extract Inlined Constant negb => "(not)".
Extract Inlined Constant andb => "(&&)".
Extract Inlined Constant orb  => "(||)".

(** ---- nat → int ---- *)
Extract Inductive nat => "int" [ "0" "(fun n -> n+1)" ]
  "(fun fO fS n -> if n=0 then fO () else fS (n-1))".

(** ---- List utilities ---- *)
Extract Inlined Constant List.filter    => "List.filter".
Extract Inlined Constant List.map       => "List.map".
Extract Inlined Constant List.app       => "(@)".
Extract Inlined Constant List.length    => "List.length".
(* fold_right: Rocq order is (f, init, list); OCaml is (f, list, init) — swap *)
Extract Inlined Constant List.fold_right =>
  "(fun f a l -> List.fold_right f l a)".

(** ---- fst / snd ---- *)
Extract Inlined Constant fst => "fst".
Extract Inlined Constant snd => "snd".

(** ---- sum → tres_result (defined in token_model_shims.ml) ---- *)
Extract Inductive sum => "tres_result" [ "Err" "Val" ].

Set Extraction Output Directory "extraction".

Extraction Library TokenTypes.
