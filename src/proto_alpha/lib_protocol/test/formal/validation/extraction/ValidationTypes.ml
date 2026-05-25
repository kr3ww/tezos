open BinInt
open Datatypes
open List

type address = int

(** val lookup_z : (address * int) list -> address -> int **)

let rec lookup_z m a =
  match m with
  | [] -> 0
  | p :: rest -> let (k, v) = p in if Z.eqb k a then v else lookup_z rest a

(** val update_z :
    (address * int) list -> address -> int -> (address * int) list **)

let update_z m a v =
  (a, v) :: (filter (fun p -> (not) (Z.eqb (fst p) a)) m)

(** val in_listb : int -> int list -> bool **)

let in_listb k l =
  existsb (Z.eqb k) l

(** val slotround_eqb : (int * int) -> (int * int) -> bool **)

let slotround_eqb p q =
  (&&) (Z.eqb (fst p) (fst q)) (Z.eqb (snd p) (snd q))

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

(** val op_kind_rect :
    (int -> int -> int -> bool -> 'a1) -> (int -> int -> bool -> bool -> 'a1)
    -> (int -> int -> int -> int -> bool -> bool -> 'a1) -> (int -> int ->
    int -> bool -> bool -> bool -> 'a1) -> (int -> int -> 'a1) -> (int -> int
    -> int -> int -> bool -> 'a1) -> (int -> int -> int -> int -> int -> int
    -> bool -> 'a1) -> (int -> int -> int -> int -> int -> bool -> 'a1) ->
    (int -> int -> int -> int -> int -> int -> bool -> 'a1) -> 'a1 -> op_kind
    -> 'a1 **)

let op_kind_rect f f0 f1 f2 f3 f4 f5 f6 f7 f8 = function
| OpAttestation (slot, round, power, sig_ok) -> f slot round power sig_ok
| OpProposals (delegate, power, period_ok, sig_ok) ->
  f0 delegate power period_ok sig_ok
| OpBallot (delegate, yay, nay, pass, period_ok, sig_ok) ->
  f1 delegate yay nay pass period_ok sig_ok
| OpNonceRevelation (level, tip, revealer, window_ok, hash_ok, sig_ok) ->
  f2 level tip revealer window_ok hash_ok sig_ok
| OpActivation (account, amount) -> f3 account amount
| OpDoubleEvidence (accused, accuser, slash, reward, valid) ->
  f4 accused accuser slash reward valid
| OpTransaction (src, dst, amount, fee, gas_limit, ctr, sig_ok) ->
  f5 src dst amount fee gas_limit ctr sig_ok
| OpDelegation (src, new_delegate, fee, gas_limit, ctr, sig_ok) ->
  f6 src new_delegate fee gas_limit ctr sig_ok
| OpOrigination (src, new_contract, init_balance, fee, gas_limit, ctr, sig_ok) ->
  f7 src new_contract init_balance fee gas_limit ctr sig_ok
| OpNoop -> f8

(** val op_kind_rec :
    (int -> int -> int -> bool -> 'a1) -> (int -> int -> bool -> bool -> 'a1)
    -> (int -> int -> int -> int -> bool -> bool -> 'a1) -> (int -> int ->
    int -> bool -> bool -> bool -> 'a1) -> (int -> int -> 'a1) -> (int -> int
    -> int -> int -> bool -> 'a1) -> (int -> int -> int -> int -> int -> int
    -> bool -> 'a1) -> (int -> int -> int -> int -> int -> bool -> 'a1) ->
    (int -> int -> int -> int -> int -> int -> bool -> 'a1) -> 'a1 -> op_kind
    -> 'a1 **)

let op_kind_rec f f0 f1 f2 f3 f4 f5 f6 f7 f8 = function
| OpAttestation (slot, round, power, sig_ok) -> f slot round power sig_ok
| OpProposals (delegate, power, period_ok, sig_ok) ->
  f0 delegate power period_ok sig_ok
| OpBallot (delegate, yay, nay, pass, period_ok, sig_ok) ->
  f1 delegate yay nay pass period_ok sig_ok
| OpNonceRevelation (level, tip, revealer, window_ok, hash_ok, sig_ok) ->
  f2 level tip revealer window_ok hash_ok sig_ok
| OpActivation (account, amount) -> f3 account amount
| OpDoubleEvidence (accused, accuser, slash, reward, valid) ->
  f4 accused accuser slash reward valid
| OpTransaction (src, dst, amount, fee, gas_limit, ctr, sig_ok) ->
  f5 src dst amount fee gas_limit ctr sig_ok
| OpDelegation (src, new_delegate, fee, gas_limit, ctr, sig_ok) ->
  f6 src new_delegate fee gas_limit ctr sig_ok
| OpOrigination (src, new_contract, init_balance, fee, gas_limit, ctr, sig_ok) ->
  f7 src new_contract init_balance fee gas_limit ctr sig_ok
| OpNoop -> f8

type context = { balances : (address * int) list;
                 counters : (address * int) list; attesting_power : int;
                 vote_yay : int; vote_nay : int; vote_pass : int;
                 allocated : int list; delegates : (address * int) list }

(** val balances : context -> (address * int) list **)

let balances c =
  c.balances

(** val counters : context -> (address * int) list **)

let counters c =
  c.counters

(** val attesting_power : context -> int **)

let attesting_power c =
  c.attesting_power

(** val vote_yay : context -> int **)

let vote_yay c =
  c.vote_yay

(** val vote_nay : context -> int **)

let vote_nay c =
  c.vote_nay

(** val vote_pass : context -> int **)

let vote_pass c =
  c.vote_pass

(** val allocated : context -> int list **)

let allocated c =
  c.allocated

(** val delegates : context -> (address * int) list **)

let delegates c =
  c.delegates

type conflict_state = { consensus_seen : (int * int) list;
                        proposals_seen : int list; ballots_seen : int list;
                        nonces_seen : int list; activation_seen : int list;
                        denounced_seen : int list; manager_seen : int list;
                        block_gas : int }

(** val consensus_seen : conflict_state -> (int * int) list **)

let consensus_seen c =
  c.consensus_seen

(** val proposals_seen : conflict_state -> int list **)

let proposals_seen c =
  c.proposals_seen

(** val ballots_seen : conflict_state -> int list **)

let ballots_seen c =
  c.ballots_seen

(** val nonces_seen : conflict_state -> int list **)

let nonces_seen c =
  c.nonces_seen

(** val activation_seen : conflict_state -> int list **)

let activation_seen c =
  c.activation_seen

(** val denounced_seen : conflict_state -> int list **)

let denounced_seen c =
  c.denounced_seen

(** val manager_seen : conflict_state -> int list **)

let manager_seen c =
  c.manager_seen

(** val block_gas : conflict_state -> int **)

let block_gas c =
  c.block_gas

(** val empty_context : context **)

let empty_context =
  { balances = []; counters = []; attesting_power = 0; vote_yay = 0;
    vote_nay = 0; vote_pass = 0; allocated = []; delegates = [] }

(** val empty_cs : conflict_state **)

let empty_cs =
  { consensus_seen = []; proposals_seen = []; ballots_seen = [];
    nonces_seen = []; activation_seen = []; denounced_seen = [];
    manager_seen = []; block_gas = 0 }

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

(** val validate_error_rect :
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> validate_error -> 'a1 **)

let validate_error_rect f f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 = function
| ConsensusConflict slot -> f slot
| ConsensusBadSignature slot -> f0 slot
| ConsensusNoPower slot -> f1 slot
| ProposalsConflict delegate -> f2 delegate
| ProposalsWrongPeriod delegate -> f3 delegate
| ProposalsNoPower delegate -> f4 delegate
| ProposalsBadSignature delegate -> f5 delegate
| BallotConflict delegate -> f6 delegate
| BallotWrongPeriod delegate -> f7 delegate
| BallotBadSignature delegate -> f8 delegate
| NonceConflict level -> f9 level
| NonceWindowClosed level -> f10 level
| NonceHashMismatch level -> f11 level
| NonceBadSignature level -> f12 level
| ActivationConflict account -> f13 account
| EvidenceConflict accused -> f14 accused
| EvidenceInvalid accused -> f15 accused
| ManagerConflict src -> f16 src
| ManagerNotAllocated src -> f17 src
| ManagerBadSignature src -> f18 src
| ManagerCounterMismatch src -> f19 src
| ManagerBalanceTooLow src -> f20 src
| ManagerGasExceeded src -> f21 src
| OriginationConflict new_contract -> f22 new_contract

(** val validate_error_rec :
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) ->
    (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int -> 'a1) -> (int ->
    'a1) -> (int -> 'a1) -> validate_error -> 'a1 **)

let validate_error_rec f f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 = function
| ConsensusConflict slot -> f slot
| ConsensusBadSignature slot -> f0 slot
| ConsensusNoPower slot -> f1 slot
| ProposalsConflict delegate -> f2 delegate
| ProposalsWrongPeriod delegate -> f3 delegate
| ProposalsNoPower delegate -> f4 delegate
| ProposalsBadSignature delegate -> f5 delegate
| BallotConflict delegate -> f6 delegate
| BallotWrongPeriod delegate -> f7 delegate
| BallotBadSignature delegate -> f8 delegate
| NonceConflict level -> f9 level
| NonceWindowClosed level -> f10 level
| NonceHashMismatch level -> f11 level
| NonceBadSignature level -> f12 level
| ActivationConflict account -> f13 account
| EvidenceConflict accused -> f14 accused
| EvidenceInvalid accused -> f15 accused
| ManagerConflict src -> f16 src
| ManagerNotAllocated src -> f17 src
| ManagerBadSignature src -> f18 src
| ManagerCounterMismatch src -> f19 src
| ManagerBalanceTooLow src -> f20 src
| ManagerGasExceeded src -> f21 src
| OriginationConflict new_contract -> f22 new_contract

type 'a vres = (validate_error, 'a) vres_result

(** val validate_op :
    context -> conflict_state -> op_kind -> conflict_state vres **)

let validate_op ctx cs = function
| OpAttestation (slot, round, power, sig_ok) ->
  if existsb (slotround_eqb (slot, round)) cs.consensus_seen
  then VErr (ConsensusConflict slot)
  else if (not) sig_ok
       then VErr (ConsensusBadSignature slot)
       else if Z.leb power 0
            then VErr (ConsensusNoPower slot)
            else VOk { consensus_seen = ((slot, round) :: cs.consensus_seen);
                   proposals_seen = cs.proposals_seen; ballots_seen =
                   cs.ballots_seen; nonces_seen = cs.nonces_seen;
                   activation_seen = cs.activation_seen; denounced_seen =
                   cs.denounced_seen; manager_seen = cs.manager_seen;
                   block_gas = cs.block_gas }
| OpProposals (delegate, power, period_ok, sig_ok) ->
  if in_listb delegate cs.proposals_seen
  then VErr (ProposalsConflict delegate)
  else if (not) period_ok
       then VErr (ProposalsWrongPeriod delegate)
       else if Z.leb power 0
            then VErr (ProposalsNoPower delegate)
            else if (not) sig_ok
                 then VErr (ProposalsBadSignature delegate)
                 else VOk { consensus_seen = cs.consensus_seen;
                        proposals_seen = (delegate :: cs.proposals_seen);
                        ballots_seen = cs.ballots_seen; nonces_seen =
                        cs.nonces_seen; activation_seen = cs.activation_seen;
                        denounced_seen = cs.denounced_seen; manager_seen =
                        cs.manager_seen; block_gas = cs.block_gas }
| OpBallot (delegate, _, _, _, period_ok, sig_ok) ->
  if in_listb delegate cs.ballots_seen
  then VErr (BallotConflict delegate)
  else if (not) period_ok
       then VErr (BallotWrongPeriod delegate)
       else if (not) sig_ok
            then VErr (BallotBadSignature delegate)
            else VOk { consensus_seen = cs.consensus_seen; proposals_seen =
                   cs.proposals_seen; ballots_seen =
                   (delegate :: cs.ballots_seen); nonces_seen =
                   cs.nonces_seen; activation_seen = cs.activation_seen;
                   denounced_seen = cs.denounced_seen; manager_seen =
                   cs.manager_seen; block_gas = cs.block_gas }
| OpNonceRevelation (level, _, _, window_ok, hash_ok, sig_ok) ->
  if in_listb level cs.nonces_seen
  then VErr (NonceConflict level)
  else if (not) window_ok
       then VErr (NonceWindowClosed level)
       else if (not) hash_ok
            then VErr (NonceHashMismatch level)
            else if (not) sig_ok
                 then VErr (NonceBadSignature level)
                 else VOk { consensus_seen = cs.consensus_seen;
                        proposals_seen = cs.proposals_seen; ballots_seen =
                        cs.ballots_seen; nonces_seen =
                        (level :: cs.nonces_seen); activation_seen =
                        cs.activation_seen; denounced_seen =
                        cs.denounced_seen; manager_seen = cs.manager_seen;
                        block_gas = cs.block_gas }
| OpActivation (account, _) ->
  if in_listb account cs.activation_seen
  then VErr (ActivationConflict account)
  else VOk { consensus_seen = cs.consensus_seen; proposals_seen =
         cs.proposals_seen; ballots_seen = cs.ballots_seen; nonces_seen =
         cs.nonces_seen; activation_seen = (account :: cs.activation_seen);
         denounced_seen = cs.denounced_seen; manager_seen = cs.manager_seen;
         block_gas = cs.block_gas }
| OpDoubleEvidence (accused, _, _, _, valid) ->
  if in_listb accused cs.denounced_seen
  then VErr (EvidenceConflict accused)
  else if (not) valid
       then VErr (EvidenceInvalid accused)
       else VOk { consensus_seen = cs.consensus_seen; proposals_seen =
              cs.proposals_seen; ballots_seen = cs.ballots_seen;
              nonces_seen = cs.nonces_seen; activation_seen =
              cs.activation_seen; denounced_seen =
              (accused :: cs.denounced_seen); manager_seen = cs.manager_seen;
              block_gas = cs.block_gas }
| OpTransaction (src, _, _, fee, gas_limit, ctr, sig_ok) ->
  if in_listb src cs.manager_seen
  then VErr (ManagerConflict src)
  else if (not) (in_listb src ctx.allocated)
       then VErr (ManagerNotAllocated src)
       else if (not) sig_ok
            then VErr (ManagerBadSignature src)
            else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
                 then VErr (ManagerCounterMismatch src)
                 else if Z.ltb (lookup_z ctx.balances src) fee
                      then VErr (ManagerBalanceTooLow src)
                      else if Z.ltb cs.block_gas gas_limit
                           then VErr (ManagerGasExceeded src)
                           else VOk { consensus_seen = cs.consensus_seen;
                                  proposals_seen = cs.proposals_seen;
                                  ballots_seen = cs.ballots_seen;
                                  nonces_seen = cs.nonces_seen;
                                  activation_seen = cs.activation_seen;
                                  denounced_seen = cs.denounced_seen;
                                  manager_seen = (src :: cs.manager_seen);
                                  block_gas = (Z.sub cs.block_gas gas_limit) }
| OpDelegation (src, _, fee, gas_limit, ctr, sig_ok) ->
  if in_listb src cs.manager_seen
  then VErr (ManagerConflict src)
  else if (not) (in_listb src ctx.allocated)
       then VErr (ManagerNotAllocated src)
       else if (not) sig_ok
            then VErr (ManagerBadSignature src)
            else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
                 then VErr (ManagerCounterMismatch src)
                 else if Z.ltb (lookup_z ctx.balances src) fee
                      then VErr (ManagerBalanceTooLow src)
                      else if Z.ltb cs.block_gas gas_limit
                           then VErr (ManagerGasExceeded src)
                           else VOk { consensus_seen = cs.consensus_seen;
                                  proposals_seen = cs.proposals_seen;
                                  ballots_seen = cs.ballots_seen;
                                  nonces_seen = cs.nonces_seen;
                                  activation_seen = cs.activation_seen;
                                  denounced_seen = cs.denounced_seen;
                                  manager_seen = (src :: cs.manager_seen);
                                  block_gas = (Z.sub cs.block_gas gas_limit) }
| OpOrigination (src, new_contract, _, fee, gas_limit, ctr, sig_ok) ->
  if in_listb src cs.manager_seen
  then VErr (ManagerConflict src)
  else if (not) (in_listb src ctx.allocated)
       then VErr (ManagerNotAllocated src)
       else if (not) sig_ok
            then VErr (ManagerBadSignature src)
            else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
                 then VErr (ManagerCounterMismatch src)
                 else if Z.ltb (lookup_z ctx.balances src) fee
                      then VErr (ManagerBalanceTooLow src)
                      else if Z.ltb cs.block_gas gas_limit
                           then VErr (ManagerGasExceeded src)
                           else if in_listb new_contract ctx.allocated
                                then VErr (OriginationConflict new_contract)
                                else VOk { consensus_seen =
                                       cs.consensus_seen; proposals_seen =
                                       cs.proposals_seen; ballots_seen =
                                       cs.ballots_seen; nonces_seen =
                                       cs.nonces_seen; activation_seen =
                                       cs.activation_seen; denounced_seen =
                                       cs.denounced_seen; manager_seen =
                                       (src :: cs.manager_seen); block_gas =
                                       (Z.sub cs.block_gas gas_limit) }
| OpNoop -> VOk cs

(** val apply_op : context -> op_kind -> context option **)

let apply_op ctx = function
| OpAttestation (_, _, power, _) ->
  Some { balances = ctx.balances; counters = ctx.counters; attesting_power =
    (Z.add ctx.attesting_power power); vote_yay = ctx.vote_yay; vote_nay =
    ctx.vote_nay; vote_pass = ctx.vote_pass; allocated = ctx.allocated;
    delegates = ctx.delegates }
| OpBallot (_, yay, nay, pass, _, _) ->
  Some { balances = ctx.balances; counters = ctx.counters; attesting_power =
    ctx.attesting_power; vote_yay = (Z.add ctx.vote_yay yay); vote_nay =
    (Z.add ctx.vote_nay nay); vote_pass = (Z.add ctx.vote_pass pass);
    allocated = ctx.allocated; delegates = ctx.delegates }
| OpNonceRevelation (_, tip, revealer, _, _, _) ->
  Some { balances =
    (update_z ctx.balances revealer
      (Z.add (lookup_z ctx.balances revealer) tip));
    counters = ctx.counters; attesting_power = ctx.attesting_power;
    vote_yay = ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass =
    ctx.vote_pass; allocated = ctx.allocated; delegates = ctx.delegates }
| OpActivation (account, amount) ->
  Some { balances =
    (update_z ctx.balances account
      (Z.add (lookup_z ctx.balances account) amount));
    counters = ctx.counters; attesting_power = ctx.attesting_power;
    vote_yay = ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass =
    ctx.vote_pass; allocated = (account :: ctx.allocated); delegates =
    ctx.delegates }
| OpDoubleEvidence (accused, accuser, slash, reward, _) ->
  let new_accused_bal = Z.max 0 (Z.sub (lookup_z ctx.balances accused) slash)
  in
  let new_accuser_bal = Z.add (lookup_z ctx.balances accuser) reward in
  Some { balances =
  (update_z (update_z ctx.balances accused new_accused_bal) accuser
    new_accuser_bal);
  counters = ctx.counters; attesting_power = ctx.attesting_power; vote_yay =
  ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass = ctx.vote_pass;
  allocated = ctx.allocated; delegates = ctx.delegates }
| OpTransaction (src, dst, amount, fee, _, ctr, sig_ok) ->
  if (not) (in_listb src ctx.allocated)
  then None
  else if (not) sig_ok
       then None
       else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
            then None
            else if Z.ltb (lookup_z ctx.balances src) fee
                 then None
                 else let bal_after_fee =
                        Z.sub (lookup_z ctx.balances src) fee
                      in
                      let bal_src' =
                        if Z.leb amount bal_after_fee
                        then Z.sub bal_after_fee amount
                        else bal_after_fee
                      in
                      let bal_dst' =
                        if Z.leb amount bal_after_fee
                        then Z.add (lookup_z ctx.balances dst) amount
                        else lookup_z ctx.balances dst
                      in
                      let new_bal =
                        update_z (update_z ctx.balances src bal_src') dst
                          bal_dst'
                      in
                      let new_ctr =
                        update_z ctx.counters src
                          (Z.add (lookup_z ctx.counters src) ((fun p -> p) 1))
                      in
                      Some { balances = new_bal; counters = new_ctr;
                      attesting_power = ctx.attesting_power; vote_yay =
                      ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass =
                      ctx.vote_pass; allocated = ctx.allocated; delegates =
                      ctx.delegates }
| OpDelegation (src, new_delegate, fee, _, ctr, sig_ok) ->
  if (not) (in_listb src ctx.allocated)
  then None
  else if (not) sig_ok
       then None
       else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
            then None
            else if Z.ltb (lookup_z ctx.balances src) fee
                 then None
                 else let new_bal =
                        update_z ctx.balances src
                          (Z.sub (lookup_z ctx.balances src) fee)
                      in
                      let new_ctr =
                        update_z ctx.counters src
                          (Z.add (lookup_z ctx.counters src) ((fun p -> p) 1))
                      in
                      let new_del = update_z ctx.delegates src new_delegate in
                      Some { balances = new_bal; counters = new_ctr;
                      attesting_power = ctx.attesting_power; vote_yay =
                      ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass =
                      ctx.vote_pass; allocated = ctx.allocated; delegates =
                      new_del }
| OpOrigination (src, new_contract, init_balance, fee, _, ctr, sig_ok) ->
  if (not) (in_listb src ctx.allocated)
  then None
  else if (not) sig_ok
       then None
       else if (not) (Z.eqb (lookup_z ctx.counters src) ctr)
            then None
            else if Z.ltb (lookup_z ctx.balances src) fee
                 then None
                 else if in_listb new_contract ctx.allocated
                      then None
                      else let bal_after_fee =
                             Z.sub (lookup_z ctx.balances src) fee
                           in
                           let bal_src' =
                             if Z.leb init_balance bal_after_fee
                             then Z.sub bal_after_fee init_balance
                             else bal_after_fee
                           in
                           let new_alloc =
                             if Z.leb init_balance bal_after_fee
                             then new_contract :: ctx.allocated
                             else ctx.allocated
                           in
                           let bal_new_c' =
                             if Z.leb init_balance bal_after_fee
                             then init_balance
                             else 0
                           in
                           let new_bal =
                             update_z (update_z ctx.balances src bal_src')
                               new_contract bal_new_c'
                           in
                           let new_ctr =
                             update_z ctx.counters src
                               (Z.add (lookup_z ctx.counters src)
                                 ((fun p -> p) 1))
                           in
                           Some { balances = new_bal; counters = new_ctr;
                           attesting_power = ctx.attesting_power; vote_yay =
                           ctx.vote_yay; vote_nay = ctx.vote_nay; vote_pass =
                           ctx.vote_pass; allocated = new_alloc; delegates =
                           ctx.delegates }
| _ -> Some ctx

(** val validate_all :
    context -> conflict_state -> op_kind list -> conflict_state vres **)

let rec validate_all ctx cs = function
| [] -> VOk cs
| op :: rest ->
  (match validate_op ctx cs op with
   | VErr err -> VErr err
   | VOk cs' -> validate_all ctx cs' rest)

(** val apply_all : context -> op_kind list -> context option **)

let rec apply_all ctx = function
| [] -> Some ctx
| op :: rest ->
  (match apply_op ctx op with
   | Some ctx' -> apply_all ctx' rest
   | None -> None)
