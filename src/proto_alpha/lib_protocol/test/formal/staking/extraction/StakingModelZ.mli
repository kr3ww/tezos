
val fst : ('a1 * 'a2) -> 'a1

val snd : ('a1 * 'a2) -> 'a2

type comparison =
| Eq
| Lt
| Gt

module Pos :
 sig
  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add_carry : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val compare_cont :
    comparison -> Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool
 end

module Coq_Pos :
 sig
  val eq_dec : Big_int_Z.big_int -> Big_int_Z.big_int -> bool
 end

module Z :
 sig
  val double : Big_int_Z.big_int -> Big_int_Z.big_int

  val succ_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pos_sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val opp : Big_int_Z.big_int -> Big_int_Z.big_int

  val sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val leb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val ltb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val max : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val min : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pos_div_eucl :
    Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int * Big_int_Z.big_int

  val div_eucl :
    Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int * Big_int_Z.big_int

  val div : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val zero : Big_int_Z.big_int

  val geb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val eq_dec : Big_int_Z.big_int -> Big_int_Z.big_int -> bool
 end

val list_eq_dec : ('a1 -> 'a1 -> bool) -> 'a1 list -> 'a1 list -> bool



type address = Big_int_Z.big_int list

val address_eqb : address -> address -> bool

type staker_map = (address * Big_int_Z.big_int) list

val staker_lookup : address -> staker_map -> Big_int_Z.big_int

val staker_update : address -> Big_int_Z.big_int -> staker_map -> staker_map

val list_contains : address -> address list -> bool

val list_add : address -> address list -> address list

val list_remove : address -> address list -> address list

val ceil_div : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

type cycle_map = (Big_int_Z.big_int * Big_int_Z.big_int) list

val cmap_get : Big_int_Z.big_int -> cycle_map -> Big_int_Z.big_int

val cmap_set :
  Big_int_Z.big_int -> Big_int_Z.big_int -> cycle_map -> cycle_map

type cmap_pair =
  (Big_int_Z.big_int * (Big_int_Z.big_int * Big_int_Z.big_int)) list

val cmap_pair_get :
  Big_int_Z.big_int -> cmap_pair -> Big_int_Z.big_int * Big_int_Z.big_int

val cmap_pair_set :
  Big_int_Z.big_int -> (Big_int_Z.big_int * Big_int_Z.big_int) -> cmap_pair
  -> cmap_pair

type unstake_req = { ureq_staker : address; ureq_cycle : Big_int_Z.big_int;
                     ureq_tez : Big_int_Z.big_int }

type misbehaviour =
| Double_baking
| Double_attestation of Big_int_Z.big_int
| Double_preattestation of Big_int_Z.big_int

type mb_kind =
| DK_double_baking
| DK_double_attestation
| DK_double_preattestation

val mb_kind_of : misbehaviour -> mb_kind

val mb_kind_eqb : mb_kind -> mb_kind -> bool

val already_denounced :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> mb_kind ->
  (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * mb_kind)
  list -> bool

type staking_state = { stk_staked_frozen : Big_int_Z.big_int;
                       stk_total_shares : Big_int_Z.big_int;
                       stk_self_stake : Big_int_Z.big_int;
                       stk_delegated : Big_int_Z.big_int;
                       stk_min_delegated_in_cycle : Big_int_Z.big_int;
                       stk_snap_min : Big_int_Z.big_int;
                       stk_ledger : staker_map; stk_queue : unstake_req list;
                       stk_unstaked_frz : cycle_map;
                       stk_initial_frz : cycle_map; stk_forbidden : bool;
                       stk_pending : (Big_int_Z.big_int * (Big_int_Z.big_int * bool))
                                     list;
                       stk_slash_hist : cycle_map;
                       stk_last_activity : Big_int_Z.big_int;
                       stk_deactivated : bool;
                       stk_delegated_set : address list;
                       stk_already_denounced : (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * mb_kind)
                                               list }

val initial_staking_state : staking_state

val allowed_ext :
  Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state -> Big_int_Z.big_int

val do_mint :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val do_redeem :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val snap_value :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> staking_state -> Big_int_Z.big_int * Big_int_Z.big_int

val do_slash_pct :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> misbehaviour
  -> Big_int_Z.big_int

val do_eff_pct :
  staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

val do_slash_split :
  Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state ->
  Big_int_Z.big_int -> Big_int_Z.big_int * Big_int_Z.big_int

val apply_slash_amounts :
  staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state

val sum_deductions :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> cycle_map ->
  Big_int_Z.big_int

val do_payout :
  Big_int_Z.big_int -> staking_state -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int

val do_reward_split :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) -> staking_state ->
  Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int

val apply_reward :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) -> staking_state ->
  Big_int_Z.big_int -> staking_state

val apply_one_pending :
  Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state ->
  (Big_int_Z.big_int * (Big_int_Z.big_int * bool)) -> staking_state

val do_stake :
  Big_int_Z.big_int -> address -> address -> Big_int_Z.big_int ->
  staking_state -> staking_state option

val shares_of_tez :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val do_request_unstake :
  address -> address -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  staking_state -> staking_state option

val do_reward :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) -> Big_int_Z.big_int ->
  staking_state -> staking_state option

val tick_baker_cycle_end :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> staking_state -> staking_state option

val do_denounce :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> misbehaviour -> bool -> Big_int_Z.big_int ->
  staking_state -> staking_state option

val do_reactivate : Big_int_Z.big_int -> staking_state -> staking_state option

val queue_find :
  address -> Big_int_Z.big_int -> unstake_req list -> unstake_req option

