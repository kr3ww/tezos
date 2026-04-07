open BinInt
open List

type address = int

type op_kind =
| OpConsensus of address
| OpVoting of address
| OpAnonymous of address
| OpManager of address
| OpNoop

val op_kind_rect :
  (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
  'a1) -> 'a1 -> op_kind -> 'a1

val op_kind_rec :
  (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
  'a1) -> 'a1 -> op_kind -> 'a1

type conflict_state = { consensus_seen : address list;
                        voting_seen : address list;
                        anonymous_seen : address list;
                        manager_seen : address list }

val consensus_seen : conflict_state -> address list

val voting_seen : conflict_state -> address list

val anonymous_seen : conflict_state -> address list

val manager_seen : conflict_state -> address list

val empty_cs : conflict_state

type apply_state = { applied_consensus : address list;
                     applied_voting : address list;
                     applied_anonymous : address list;
                     applied_managers : address list }

val applied_consensus : apply_state -> address list

val applied_voting : apply_state -> address list

val applied_anonymous : apply_state -> address list

val applied_managers : apply_state -> address list

val empty_as : apply_state

type validate_error =
| ConsensusConflict of address
| VotingConflict of address
| AnonymousConflict of address
| ManagerConflict of address

val validate_error_rect :
  (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
  'a1) -> validate_error -> 'a1

val validate_error_rec :
  (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
  'a1) -> validate_error -> 'a1

type 'a vres = (validate_error, 'a) vres_result

val validate_op : conflict_state -> op_kind -> conflict_state vres

val apply_op : apply_state -> op_kind -> apply_state option

val validate_all : conflict_state -> op_kind list -> conflict_state vres

val apply_all : apply_state -> op_kind list -> apply_state option

val extract_consensus : op_kind list -> address list

val extract_voting : op_kind list -> address list

val extract_anonymous : op_kind list -> address list

val extract_managers : op_kind list -> address list
