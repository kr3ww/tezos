
type comparison =
| Eq
| Lt
| Gt

module Nat :
 sig
  val compare : int -> int -> comparison
 end

module Pos :
 sig
  val succ : int -> int

  val add : int -> int -> int

  val add_carry : int -> int -> int

  val mul : int -> int -> int

  val compare_cont : comparison -> int -> int -> comparison

  val compare : int -> int -> comparison
 end

module Z :
 sig
  val mul : int -> int -> int

  val compare : int -> int -> comparison

  val leb : int -> int -> bool
 end

val pass_consensus : int

val pass_voting : int

val pass_anonymous : int

val pass_manager : int

val pass_noop : int

type operation_weight =
| OW_preattestation of int * int * int
| OW_attestation of int * int * int * int
| OW_aggregate of int * int * int list
| OW_proposals of int * int list
| OW_ballot of int * int list
| OW_double_consensus of int * int
| OW_double_baking of int * int * int list
| OW_dal_entrapment of int * int
| OW_vdf_revelation of int list
| OW_seed_nonce of int
| OW_activate_account of int list
| OW_drain_delegate of int list
| OW_manager of int * int * int list
| OW_noop

val pass_of : operation_weight -> int

val cmp_nat : int -> int -> comparison

val cmp_Z : int -> int -> comparison

val cmp_reverse : comparison -> comparison

val cmp_lexico : comparison -> comparison -> comparison

val cmp_list_Z : int list -> int list -> comparison

val cmp_list_nat : int list -> int list -> comparison

val cmp_round_infos : int -> int -> int -> int -> comparison

val compare_consensus_weight :
  operation_weight -> operation_weight -> comparison

val compare_vote_weight : operation_weight -> operation_weight -> comparison

val compare_anonymous_weight :
  operation_weight -> operation_weight -> comparison

val effective_gas : int -> int

val compare_manager_weight :
  operation_weight -> operation_weight -> comparison

val compare_weight : operation_weight -> operation_weight -> comparison
