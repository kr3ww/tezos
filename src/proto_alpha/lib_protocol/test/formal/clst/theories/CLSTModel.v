(** CLSTModel — Executable model of the Canonical LST (sTEZ) contract.

    Builds on the abstract CLSTSpec: imports shared ledger helpers and the
    rate-helper functions (mint_tokens, token_to_tez, slash_bucket,
    slash_frozen).

    Concrete state adds [cs_staking] (the backing-tez pool L_t) so that
    deposit/redeem are exchange-rate–aware:

      T1 Deposit  : mints [mint_tokens L S delta] tokens for [delta] tez;
                    L += delta, S += mint_tokens L S delta.
      T2 Reward   : L += reward (S unchanged, exchange rate rises).
      T3 Redeem   : burns [u] tokens; freezes [token_to_tez L S u] tez;
                    L -= token_to_tez L S u, S -= u.
      T4 Finalize : frozen[cycle] matures into finalizable (L,S unchanged).
      T5 Slash    : L -= penalty; frozen buckets scaled proportionally.
      FA2.1 Xfer  : token ledger shifts; L, S unchanged.

    [wf_state] has 8 conditions; the new ones are:
      C7: 0 ≤ cs_staking
      C8: zero-supply floor: cs_supply = 0 → cs_staking = 0
*)

From Stdlib Require Import ZArith List Bool Lia.
Require Import CLSTSpec.CLSTSpec.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Concrete CLST state (the executable model)
   ========================================================================= *)

(** The CLST token state, now including the staking pool [cs_staking]. *)
Record clst_state := {
  cs_ledger      : ledger;   (** per-address sTEZ token balances  *)
  cs_supply      : Z;        (** S_t: total sTEZ token supply     *)
  cs_staking     : Z;        (** L_t: tez backing the sTEZ tokens *)
  cs_frozen      : ledger;   (** cycle → frozen tez               *)
  cs_finalizable : Z;        (** E_t: available for withdrawal    *)
}.

(* =========================================================================
   Well-formedness
   ========================================================================= *)

(** 7-condition well-formedness predicate.
    C1–C6 are the original invariants from CLSTTypes.
    C7 is new: staking non-negativity. *)
Definition wf_state (s : clst_state) : Prop :=
  NoDup (map fst s.(cs_ledger)) /\            (* C1: unique token keys *)
  nonneg_ledger s.(cs_ledger) /\              (* C2: non-negative balances *)
  NoDup (map fst s.(cs_frozen)) /\            (* C3: unique frozen keys *)
  nonneg_ledger s.(cs_frozen) /\              (* C4: non-negative frozen *)
  0 <= s.(cs_finalizable) /\                  (* C5: non-negative finalizable *)
  ledger_sum s.(cs_ledger) = s.(cs_supply) /\ (* C6: supply conservation *)
  0 <= s.(cs_staking).                        (* C7: non-negative staking *)

(* =========================================================================
   Transitions
   ========================================================================= *)

(** T1 Deposit: staker sends [delta] tez; receives [mint_tokens L S delta] sTEZ.
    Both the staking pool (L) and the token supply (S) grow. *)
Definition do_deposit (s : clst_state) (addr : address) (delta : Z)
    : option clst_state :=
  if delta <? 0 then None
  else
    let L := s.(cs_staking) in
    let S := s.(cs_supply) in
    let u := mint_tokens L S delta in
    let old_bal := ledger_get s.(cs_ledger) addr in
    Some {|
      cs_ledger      := ledger_set s.(cs_ledger) addr (old_bal + u);
      cs_supply      := S + u;
      cs_staking     := L + delta;
      cs_frozen      := s.(cs_frozen);
      cs_finalizable := s.(cs_finalizable);
    |}.

(** T2 Reward: staking pool grows; token supply and ledger unchanged.
    Exchange rate R = L/S rises. *)
