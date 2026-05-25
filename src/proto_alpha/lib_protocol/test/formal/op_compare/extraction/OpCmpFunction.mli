open BinInt
open Datatypes
open OpCmpTypes

val cmp_lexico : comparison -> (unit -> comparison) -> comparison

val cmp_list_Z : int list -> int list -> comparison

val compare_pass : pass -> pass -> comparison

val compare_round_infos : round_infos -> round_infos -> comparison

val compare_consensus_weight : weight -> weight -> comparison

val compare_vote_weight : weight -> weight -> comparison

val compare_anonymous_weight : weight -> weight -> comparison

val compare_manager_weight : weight -> weight -> comparison

val compare_operation_weight :
  operation_weight -> operation_weight -> comparison
