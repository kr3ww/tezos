
type __ = Obj.t

val negb : bool -> bool

type comparison =
| Eq
| Lt
| Gt

module Nat :
 sig
  val eqb : int -> int -> bool

  val leb : int -> int -> bool
 end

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

module Coq_Pos :
 sig
  val eq_dec : int -> int -> bool
 end

module Z :
 sig
  val double : int -> int

  val succ_double : int -> int

  val pred_double : int -> int

  val pos_sub : int -> int -> int

  val add : int -> int -> int

  val opp : int -> int

  val sub : int -> int -> int

  val compare : int -> int -> comparison

  val leb : int -> int -> bool

  val ltb : int -> int -> bool

  val eqb : int -> int -> bool

  val zero : int

  val eq_dec : int -> int -> bool
 end

val list_eq_dec : ('a1 -> 'a1 -> bool) -> 'a1 list -> 'a1 list -> bool

type address = int list

type op_hash = int list

val address_eqb : address -> address -> bool

type pass =
| P_Consensus
| P_Voting
| P_Anonymous
| P_Manager
| P_Noop

val pass_rank : pass -> int

val pass_le : pass -> pass -> bool

type operation =
| Op_manager of address * int * int * int
| Op_consensus of int * int * int
| Op_voting of address
| Op_anonymous of op_hash
| Op_noop

val pass_of : operation -> pass

type context = { balance : (address -> int); counter : (address -> int);
                 block_gas_remaining : int }

type conflict_state = { manager_seen : (address -> bool);
                        consensus_seen : (int -> int -> int -> bool);
                        voting_seen : (address -> bool);
                        anonymous_seen : (op_hash -> bool) }

val empty_conflict_state : conflict_state

val solvable : context -> address -> int -> int -> int -> bool

val no_conflict : conflict_state -> operation -> bool

val record_op : conflict_state -> operation -> conflict_state

val validate_op :
  context -> conflict_state -> operation -> conflict_state option

val stage1_apply : context -> address -> int -> int -> context option

val apply_op : context -> operation -> context option

val validate_all :
  context -> conflict_state -> operation list -> (conflict_state * context)
  option

val apply_all : operation list -> context -> context option

val is_pass_ordered : operation list -> bool

val validate_all_apply_all : __