Definition do_reward (s : clst_state) (reward : Z) : option clst_state :=
  if reward <? 0 then None
  else Some {|
    cs_ledger      := s.(cs_ledger);
    cs_supply      := s.(cs_supply);
    cs_staking     := s.(cs_staking) + reward;
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}.

(** T3 Redeem: burn [u] sTEZ; freeze [v = token_to_tez L S u] tez.
    Requires: u ≤ ledger[addr].
    Both L and S shrink; frozen[cycle] grows by v. *)
Definition do_redeem (s : clst_state) (addr : address) (u : Z) (cycle : Z)
    : option clst_state :=
  if u <? 0 then None
  else
    let bal := ledger_get s.(cs_ledger) addr in
    if bal <? u then None
    else
      let L := s.(cs_staking) in
      let S := s.(cs_supply) in
      let v := token_to_tez L S u in
      let old_frozen := ledger_get s.(cs_frozen) cycle in
      Some {|
        cs_ledger      := ledger_set s.(cs_ledger) addr (bal - u);
        cs_supply      := S - u;
        cs_staking     := L - v;
        cs_frozen      := ledger_set s.(cs_frozen) cycle (old_frozen + v);
        cs_finalizable := s.(cs_finalizable);
      |}.

(** FA2.1 Transfer: shift [amount] sTEZ from [from_] to [to_].
    Requires: ledger[from_] >= amount.
    L, S, frozen, finalizable are all unchanged. *)
Definition do_transfer (s : clst_state) (from_ to_ : address) (amount : Z)
    : option clst_state :=
  if amount <? 0 then None
  else
    let from_bal := ledger_get s.(cs_ledger) from_ in
    if from_bal <? amount then None
    else
      let l1     := ledger_set s.(cs_ledger) from_ (from_bal - amount) in
      let to_bal := ledger_get l1 to_ in
      Some {|
        cs_ledger      := ledger_set l1 to_ (to_bal + amount);
        cs_supply      := s.(cs_supply);
        cs_staking     := s.(cs_staking);
        cs_frozen      := s.(cs_frozen);
        cs_finalizable := s.(cs_finalizable);
      |}.

(** T4 Finalize: move frozen[cycle] into finalizable.
    L, S, token ledger are unchanged. *)
Definition do_finalize (s : clst_state) (cycle : Z) : clst_state :=
  let frozen_k := ledger_get s.(cs_frozen) cycle in
  {|
    cs_ledger      := s.(cs_ledger);
    cs_supply      := s.(cs_supply);
    cs_staking     := s.(cs_staking);
    cs_frozen      := ledger_set s.(cs_frozen) cycle 0;
    cs_finalizable := s.(cs_finalizable) + frozen_k;
  |}.

(** T5 Slash: staking pool shrinks by [penalty]; frozen buckets are
    proportionally reduced by the same fraction (§2.6 adaptive slashing). *)
Definition do_slash (s : clst_state) (penalty : Z) : option clst_state :=
  if penalty <? 0 then None
  else if s.(cs_staking) <? penalty then None
  else Some {|
    cs_ledger      := s.(cs_ledger);
    cs_supply      := s.(cs_supply);
    cs_staking     := s.(cs_staking) - penalty;
    cs_frozen      := slash_frozen s.(cs_frozen) s.(cs_staking) penalty;
    cs_finalizable := s.(cs_finalizable);
  |}.

(* =========================================================================
   Initial state
   ========================================================================= *)

Definition empty_clst : clst_state :=
  {| cs_ledger      := [];
     cs_supply      := 0;
     cs_staking     := 0;
     cs_frozen      := [];
     cs_finalizable := 0;
  |}.

Lemma wf_empty_clst : wf_state empty_clst.
Proof.
  unfold wf_state, empty_clst; simpl.
  refine (conj _ (conj _ (conj _ (conj _ (conj _ (conj _ _)))))).
  - constructor.
  - intros k v Hin. inversion Hin.
  - constructor.
  - intros k v Hin. inversion Hin.
  - lia.
  - reflexivity.
  - lia.
Qed.
