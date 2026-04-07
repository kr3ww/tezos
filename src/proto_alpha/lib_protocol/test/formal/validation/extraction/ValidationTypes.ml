open BinInt
open List

type address = int

type op_kind =
| OpConsensus of address
| OpVoting of address
| OpAnonymous of address
| OpManager of address
| OpNoop

(** val op_kind_rect :
    (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
    'a1) -> 'a1 -> op_kind -> 'a1 **)

let op_kind_rect f f0 f1 f2 f3 = function
| OpConsensus key -> f key
| OpVoting key -> f0 key
| OpAnonymous key -> f1 key
| OpManager src -> f2 src
| OpNoop -> f3

(** val op_kind_rec :
    (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
    'a1) -> 'a1 -> op_kind -> 'a1 **)

let op_kind_rec f f0 f1 f2 f3 = function
| OpConsensus key -> f key
| OpVoting key -> f0 key
| OpAnonymous key -> f1 key
| OpManager src -> f2 src
| OpNoop -> f3

type conflict_state = { consensus_seen : address list;
                        voting_seen : address list;
                        anonymous_seen : address list;
                        manager_seen : address list }

(** val consensus_seen : conflict_state -> address list **)

let consensus_seen c =
  c.consensus_seen

(** val voting_seen : conflict_state -> address list **)

let voting_seen c =
  c.voting_seen

(** val anonymous_seen : conflict_state -> address list **)

let anonymous_seen c =
  c.anonymous_seen

(** val manager_seen : conflict_state -> address list **)

let manager_seen c =
  c.manager_seen

(** val empty_cs : conflict_state **)

let empty_cs =
  { consensus_seen = []; voting_seen = []; anonymous_seen = [];
    manager_seen = [] }

type apply_state = { applied_consensus : address list;
                     applied_voting : address list;
                     applied_anonymous : address list;
                     applied_managers : address list }

(** val applied_consensus : apply_state -> address list **)

let applied_consensus a =
  a.applied_consensus

(** val applied_voting : apply_state -> address list **)

let applied_voting a =
  a.applied_voting

(** val applied_anonymous : apply_state -> address list **)

let applied_anonymous a =
  a.applied_anonymous

(** val applied_managers : apply_state -> address list **)

let applied_managers a =
  a.applied_managers

(** val empty_as : apply_state **)

let empty_as =
  { applied_consensus = []; applied_voting = []; applied_anonymous = [];
    applied_managers = [] }

type validate_error =
| ConsensusConflict of address
| VotingConflict of address
| AnonymousConflict of address
| ManagerConflict of address

(** val validate_error_rect :
    (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
    'a1) -> validate_error -> 'a1 **)

let validate_error_rect f f0 f1 f2 = function
| ConsensusConflict key -> f key
| VotingConflict key -> f0 key
| AnonymousConflict key -> f1 key
| ManagerConflict src -> f2 src

(** val validate_error_rec :
    (address -> 'a1) -> (address -> 'a1) -> (address -> 'a1) -> (address ->
    'a1) -> validate_error -> 'a1 **)

let validate_error_rec f f0 f1 f2 = function
| ConsensusConflict key -> f key
| VotingConflict key -> f0 key
| AnonymousConflict key -> f1 key
| ManagerConflict src -> f2 src

type 'a vres = (validate_error, 'a) vres_result

(** val validate_op : conflict_state -> op_kind -> conflict_state vres **)

let validate_op cs = function
| OpConsensus key ->
  if existsb (Z.eqb key) cs.consensus_seen
  then VErr (ConsensusConflict key)
  else VOk { consensus_seen = (key :: cs.consensus_seen); voting_seen =
         cs.voting_seen; anonymous_seen = cs.anonymous_seen; manager_seen =
         cs.manager_seen }
| OpVoting key ->
  if existsb (Z.eqb key) cs.voting_seen
  then VErr (VotingConflict key)
  else VOk { consensus_seen = cs.consensus_seen; voting_seen =
         (key :: cs.voting_seen); anonymous_seen = cs.anonymous_seen;
         manager_seen = cs.manager_seen }
| OpAnonymous key ->
  if existsb (Z.eqb key) cs.anonymous_seen
  then VErr (AnonymousConflict key)
  else VOk { consensus_seen = cs.consensus_seen; voting_seen =
         cs.voting_seen; anonymous_seen = (key :: cs.anonymous_seen);
         manager_seen = cs.manager_seen }
| OpManager src ->
  if existsb (Z.eqb src) cs.manager_seen
  then VErr (ManagerConflict src)
  else VOk { consensus_seen = cs.consensus_seen; voting_seen =
         cs.voting_seen; anonymous_seen = cs.anonymous_seen; manager_seen =
         (src :: cs.manager_seen) }
| OpNoop -> VOk cs

(** val apply_op : apply_state -> op_kind -> apply_state option **)

let apply_op st = function
| OpConsensus key ->
  if existsb (Z.eqb key) st.applied_consensus
  then None
  else Some { applied_consensus = (key :: st.applied_consensus);
         applied_voting = st.applied_voting; applied_anonymous =
         st.applied_anonymous; applied_managers = st.applied_managers }
| OpVoting key ->
  if existsb (Z.eqb key) st.applied_voting
  then None
  else Some { applied_consensus = st.applied_consensus; applied_voting =
         (key :: st.applied_voting); applied_anonymous =
         st.applied_anonymous; applied_managers = st.applied_managers }
| OpAnonymous key ->
  if existsb (Z.eqb key) st.applied_anonymous
  then None
  else Some { applied_consensus = st.applied_consensus; applied_voting =
         st.applied_voting; applied_anonymous =
         (key :: st.applied_anonymous); applied_managers =
         st.applied_managers }
| OpManager src ->
  if existsb (Z.eqb src) st.applied_managers
  then None
  else Some { applied_consensus = st.applied_consensus; applied_voting =
         st.applied_voting; applied_anonymous = st.applied_anonymous;
         applied_managers = (src :: st.applied_managers) }
| OpNoop -> Some st

(** val validate_all :
    conflict_state -> op_kind list -> conflict_state vres **)

let rec validate_all cs = function
| [] -> VOk cs
| op :: rest ->
  (match validate_op cs op with
   | VErr e -> VErr e
   | VOk cs' -> validate_all cs' rest)

(** val apply_all : apply_state -> op_kind list -> apply_state option **)

let rec apply_all st = function
| [] -> Some st
| op :: rest ->
  (match apply_op st op with
   | Some st' -> apply_all st' rest
   | None -> None)

(** val extract_consensus : op_kind list -> address list **)

let rec extract_consensus = function
| [] -> []
| o :: rest ->
  (match o with
   | OpConsensus key -> key :: (extract_consensus rest)
   | _ -> extract_consensus rest)

(** val extract_voting : op_kind list -> address list **)

let rec extract_voting = function
| [] -> []
| o :: rest ->
  (match o with
   | OpVoting key -> key :: (extract_voting rest)
   | _ -> extract_voting rest)

(** val extract_anonymous : op_kind list -> address list **)

let rec extract_anonymous = function
| [] -> []
| o :: rest ->
  (match o with
   | OpAnonymous key -> key :: (extract_anonymous rest)
   | _ -> extract_anonymous rest)

(** val extract_managers : op_kind list -> address list **)

let rec extract_managers = function
| [] -> []
| o :: rest ->
  (match o with
   | OpManager src -> src :: (extract_managers rest)
   | _ -> extract_managers rest)
