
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

  val add : int -> int -> int

  val opp : int -> int

  val sub : int -> int -> int

  val compare : int -> int -> comparison

  val ltb : int -> int -> bool

  val eqb : int -> int -> bool
 end

val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1

type minter =
| Invoice
| Bootstrap
| Initial_commitments
| Revelation_rewards
| Attesting_rewards
| Baking_rewards
| Baking_bonuses
| Dal_attesting_rewards
| Minted
| Liquidity_baking_subsidies
| Sc_rollup_refutation_rewards

type burner =
| Storage_fees
| Double_signing_punishments
| Lost_attesting_rewards
| Lost_dal_attesting_rewards
| Sc_rollup_refutation_punishments
| Burned

type 'c giver =
| From_minter of minter
| From_container of 'c

type 'c receiver =
| To_burner of burner
| To_container of 'c

val is_from_minter : 'a1 giver -> bool

val is_to_burner : 'a1 receiver -> bool

type 'c ledger = 'c -> int

type 'c token_state = { ts_supply : int; ts_ledger : 'c ledger }

val ledger_credit :
  ('a1 -> 'a1 -> bool) -> 'a1 ledger -> 'a1 -> int -> 'a1 ledger

val ledger_debit :
  ('a1 -> 'a1 -> bool) -> 'a1 ledger -> 'a1 -> int -> 'a1 ledger

val spend :
  ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 giver -> int -> 'a1
  token_state option

val credit :
  ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 receiver -> int -> 'a1
  token_state option

val transfer :
  ('a1 -> 'a1 -> bool) -> 'a1 token_state -> 'a1 giver -> 'a1 receiver -> int
  -> 'a1 token_state option

val spend_all :
  ('a1 -> 'a1 -> bool) -> 'a1 token_state -> ('a1 giver * int) list -> ('a1
  token_state * int) option

val transfer_n :
  ('a1 -> 'a1 -> bool) -> 'a1 token_state -> ('a1 giver * int) list -> 'a1
  receiver -> 'a1 token_state option

val supply_delta : 'a1 giver -> 'a1 receiver -> int -> int

val minted_contrib : ('a1 giver * int) -> int

val amount_contrib : ('a1 giver * int) -> int

val sum_minted : ('a1 giver * int) list -> int

val sum_amounts : ('a1 giver * int) list -> int

type container_tag =
| CT_Contract
| CT_Collected_commitments
| CT_Frozen_deposits
| CT_Unstaked_frozen_deposits
| CT_CLST_deposits
| CT_CLST_redeemed_frozen_deposits
| CT_Block_fees
| CT_Frozen_bonds

val container_tag_eq_dec : container_tag -> container_tag -> bool

val ct_spend :
  (container_tag -> container_tag -> bool) -> container_tag token_state ->
  container_tag giver -> int -> container_tag token_state option

val ct_credit :
  (container_tag -> container_tag -> bool) -> container_tag token_state ->
  container_tag receiver -> int -> container_tag token_state option

val ct_transfer :
  (container_tag -> container_tag -> bool) -> container_tag token_state ->
  container_tag giver -> container_tag receiver -> int -> container_tag
  token_state option

val ct_transfer_n :
  container_tag token_state -> (container_tag giver * int) list ->
  container_tag receiver -> container_tag token_state option

type ct_state = container_tag token_state

type ct_giver = container_tag giver

type ct_receiver = container_tag receiver
