open BinInt
open Datatypes
open List

type address = int

val lookup_z : (address * int) list -> address -> int

val update_z : (address * int) list -> address -> int -> (address * int) list

val in_listb : int -> int list -> bool

val slotround_eqb : (int * int) -> (int * int) -> bool

type op_kind =
| OpAttestation of int * int * int * bool
| OpProposals of int * int * bool * bool
| OpBallot of int * int * int * int * bool * bool
| OpNonceRevelation of int * int * int * bool * bool * bool
| OpActivation of int * int
| OpDoubleEvidence of int * int * int * int * bool
| OpTransaction of int * int * int * int * int * int * bool
| OpDelegation of int * int * int * int * int * bool
| OpOrigination of int * int * int * int * int * int * bool
| OpNoop

val op_kind_rect :
  (int -> int -> int -> bool -> 'a1) -> (int -> int -> bool -> bool -> 'a1)
  -> (int -> int -> int -> int -> bool -> bool -> 'a1) -> (int -> int -> int
  -> bool -> bool -> bool -> 'a1) -> (int -> int -> 'a1) -> (int -> int ->
  int -> int -> bool -> 'a1) -> (int -> int -> int -> int -> int -> int ->
  bool -> 'a1) -> (int -> int -> int -> int -> int -> bool -> 'a1) -> (int ->
  int -> int -> int -> int -> int -> bool -> 'a1) -> 'a1 -> op_kind -> 'a1

val op_kind_rec :
  (int -> int -> int -> bool -> 'a1) -> (int -> int -> bool -> bool -> 'a1)
  -> (int -> int -> int -> int -> bool -> bool -> 'a1) -> (int -> int -> int
  -> bool -> bool -> bool -> 'a1) -> (int -> int -> 'a1) -> (int -> int ->
  int -> int -> bool -> 'a1) -> (int -> int -> int -> int -> int -> int ->
  bool -> 'a1) -> (int -> int -> int -> int -> int -> bool -> 'a1) -> (int ->
  int -> int -> int -> int -> int -> bool -> 'a1) -> 'a1 -> op_kind -> 'a1

type context = { balances : (address * int) list;
                 counters : (address * int) list; attesting_power : int;
                 vote_yay : int; vote_nay : int; vote_pass : int;
                 allocated : int list; delegates : (address * int) list }

val balances : context -> (address * int) list

val counters : context -> (address * int) list

val attesting_power : context -> int

val vote_yay : context -> int

val vote_nay : context -> int

val vote_pass : context -> int

val allocated : context -> int list

val delegates : context -> (address * int) list

type conflict_state = { consensus_seen : (int * int) list;
                        proposals_seen : int list; ballots_seen : int list;
                        nonces_seen : int list; activation_seen : int list;
                        denounced_seen : int list; manager_seen : int list;
                        block_gas : int }

val consensus_seen : conflict_state -> (int * int) list

val proposals_seen : conflict_state -> int list

val ballots_seen : conflict_state -> int list

val nonces_seen : conflict_state -> int list

val activation_seen : conflict_state -> int list

val denounced_seen : conflict_state -> int list

val manager_seen : conflict_state -> int list

val block_gas : conflict_state -> int

val empty_context : context

val empty_cs : conflict_state

type validate_error =
| ConsensusConflict of int
| ConsensusBadSignature of int
| ConsensusNoPower of int
| ProposalsConflict of int
| ProposalsWrongPeriod of int
| ProposalsNoPower of int
| ProposalsBadSignature of int
| BallotConflict of int
| BallotWrongPeriod of int
| BallotBadSignature of int
| NonceConflict of int
| NonceWindowClosed of int
| NonceHashMismatch of int
| NonceBadSignature of int
| ActivationConflict of int
| EvidenceConflict of int
| EvidenceInvalid of int
| ManagerConflict of int
| ManagerNotAllocated of int
| ManagerBadSignature of int
| ManagerCounterMismatch of int
| ManagerBalanceTooLow of int
| ManagerGasExceeded of int
| OriginationConflict of int

val validate_error_rect :
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> validate_error -> 'a1

val validate_error_rec :
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
  (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
  'a1) -> (int -> 'a1) -> validate_error -> 'a1

type 'a vres = (validate_error, 'a) vres_result

val validate_op : context -> conflict_state -> op_kind -> conflict_state vres

val apply_op : context -> op_kind -> context option

val validate_all :
  context -> conflict_state -> op_kind list -> conflict_state vres

val apply_all : context -> op_kind list -> context option
