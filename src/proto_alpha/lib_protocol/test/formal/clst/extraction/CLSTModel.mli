
val fst : ('a1 * 'a2) -> 'a1

val snd : ('a1 * 'a2) -> 'a2

type comparison =
| Eq
| Lt
| Gt

module Pos :
 sig
  val succ : int -> int

  val add : int -> int -> int

  val add_carry : int -> int -> int

  val pred_double : int -> int

  val mul : int -> int -> int

  val compare_cont : comparison -> int -> int -> comparison

  val compare : int -> int -> comparison

  val eqb : int -> int -> bool
 end

module Z :
 sig
  val double : int -> int

  val succ_double : int -> int

  val pred_double : int -> int

  val pos_sub : int -> int -> int

  val pos_div_eucl : int -> int -> int * int

  val div_eucl : int -> int -> int * int
 end

val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list

type address = int

type ledger = (address * int) list

val ledger_get : ledger -> address -> int

val ledger_set : ledger -> address -> int -> ledger

val ledger_sum : ledger -> int

val mint_tokens : int -> int -> int -> int

val token_to_tez : int -> int -> int -> int

val slash_bucket : int -> int -> int -> int

val slash_frozen : ledger -> int -> int -> ledger

type clst_state = { cs_ledger : ledger; cs_supply : int; cs_staking : 
                    int; cs_frozen : ledger; cs_finalizable : int }

val do_deposit : clst_state -> address -> int -> clst_state option

val do_reward : clst_state -> int -> clst_state option

val do_redeem : clst_state -> address -> int -> int -> clst_state option

val do_transfer : clst_state -> address -> address -> int -> clst_state option

val do_finalize : clst_state -> int -> clst_state

val do_slash : clst_state -> int -> clst_state option

val empty_clst : clst_state