val queue_remove_one :
  address -> Big_int_Z.big_int -> unstake_req list -> unstake_req list

val do_finalize :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> staking_state -> staking_state
  option

val do_change_delegate :
  address -> Big_int_Z.big_int -> staking_state -> staking_state option

val do_set_delegate :
  address -> address -> staking_state -> staking_state option

type consensus_history = (Big_int_Z.big_int * address) list

type network_state = { bakers : (address * staking_state) list;
                       current_cycle : Big_int_Z.big_int;
                       net_selection : (address * cmap_pair) list;
                       net_consensus : (address * consensus_history) list }

val bakers : network_state -> (address * staking_state) list

val current_cycle : network_state -> Big_int_Z.big_int

val net_selection : network_state -> (address * cmap_pair) list

val initial_network_state : network_state

val net_lookup_bakers :
  address -> (address * staking_state) list -> staking_state

val net_lookup : address -> network_state -> staking_state

val net_update_bakers :
  address -> staking_state -> (address * staking_state) list ->
  (address * staking_state) list

val net_update : address -> staking_state -> network_state -> network_state

val net_sel_lookup_entries :
  address -> (address * cmap_pair) list -> cmap_pair

val net_sel_lookup : address -> network_state -> cmap_pair

val net_sel_update_entries :
  address -> cmap_pair -> (address * cmap_pair) list -> (address * cmap_pair)
  list

val net_sel_set :
  address -> Big_int_Z.big_int -> (Big_int_Z.big_int * Big_int_Z.big_int) ->
  network_state -> network_state

val do_stake_net :
  Big_int_Z.big_int -> address -> address -> Big_int_Z.big_int ->
  network_state -> network_state option

val do_request_unstake_net :
  address -> address -> Big_int_Z.big_int -> network_state -> network_state
  option

val do_attesting_reward_net :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
  Big_int_Z.big_int -> network_state -> network_state option

val do_reward_net :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
  Big_int_Z.big_int -> network_state -> network_state option

val do_denounce_net :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> address -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> misbehaviour -> address -> network_state ->
  network_state option

val do_finalize_net :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> address ->
  address -> Big_int_Z.big_int -> network_state -> network_state option

val do_change_delegate_net :
  address -> address -> network_state -> network_state option

val do_set_delegate_net :
  address -> address -> network_state -> network_state option

val do_reactivate_net : address -> network_state -> network_state option

val sum_rights_entries :
  ((address * Big_int_Z.big_int) * address) list -> Big_int_Z.big_int

val do_denounce_batch_baker :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  ((address * Big_int_Z.big_int) * address) list -> network_state ->
  network_state option

val do_denounce_batch_net :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> ((address * Big_int_Z.big_int) * address) list ->
  network_state -> network_state option

val consensus_lookup_entries :
  address -> (address * consensus_history) list -> consensus_history

val consensus_update_entries :
  address -> consensus_history -> (address * consensus_history) list ->
  (address * consensus_history) list

val consensus_at_or_before_aux :
  Big_int_Z.big_int -> consensus_history -> Big_int_Z.big_int -> address ->
  address

val consensus_at_or_before :
  Big_int_Z.big_int -> consensus_history -> address -> address

val historical_consensus_pkh :
  address -> Big_int_Z.big_int -> network_state -> address

val do_register_consensus_update_net :
  Big_int_Z.big_int -> address -> address -> network_state -> network_state
  option

val tick_all_bakers_with_sel :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> (address * staking_state) list ->
  (address * cmap_pair) list -> ((address * staking_state)
  list * (address * cmap_pair) list) option

val do_global_tick :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  network_state -> network_state option

type issuance_weights = { iw_base_total_issued_per_minute : Big_int_Z.big_int;
                          iw_baking_reward_fixed_portion_weight : Big_int_Z.big_int;
                          iw_baking_reward_bonus_weight : Big_int_Z.big_int;
                          iw_attesting_reward_weight : Big_int_Z.big_int;
                          iw_other_weights_sum : Big_int_Z.big_int }

val sum_weights : issuance_weights -> Big_int_Z.big_int

val tez_from_weights :
  issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

val per_block_fixed_reward :
  issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int

val per_block_bonus_reward :
  issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val per_block_proposer_reward :
  issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val per_block_baker_reward :
  issuance_weights -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Big_int_Z.big_int

val baker_total_frozen : staking_state -> Big_int_Z.big_int

val baker_staking_weight : staking_state -> Big_int_Z.big_int

val has_minimal_frozen_stake_b : staking_state -> Big_int_Z.big_int -> bool

val has_minimal_stake_to_participate_b :
  staking_state -> Big_int_Z.big_int -> bool

val eligible_baker :
  staking_state -> Big_int_Z.big_int -> Big_int_Z.big_int -> bool

val snap_baker_weight :
  (address * cmap_pair) list -> address -> Big_int_Z.big_int ->
  Big_int_Z.big_int

val stake_distribution_bakers_at :
  (address * cmap_pair) list -> (address * staking_state) list ->
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  (address * Big_int_Z.big_int) list

val stake_distribution :
  network_state -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> (address * Big_int_Z.big_int) list

val cumulative_cdf_aux :
  (address * Big_int_Z.big_int) list -> Big_int_Z.big_int ->
  (address * Big_int_Z.big_int) list

val cumulative_cdf :
  (address * Big_int_Z.big_int) list -> (address * Big_int_Z.big_int) list

val baking_rights_sample_aux :
  (address * Big_int_Z.big_int) list -> Big_int_Z.big_int -> address option

val baking_rights_sample :
  (address * Big_int_Z.big_int) list -> Big_int_Z.big_int -> address option
