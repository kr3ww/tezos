(** OpCmpExtraction — Extract [compare_weight] to OCaml.

    Extraction targets:
      - [compare_weight]  : the top-level comparison function
      - [operation_weight]: the abstract weight type

    Mapping of Rocq types to OCaml:
      - [comparison]      : kept as a sum type; a [comparison_case] shim
                            in the extracted module maps it to [-1 | 0 | 1]
                            so that the PBT harness can compare against the
                            OCaml protocol implementation's [int] return value.
      - [Z]               : [int] (via the standard extraction for ZArith)
      - [nat]             : [int]
      - [list]            : [list]

    The extracted file is written to [../extraction/op_compare.ml].
    A hand-written shim [../test/op_compare_shim.ml] converts from the
    concrete Tezos protocol types ([operation_weight] in [operation_repr.ml])
    to the abstract [operation_weight] of this model, enabling property-based
    testing with QCheck. *)

From Stdlib Require Import ZArith List ExtrOcamlBasic ExtrOcamlZInt ExtrOcamlNatInt.
From OpCmpSpec Require Import OpCmpTypes OpCmpFunction.

(** ================================================================= *)
(** Extraction directives                                             *)
(** ================================================================= *)

(** [comparison] is extracted with its default Rocq constructor names
    [Eq | Lt | Gt] (in Rocq's constructor order).  No custom directive is
    needed: the default extraction generates [type comparison = Eq | Lt | Gt]
    in the output file, which is what the OCaml harness uses.

    Note: an [Extract Inductive comparison => "comparison" [...]] directive
    would instruct Rocq to assume the type already exists externally and omit
    the definition from the output, causing an "Unbound type constructor"
    compile error.  We therefore do not use that directive. *)

(** [Z] and [nat] are extracted to [int] by [ExtrOcamlZInt] / [ExtrOcamlNatInt].
    This is sound for the PBT use case (field values are small);
    proof-side results remain valid over all [Z] / [nat]. *)

(** ================================================================= *)
(** Generate the OCaml file                                           *)
(** ================================================================= *)

Extraction "extraction/op_compare.ml"
  operation_weight
  pass_of
  compare_weight.
