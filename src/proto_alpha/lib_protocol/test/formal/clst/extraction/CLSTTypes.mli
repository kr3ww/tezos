
type __ = Obj.t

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
 end

type address = int

type ledger = (address * int) list

val ledger_get : ledger -> address -> int

val ledger_set : ledger -> address -> int -> ledger

val ledger_sum : ledger -> int

type frozen_map = (int * int) list

type clst_state = { cs_ledger : ledger; cs_supply : int;
                    cs_frozen : frozen_map; cs_finalizable : int }

type staking_state =
  int
  (* singleton inductive, whose constructor was Build_staking_state *)

type wf_state = __

val do_deposit : clst_state -> address -> int -> clst_state option

val do_redeem : clst_state -> address -> int -> int -> clst_state option

val do_transfer : clst_state -> address -> address -> int -> clst_state option

val do_finalize : clst_state -> int -> clst_state

val do_reward : staking_state -> int -> staking_state option

val do_slash : staking_state -> int -> staking_state option
