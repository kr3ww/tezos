(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Phantom-typed facade over the Zarith-extracted [StakingModelZ].

    The Rocq spec is extracted to Zarith ([Big_int_Z.big_int]) so that slash
    arithmetic does not silently overflow OCaml's 63-bit int (differential
    finding 2026-04-20: [a_tot * self_stake] overflowed at ~15B mutez).

    This facade exposes the model through **phantom types** ([Mutez.t],
    [Shares.t], [Cycle.t], [Pct.t]) that are representationally [int] but
    distinct at the type level.  Motivation: differential finding 2026-04-21
    session 6 was a silent double-conversion bug where a value in shares
    was passed where tez was expected — caught only indirectly through
    projection drift.  With phantom types, the OCaml compiler rejects such
    argument-order mistakes at compile time.

    Stage A+C (2026-04-30): the [stk_cycle] field is gone from
    [staking_state]; the network's current cycle now lives on the new
    [network_state] record.  Every transition that used to read [stk_cycle]
    now takes a [Cycle.t] parameter explicitly.  [do_tick_cycle] is renamed
    to [tick_baker_cycle_end] and the per-baker [do_tick_cycle_net] is
    replaced by the network-level [do_global_tick].

    Consumers build values via [Mutez.of_int] / [Shares.of_int] / etc. at
    the protocol boundary (where raw ints come from [Tez.to_mutez],
    [QCheck.int_range], config constants) and use the in-module arithmetic
    within the model's domain. *)

(* ========================================================================= *)
(*  Phantom-typed domain values                                              *)
(* ========================================================================= *)

module Mutez : sig
  type t = private int

  val of_int : int -> t

  val to_int : t -> int

  val zero : t

  val ( + ) : t -> t -> t

  val ( - ) : t -> t -> t

  val ( < ) : t -> t -> bool

  val ( <= ) : t -> t -> bool

  val ( > ) : t -> t -> bool

  val ( >= ) : t -> t -> bool

  val ( = ) : t -> t -> bool

  val compare : t -> t -> int

  val min : t -> t -> t

  val max : t -> t -> t

  val pp : Format.formatter -> t -> unit
end = struct
  type t = int

  let of_int x = x

  let to_int x = x

  let zero = 0

  let ( + ) = Stdlib.( + )

  let ( - ) = Stdlib.( - )

  let ( < ) = Stdlib.( < )

  let ( <= ) = Stdlib.( <= )

  let ( > ) = Stdlib.( > )

  let ( >= ) = Stdlib.( >= )

  let ( = ) = Stdlib.( = )

  let compare = Stdlib.compare

  let min = Stdlib.min

  let max = Stdlib.max

  let pp fmt x = Format.pp_print_int fmt x
end

module Shares : sig
  type t = private int

  val of_int : int -> t

  val to_int : t -> int

  val zero : t

  val ( + ) : t -> t -> t

  val ( - ) : t -> t -> t

  val ( < ) : t -> t -> bool

  val ( <= ) : t -> t -> bool

  val ( > ) : t -> t -> bool

  val ( >= ) : t -> t -> bool

  val ( = ) : t -> t -> bool

  val min : t -> t -> t

  val pp : Format.formatter -> t -> unit
end = struct
  type t = int

  let of_int x = x

  let to_int x = x

  let zero = 0

  let ( + ) = Stdlib.( + )

  let ( - ) = Stdlib.( - )

  let ( < ) = Stdlib.( < )

  let ( <= ) = Stdlib.( <= )

  let ( > ) = Stdlib.( > )

  let ( >= ) = Stdlib.( >= )

  let ( = ) = Stdlib.( = )

  let min = Stdlib.min

  let pp fmt x = Format.pp_print_int fmt x
end

module Cycle : sig
  type t = private int

  val of_int : int -> t

  val to_int : t -> int

  val zero : t

  val succ : t -> t

  (** advance by n cycles *)
  val add_int : t -> int -> t

  val sub_int : t -> int -> t

  val ( < ) : t -> t -> bool

  val ( <= ) : t -> t -> bool

  val ( > ) : t -> t -> bool

  val ( >= ) : t -> t -> bool

  val ( = ) : t -> t -> bool

  val compare : t -> t -> int

  val pp : Format.formatter -> t -> unit
end = struct
  type t = int

  let of_int x = x

  let to_int x = x

  let zero = 0

  let succ x = x + 1

  let add_int x n = x + n

  let sub_int x n = x - n

  let ( < ) = Stdlib.( < )

  let ( <= ) = Stdlib.( <= )

  let ( > ) = Stdlib.( > )

  let ( >= ) = Stdlib.( >= )

  let ( = ) = Stdlib.( = )

  let compare = Stdlib.compare

  let pp fmt x = Format.pp_print_int fmt x
end

module Pct : sig
  type t = private int

  val of_int : int -> t

  val to_int : t -> int

  val zero : t

  val ( + ) : t -> t -> t

  val ( <= ) : t -> t -> bool

  val ( < ) : t -> t -> bool

  val ( > ) : t -> t -> bool

  val ( >= ) : t -> t -> bool

  val ( = ) : t -> t -> bool

  val pp : Format.formatter -> t -> unit
end = struct
  type t = int

  let of_int x = x

  let to_int x = x

  let zero = 0

  let ( + ) = Stdlib.( + )

  let ( <= ) = Stdlib.( <= )

  let ( < ) = Stdlib.( < )

  let ( > ) = Stdlib.( > )

  let ( >= ) = Stdlib.( >= )

  let ( = ) = Stdlib.( = )

  let pp fmt x = Format.pp_print_int fmt x
end

(* ========================================================================= *)
(*  Underlying Zarith-extracted module + conversion helpers                  *)
(* ========================================================================= *)

module Z_in = StakingModelZ

let z_int = Big_int_Z.big_int_of_int

let z_mutez (x : Mutez.t) = z_int (Mutez.to_int x)

let z_shares (x : Shares.t) = z_int (Shares.to_int x)

let z_cycle (x : Cycle.t) = z_int (Cycle.to_int x)

let z_pct (x : Pct.t) = z_int (Pct.to_int x)

(** Narrow a Zarith big_int to OCaml int; raises if outside [min_int, max_int]. *)
let big_to_int (x : Big_int_Z.big_int) : int =
  let fits =
    Big_int_Z.le_big_int x (Big_int_Z.big_int_of_int max_int)
    && Big_int_Z.ge_big_int x (Big_int_Z.big_int_of_int min_int)
  in
  if fits then Big_int_Z.int_of_big_int x
  else
    Printf.ksprintf
      failwith
      "StakingModel: model value %s outside OCaml int range"
      (Big_int_Z.string_of_big_int x)

let i_mutez x = Mutez.of_int (big_to_int x)

let i_shares x = Shares.of_int (big_to_int x)

let i_cycle x = Cycle.of_int (big_to_int x)

let i_pct x = Pct.of_int (big_to_int x)

let az = List.map z_int (* address = int list, untyped *)

let ai = List.map big_to_int

(* ========================================================================= *)
(*  Re-exported types with phantom tags                                      *)
(* ========================================================================= *)

type address = int list

type staker_map = (address * Shares.t) list

type cycle_tez_map = (Cycle.t * Mutez.t) list

(* Stage B (2026-05-01): per-cycle (frozen, weighted_delegated) snapshot
   pair, lifted from a per-baker field to a network-level [net_selection]
   field on [network_state] (see below).  Mirrors proto's
   [stake_distribution_for_current_cycle] storage. *)
type cycle_tez_pair_map = (Cycle.t * (Mutez.t * Mutez.t)) list

type cycle_pct_map = (Cycle.t * Pct.t) list

type unstake_req = {
  ureq_staker : address;
  ureq_cycle : Cycle.t;
  ureq_tez : Mutez.t;
}

(** Misbehaviour kinds.  F-09 cosmetic-axis closure (lens-1 second-pass
    top-5, 2026-05-08): added [Double_preattestation of int] mirroring
    proto's [Misbehaviour_repr.kind] (3 constructors).  Spec uses the
    same quadratic formula as [Double_attestation] for both axes — this
    matches proto's [Slash_percentage.get] which dispatches both
    [Double_attesting | Double_preattesting] through
    [for_double_attestation].  DAL fraud is OUT OF SCOPE for this type
    (proto's DAL denunciation is on a separate axis with reward-forfeit
    semantics, not frozen slash); deferred to the DAL formal project
    (F-09 DAL axis + F-46). *)
type misbehaviour =
  | Double_baking
  | Double_attestation of int
  | Double_preattestation of int

(** F-10 closure (gate fix-before-step-2, 2026-05-08): tag-only kind
    type used as a key component of [stk_already_denounced]. *)
type mb_kind =
  | DK_double_baking
  | DK_double_attestation
  | DK_double_preattestation

(* Stage A+C (2026-04-30): [stk_cycle] field removed.  Cycle now lives on
   [network_state] (see below).  Every transition that previously read
   [stk_cycle] takes a [Cycle.t] parameter explicitly. *)
type staking_state = {
  stk_staked_frozen : Mutez.t;
  stk_total_shares : Shares.t;
  stk_self_stake : Mutez.t;
      (* Finding 7l (2026-05-06, session 58): [stk_baker_edge] field
         retired and merged into [stk_self_stake]; mirrors proto's
         [stake_storage.ml::add_frozen_stake_only_call_from_token]
         which routes both [Frozen_staker_repr.Baker] and
         [Frozen_staker_repr.Baker_edge] to [own_frozen]. *)
  stk_delegated : Mutez.t;
  stk_min_delegated_in_cycle : Mutez.t;
      (* Finding 7d (2026-05-04): live running min of [stk_delegated]
         within the CURRENT cycle.  Reset to current [stk_delegated] at
         every [tick_baker_cycle_end]. *)
  stk_snap_min : Mutez.t;
      (* Option B + stk_snap_min (2026-05-04): archived cycle-end min,
         captured from [stk_min_delegated_in_cycle] at the END of
         [tick_baker_cycle_end] BEFORE the reset for the next cycle.
         Mirrors proto's frozen [Full_staking_balance_repr.
         min_delegated_in_cycle] for the just-ended cycle.  Read by
         [snap_value] (divided by W) so the selection snap matches
         proto's [stake_for_cycle / apply_limits] exactly. *)
  stk_ledger : staker_map;
  stk_queue : unstake_req list;
  stk_unstaked_frz : cycle_tez_map;
  stk_initial_frz : cycle_tez_map;
  stk_forbidden : bool;
  stk_pending : (Cycle.t * (Pct.t * bool)) list;
  (** Pending denunciations: triples [(misbehaviour_cycle, (slash_pct,
      is_self_denounce))].  The [is_self_denounce] flag closes
      Finding F-12 (lens-1 top-5, 2026-05-08): true iff the address
      that proto's [punish_double_signing] credits with the [1/(G+2)]
      slash reward equals the misbehaving baker.  When true,
      [apply_one_pending] reduces the net frozen deduction to
      burn-only. *)
  stk_slash_hist : cycle_pct_map;
  stk_last_activity : Cycle.t;
  stk_deactivated : bool;
  stk_delegated_set : address list;
      (* Finding 6 + A.3 multi-staker, 2026-04-22 *)
      (* Stage B (2026-05-01): the per-baker [stk_active_stake_snap] field has
     been lifted to a network-level [net_selection] field on
     [network_state] (see below).  Per-baker snapshots are written
     atomically by [do_global_tick]. *)
  stk_already_denounced : (Cycle.t * int * int * mb_kind) list;
      (** F-10 closure (gate fix-before-step-2, 2026-05-08):
          per-(cycle, level, round, kind) record of already-applied
          denunciations.  Mirrors proto's [Storage.Already_denounced]
          keyed by [(cycle, (level, round), delegate)] with a 3-bool
          per-kind record.  Set semantics (presence = denounced). *)
}

(* ========================================================================= *)
(*  Conversions between the typed facade and the Zarith extraction           *)
(* ========================================================================= *)

let ctm_out (cm : Z_in.cycle_map) : cycle_tez_map =
  List.map (fun (c, v) -> (i_cycle c, i_mutez v)) cm

let ctm_in (cm : cycle_tez_map) : Z_in.cycle_map =
  List.map (fun (c, v) -> (z_cycle c, z_mutez v)) cm

let cpm_out (cm : Z_in.cycle_map) : cycle_pct_map =
  List.map (fun (c, v) -> (i_cycle c, i_pct v)) cm

let cpm_in (cm : cycle_pct_map) : Z_in.cycle_map =
  List.map (fun (c, v) -> (z_cycle c, z_pct v)) cm

let sm_out (sm : Z_in.staker_map) : staker_map =
  List.map (fun (a, b) -> (ai a, i_shares b)) sm

let sm_in (sm : staker_map) : Z_in.staker_map =
  List.map (fun (a, b) -> (az a, z_shares b)) sm

let req_out (r : Z_in.unstake_req) : unstake_req =
  {
    ureq_staker = ai r.Z_in.ureq_staker;
    ureq_cycle = i_cycle r.Z_in.ureq_cycle;
    ureq_tez = i_mutez r.Z_in.ureq_tez;
  }

let req_in (r : unstake_req) : Z_in.unstake_req =
  {
    Z_in.ureq_staker = az r.ureq_staker;
    ureq_cycle = z_cycle r.ureq_cycle;
    ureq_tez = z_mutez r.ureq_tez;
  }

(* F-10 closure mb_kind helpers (must precede state_in / state_out). *)
let mb_kind_in_pre = function
  | DK_double_baking -> Z_in.DK_double_baking
  | DK_double_attestation -> Z_in.DK_double_attestation
  | DK_double_preattestation -> Z_in.DK_double_preattestation

let mb_kind_out_pre = function
  | Z_in.DK_double_baking -> DK_double_baking
  | Z_in.DK_double_attestation -> DK_double_attestation
  | Z_in.DK_double_preattestation -> DK_double_preattestation

let state_out (s : Z_in.staking_state) : staking_state =
  {
    stk_staked_frozen = i_mutez s.Z_in.stk_staked_frozen;
    stk_total_shares = i_shares s.Z_in.stk_total_shares;
    stk_self_stake = i_mutez s.Z_in.stk_self_stake;
    stk_delegated = i_mutez s.Z_in.stk_delegated;
    stk_min_delegated_in_cycle = i_mutez s.Z_in.stk_min_delegated_in_cycle;
    stk_snap_min = i_mutez s.Z_in.stk_snap_min;
    stk_ledger = sm_out s.Z_in.stk_ledger;
    stk_queue = List.map req_out s.Z_in.stk_queue;
    stk_unstaked_frz = ctm_out s.Z_in.stk_unstaked_frz;
    stk_initial_frz = ctm_out s.Z_in.stk_initial_frz;
    stk_forbidden = s.Z_in.stk_forbidden;
    stk_pending =
      List.map
        (fun (c, (p, is_self)) -> (i_cycle c, (i_pct p, is_self)))
        s.Z_in.stk_pending;
    stk_slash_hist = cpm_out s.Z_in.stk_slash_hist;
    stk_last_activity = i_cycle s.Z_in.stk_last_activity;
    stk_deactivated = s.Z_in.stk_deactivated;
    stk_delegated_set = List.map ai s.Z_in.stk_delegated_set;
    stk_already_denounced =
      List.map
        (fun (((c, l), r), k) ->
          (i_cycle c, big_to_int l, big_to_int r, mb_kind_out_pre k))
        s.Z_in.stk_already_denounced;
  }

let state_in (s : staking_state) : Z_in.staking_state =
  {
    Z_in.stk_staked_frozen = z_mutez s.stk_staked_frozen;
    stk_total_shares = z_shares s.stk_total_shares;
    stk_self_stake = z_mutez s.stk_self_stake;
    stk_delegated = z_mutez s.stk_delegated;
    stk_min_delegated_in_cycle = z_mutez s.stk_min_delegated_in_cycle;
    stk_snap_min = z_mutez s.stk_snap_min;
    stk_ledger = sm_in s.stk_ledger;
    stk_queue = List.map req_in s.stk_queue;
    stk_unstaked_frz = ctm_in s.stk_unstaked_frz;
    stk_initial_frz = ctm_in s.stk_initial_frz;
    stk_forbidden = s.stk_forbidden;
    stk_pending =
      List.map
        (fun (c, (p, is_self)) -> (z_cycle c, (z_pct p, is_self)))
        s.stk_pending;
    stk_slash_hist = cpm_in s.stk_slash_hist;
    stk_last_activity = z_cycle s.stk_last_activity;
    stk_deactivated = s.stk_deactivated;
    stk_delegated_set = List.map az s.stk_delegated_set;
    stk_already_denounced =
      List.map
        (fun (c, l, r, k) ->
          (((z_cycle c, z_int l), z_int r), mb_kind_in_pre k))
        s.stk_already_denounced;
  }

let mb_in = function
  | Double_baking -> Z_in.Double_baking
  | Double_attestation n -> Z_in.Double_attestation (z_int n)
  | Double_preattestation n -> Z_in.Double_preattestation (z_int n)
  (* F-09 cosmetic-axis closure (2026-05-08) *)

let mb_kind_in = function
  | DK_double_baking -> Z_in.DK_double_baking
  | DK_double_attestation -> Z_in.DK_double_attestation
  | DK_double_preattestation -> Z_in.DK_double_preattestation

let mb_kind_out = function
  | Z_in.DK_double_baking -> DK_double_baking
  | Z_in.DK_double_attestation -> DK_double_attestation
  | Z_in.DK_double_preattestation -> DK_double_preattestation

let already_denounced_in
    (xs : (Cycle.t * int * int * mb_kind) list) :
    (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int)
       * Z_in.mb_kind) list =
  List.map
    (fun (c, l, r, k) ->
      (((z_cycle c, z_int l), z_int r), mb_kind_in k))
    xs

let already_denounced_out
    (xs : (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int)
            * Z_in.mb_kind) list) :
    (Cycle.t * int * int * mb_kind) list =
  List.map
    (fun (((c, l), r), k) ->
      (i_cycle c, big_to_int l, big_to_int r, mb_kind_out k))
    xs

let opt_out = function Some s -> Some (state_out s) | None -> None

(* ========================================================================= *)
(*  Helper lookups                                                           *)
(* ========================================================================= *)

let staker_lookup (a : address) (sm : staker_map) : Shares.t =
  i_shares (Z_in.staker_lookup (az a) (sm_in sm))

let staker_update (a : address) (v : Shares.t) (sm : staker_map) : staker_map =
  sm_out (Z_in.staker_update (az a) (z_shares v) (sm_in sm))

let cmap_get_tez (k : Cycle.t) (cm : cycle_tez_map) : Mutez.t =
  i_mutez (Z_in.cmap_get (z_cycle k) (ctm_in cm))

let cmap_set_tez (k : Cycle.t) (v : Mutez.t) (cm : cycle_tez_map) :
    cycle_tez_map =
  ctm_out (Z_in.cmap_set (z_cycle k) (z_mutez v) (ctm_in cm))

let cmap_get_pct (k : Cycle.t) (cm : cycle_pct_map) : Pct.t =
  i_pct (Z_in.cmap_get (z_cycle k) (cpm_in cm))

let cmap_set_pct (k : Cycle.t) (v : Pct.t) (cm : cycle_pct_map) : cycle_pct_map
    =
  cpm_out (Z_in.cmap_set (z_cycle k) (z_pct v) (cpm_in cm))

let ceil_div (a : int) (b : int) : int =
  big_to_int (Z_in.ceil_div (z_int a) (z_int b))

let allowed_ext (g : int) (k : Mutez.t) (sigma : staking_state) : Mutez.t =
  i_mutez (Z_in.allowed_ext (z_int g) (z_mutez k) (state_in sigma))

(* ========================================================================= *)
(*  Pseudotoken arithmetic                                                   *)
(* ========================================================================= *)

let do_redeem (u : Shares.t) (sf : Mutez.t) (ts : Shares.t) : Mutez.t =
  i_mutez (Z_in.do_redeem (z_shares u) (z_mutez sf) (z_shares ts))

let do_mint (delta : Mutez.t) (sf : Mutez.t) (ts : Shares.t) : Shares.t =
  i_shares (Z_in.do_mint (z_mutez delta) (z_mutez sf) (z_shares ts))

let shares_of_tez (tau : Mutez.t) (sf : Mutez.t) (ts : Shares.t) : Shares.t =
  i_shares (Z_in.shares_of_tez (z_mutez tau) (z_mutez sf) (z_shares ts))

let do_slash_pct (p : Pct.t) (p_db : Pct.t) (n : int) (mb : misbehaviour) :
    Pct.t =
  i_pct (Z_in.do_slash_pct (z_pct p) (z_pct p_db) (z_int n) (mb_in mb))

(* ========================================================================= *)
(*  Initial state                                                            *)
(* ========================================================================= *)

let initial_staking_state : staking_state = state_out Z_in.initial_staking_state

(* ========================================================================= *)
(*  Per-baker transitions  (Stage A+C: cycle-aware ones thread cycle)         *)
(* ========================================================================= *)

(* Option B (2026-05-04): do_stake's spec body no longer references [W] —
   the [delta] decrement to [stk_delegated] is now raw (W-divide deferred
   to snap_value read time).  Section abstraction picks up [K] only, so
   the extracted [Z_in.do_stake] takes [k] as the leading parameter. *)
let do_stake (k : Mutez.t) (delegate : address) (caller : address)
    (delta : Mutez.t) (sigma : staking_state) =
  opt_out
    (Z_in.do_stake
       (z_mutez k)
       (az delegate)
       (az caller)
       (z_mutez delta)
       (state_in sigma))

let do_request_unstake (delegate : address) (caller : address) (tau : Mutez.t)
    (cycle : Cycle.t) (sigma : staking_state) =
  opt_out
    (Z_in.do_request_unstake
       (az delegate)
       (az caller)
       (z_mutez tau)
       (z_cycle cycle)
       (state_in sigma))

(* Stage B (2026-05-01): do_reward now takes the resolved snap pair
   directly; the cycle/RightsDelay-based cmap_pair_get lookup happens at
   the network-level wrapper (see do_reward_net below). *)
(* Option B (2026-05-04): do_reward's body (via apply_reward) no longer
   references W — to_spendable is credited raw to stk_delegated.
   Section abstraction drops W; do_reward takes (G K E) ahead of args. *)
let do_reward (g : int) (k : Mutez.t) (e : Mutez.t) (snap : Mutez.t * Mutez.t)
    (rho : Mutez.t) (sigma : staking_state) =
  let snap_f, snap_w = snap in
  opt_out
    (Z_in.do_reward
       (z_int g)
       (z_mutez k)
       (z_mutez e)
       (z_mutez snap_f, z_mutez snap_w)
       (z_mutez rho)
       (state_in sigma))

(* Stage A+C (2026-04-30): renamed from [do_tick_cycle].  No internal cycle
   bump — the network-level [do_global_tick] handles that.
   Stage B (2026-05-01): takes [snap] directly; L, W drop. *)
(* Option B (2026-05-04): tick_baker_cycle_end no longer references W
   transitively (its apply_reward call is now W-free).  Section
   abstraction shrinks accordingly. *)
let tick_baker_cycle_end (rights_delay : int) (tolerable_inactivity : int)
    (g : int) (k : Mutez.t) (e : Mutez.t) (snap : Mutez.t * Mutez.t)
    (cycle : Cycle.t) (rho : Mutez.t) (sigma : staking_state) =
  let snap_f, snap_w = snap in
  opt_out
    (Z_in.tick_baker_cycle_end
       (z_int rights_delay)
       (z_int tolerable_inactivity)
       (z_int g)
       (z_mutez k)
       (z_mutez e)
       (z_mutez snap_f, z_mutez snap_w)
       (z_cycle cycle)
       (z_mutez rho)
       (state_in sigma))

let do_reactivate (cycle : Cycle.t) (sigma : staking_state) =
  opt_out (Z_in.do_reactivate (z_cycle cycle) (state_in sigma))

(** [do_denounce ... ~is_self ...]: per-baker denunciation transition.
    Closure of Finding F-12 (lens-1 top-5, 2026-05-08): the new
    [is_self] flag indicates whether [rewarded] (proto's denunciation-
    reward beneficiary) equals the misbehaving baker.  When true,
    [apply_one_pending] reduces the net frozen deduction from full
    slash to [burn_only = floor(slash × (G+1) / (G+2))].  Production
    callers should compute [is_self] via address comparison and pass
    it through; see [do_denounce_net]. *)
let do_denounce (r : int) (p : Pct.t) (p_db : Pct.t) (n : int) (m : Cycle.t)
    ~(level : int) ~(round : int) (mb : misbehaviour) ~(is_self : bool)
    (cycle : Cycle.t) (sigma : staking_state) =
  opt_out
    (Z_in.do_denounce
       (z_int r)
       (z_pct p)
       (z_pct p_db)
       (z_int n)
       (z_cycle m)
       (z_int level)
       (z_int round)
       (mb_in mb)
       is_self
       (z_cycle cycle)
       (state_in sigma))

let do_finalize (d : int) (r : int) (sp : Pct.t) (staker : address)
    (c : Cycle.t) (cycle : Cycle.t) (sigma : staking_state) =
  opt_out
    (Z_in.do_finalize
       (z_int d)
       (z_int r)
       (z_pct sp)
       (az staker)
       (z_cycle c)
       (z_cycle cycle)
       (state_in sigma))

let do_change_delegate (caller : address) (cycle : Cycle.t)
    (sigma : staking_state) =
  opt_out (Z_in.do_change_delegate (az caller) (z_cycle cycle) (state_in sigma))

let do_set_delegate (delegate : address) (caller : address)
    (sigma : staking_state) =
  opt_out (Z_in.do_set_delegate (az delegate) (az caller) (state_in sigma))

(** [apply_one_pending g k sigma (m, (p, is_self))]: per-baker slash
    application of a single pending denunciation entry.  Closure of
    Finding F-12 (lens-1 top-5, 2026-05-08): the [is_self] flag in
    the triple toggles [apply_one_pending]'s deduction from full
    slash to burn-only [= floor(slash × (G+1)/(G+2))]. *)
let apply_one_pending (g : int) (k : Mutez.t) (sigma : staking_state)
    (mp : Cycle.t * (Pct.t * bool)) =
  let m, (p, is_self) = mp in
  state_out
    (Z_in.apply_one_pending
       (z_int g)
       (z_mutez k)
       (state_in sigma)
       (z_cycle m, (z_pct p, is_self)))

(* ========================================================================= *)
(*  Multi-baker wrapper (Phase 5, session 33; Stage A+C 2026-04-30)          *)
(*                                                                           *)
(*  Stage A+C lifts [stk_cycle] from per-baker state to a single network-level *)
(*  [current_cycle].  The facade type [network_state] mirrors the new Coq     *)
(*  record [{ bakers; current_cycle }].  Per-baker transition wrappers no      *)
(*  longer take a cycle argument — they read [current_cycle n] internally.    *)
(*  The per-baker [do_tick_cycle_net] is replaced by the network-level        *)
(*  [do_global_tick rho n] that bumps [current_cycle] by 1.                   *)
(* ========================================================================= *)

(* Stage B (2026-05-01): network_state carries a [net_selection] field
   holding per-baker [cycle_tez_pair_map] entries — the lifted snap field
   from the per-baker [stk_active_stake_snap] of Phase 2v2. *)
(** F-22 + F-23 closure (lens-1 top-5, 2026-05-08): per-baker
    consensus key history map, encoding both past activations and
    future pending registrations.  An entry [(activation_cycle,
    new_pkh)] in baker [b]'s history means [new_pkh] is the active
    consensus key for [b] from [activation_cycle] onward, until the
    next entry overrides it. *)
type consensus_history = (Cycle.t * address) list

type network_state = {
  bakers : (address * staking_state) list;
  current_cycle : Cycle.t;
  net_selection : (address * cycle_tez_pair_map) list;
  net_consensus : (address * consensus_history) list;
}

let initial_network_state : network_state =
  {
    bakers = [];
    current_cycle = Cycle.zero;
    net_selection = [];
    net_consensus = [];
  }

(* Convert one baker's cmap_pair (cycle |-> (frozen, wdel)) between facade
   and Z extraction. *)
let ctpm_in (cm : cycle_tez_pair_map) =
  List.map (fun (c, (f, w)) -> (z_cycle c, (z_mutez f, z_mutez w))) cm

let ctpm_out
    (cm : (Big_int_Z.big_int * (Big_int_Z.big_int * Big_int_Z.big_int)) list) :
    cycle_tez_pair_map =
  List.map (fun (c, (f, w)) -> (i_cycle c, (i_mutez f, i_mutez w))) cm

(* F-22 + F-23 closure (2026-05-08): consensus history conversion. *)
let ch_in (h : consensus_history) : (Big_int_Z.big_int * Z_in.address) list =
  List.map (fun (c, a) -> (z_cycle c, az a)) h

let ch_out
    (h : (Big_int_Z.big_int * Z_in.address) list) : consensus_history =
  List.map (fun (c, a) -> (i_cycle c, ai a)) h

let net_state_in (n : network_state) : Z_in.network_state =
  {
    Z_in.bakers = List.map (fun (b, s) -> (az b, state_in s)) n.bakers;
    current_cycle = z_cycle n.current_cycle;
    net_selection = List.map (fun (b, m) -> (az b, ctpm_in m)) n.net_selection;
    net_consensus = List.map (fun (b, h) -> (az b, ch_in h)) n.net_consensus;
  }

let net_state_out (n : Z_in.network_state) : network_state =
  {
    bakers = List.map (fun (b, s) -> (ai b, state_out s)) n.Z_in.bakers;
    current_cycle = i_cycle n.Z_in.current_cycle;
    net_selection =
      List.map (fun (b, m) -> (ai b, ctpm_out m)) n.Z_in.net_selection;
    net_consensus =
      List.map (fun (b, h) -> (ai b, ch_out h)) n.Z_in.net_consensus;
  }

let net_opt_out = function Some n -> Some (net_state_out n) | None -> None

let net_lookup (b : address) (n : network_state) : staking_state =
  state_out (Z_in.net_lookup (az b) (net_state_in n))

let net_update (b : address) (s : staking_state) (n : network_state) :
    network_state =
  net_state_out (Z_in.net_update (az b) (state_in s) (net_state_in n))

(* Stage B (2026-05-01): network-level snap accessors. *)
let net_sel_lookup (b : address) (n : network_state) : cycle_tez_pair_map =
  ctpm_out (Z_in.net_sel_lookup (az b) (net_state_in n))

let net_sel_set (b : address) (c : Cycle.t) (v : Mutez.t * Mutez.t)
    (n : network_state) : network_state =
  let f, w = v in
  net_state_out
    (Z_in.net_sel_set
       (az b)
       (z_cycle c)
       (z_mutez f, z_mutez w)
       (net_state_in n))

let do_stake_net (k : Mutez.t) (b : address) (caller : address)
    (delta : Mutez.t) (n : network_state) =
  net_opt_out
    (Z_in.do_stake_net
       (z_mutez k)
       (az b)
       (az caller)
       (z_mutez delta)
       (net_state_in n))

let do_request_unstake_net (b : address) (caller : address) (tau : Mutez.t)
    (n : network_state) =
  net_opt_out
    (Z_in.do_request_unstake_net
       (az b)
       (az caller)
       (z_mutez tau)
       (net_state_in n))

(* Option B (2026-05-04): do_reward_net's body (via apply_reward) no longer
   references W; W drops from abstraction. *)
let do_reward_net (g : int) (k : Mutez.t) (e : Mutez.t) (b : address)
    (rho : Mutez.t) (n : network_state) =
  net_opt_out
    (Z_in.do_reward_net
       (z_int g)
       (z_mutez k)
       (z_mutez e)
       (az b)
       (z_mutez rho)
       (net_state_in n))

(** F-42 closure (lens-1 second-pass top-5, 2026-05-08): cycle-end
    attestation reward credit with participation gate.  Mirrors
    proto's [delegate_cycles::distribute_attesting_rewards]:
    credits the reward iff the baker proposed at least one block
    in the cycle that just ended (= [stk_last_activity = current_cycle
    - 1] under the F-44 proposer-bump model); otherwise reward is
    forfeited (= burnt) and the network state is returned
    unchanged.  Unlike [do_reward_net], this does NOT bump
    [stk_last_activity] since proto's cycle-end credit doesn't
    call [Stake_storage.set_active]. *)
let do_attesting_reward_net (g : int) (k : Mutez.t) (e : Mutez.t)
    (b : address) (rho : Mutez.t) (n : network_state) =
  net_opt_out
    (Z_in.do_attesting_reward_net
       (z_int g)
       (z_mutez k)
       (z_mutez e)
       (az b)
       (z_mutez rho)
       (net_state_in n))

(* Stage A+C (2026-04-30): replaces per-baker [do_tick_cycle_net].  Bumps
   [current_cycle] by 1 and runs [tick_baker_cycle_end (current_cycle n) rho]
   on every baker in the network.  Same [rho] for all bakers — per-baker
   reward variation is handled by separate [do_reward_net] calls before
   the global tick (mirrors proto's [inject_block_reward] pattern). *)
(* Path G (2026-05-01): l initially dropped from do_global_tick's facade
   (snap-write moved from do_apply_limits to snap_value, which was uncapped).
   Finding 7j (session 50, 2026-05-05): [l] threaded BACK through —
   snap_value now applies the over-delegation cap [F * L] (alongside
   the over-staking cap via allowed_ext), mirroring proto's
   [Stake_context.get_delegate_stake_from_staking_balance].
   Phase 6.6.7 (2026-05-01): apply_reward inside the tick references W;
   threaded through. *)
(* Phase 6.6.7 follow-up (2026-05-01): consensus_rights_delay is now an
   explicit param threaded into [tick_all_bakers_with_sel] for the
   snap-key write offset.  Distinct from [rights_delay] (which models
   proto's combined consensus_rights_delay+slashing_delay+1 used by
   slashing's stk_initial_frz read offset).  Harness passes
   [test_constants.consensus_rights_delay] (= 2 default). *)
let do_global_tick (rights_delay : int) (tolerable_inactivity : int) (g : int)
    (l : int) (w : int) (k : Mutez.t) (e : Mutez.t)
    (consensus_rights_delay : int) (rho : Mutez.t) (n : network_state) =
  net_opt_out
    (Z_in.do_global_tick
       (z_int rights_delay)
       (z_int tolerable_inactivity)
       (z_int g)
       (z_int l)
       (z_int w)
       (z_mutez k)
       (z_mutez e)
       (z_int consensus_rights_delay)
       (z_mutez rho)
       (net_state_in n))

(** [do_denounce_net ... ~rewarded ...]: network-level denunciation.
    Closure of Finding F-12 (lens-1 top-5, 2026-05-08): the new
    [rewarded] argument names the address that proto's
    [punish_double_signing] credits with [1/(G+2)] of the slash.
    When [rewarded = b] (self-denouncer), the per-baker [do_denounce]
    is invoked with [~is_self:true] and the eventual
    [apply_one_pending] reduces the net frozen deduction to
    burn-only.  Otherwise full slash is applied (cross-baker reward
    credit is out-of-scope per F-7k). *)
let do_denounce_net (r : int) (p : Pct.t) (p_db : Pct.t) (n_attesters : int)
    (b : address) (m : Cycle.t) ~(level : int) ~(round : int)
    (mb : misbehaviour) ~(rewarded : address) (n : network_state) =
  net_opt_out
    (Z_in.do_denounce_net
       (z_int r)
       (z_pct p)
       (z_pct p_db)
       (z_int n_attesters)
       (az b)
       (z_cycle m)
       (z_int level)
       (z_int round)
       (mb_in mb)
       (az rewarded)
       (net_state_in n))

let do_finalize_net (d : int) (r : int) (sp : Pct.t) (b : address)
    (staker : address) (c : Cycle.t) (n : network_state) =
  net_opt_out
    (Z_in.do_finalize_net
       (z_int d)
       (z_int r)
       (z_pct sp)
       (az b)
       (az staker)
       (z_cycle c)
       (net_state_in n))

let do_change_delegate_net (b : address) (caller : address) (n : network_state)
    =
  net_opt_out (Z_in.do_change_delegate_net (az b) (az caller) (net_state_in n))

let do_set_delegate_net (b : address) (caller : address) (n : network_state) =
  net_opt_out (Z_in.do_set_delegate_net (az b) (az caller) (net_state_in n))

let do_reactivate_net (b : address) (n : network_state) =
  net_opt_out (Z_in.do_reactivate_net (az b) (net_state_in n))

(* ========================================================================= *)
(*  Findings F-22 + F-23 closure (lens-1 top-5, 2026-05-08):                 *)
(*  consensus key rotation (T8) + historical resolution.                     *)
(* ========================================================================= *)

(** [do_register_consensus_update_net ~consensus_key_activation_delay
    b new_pkh n]: register a pending consensus key update for baker
    [b].  The new key takes effect at cycle
    [current_cycle + consensus_key_activation_delay + 1] (matching
    proto's [Delegate_consensus_key.register_update] storage write
    keyed by [update_cycle]).  Returns the updated network state. *)
let do_register_consensus_update_net
    ~(consensus_key_activation_delay : int) (b : address)
    (new_pkh : address) (n : network_state) : network_state option =
  net_opt_out
    (Z_in.do_register_consensus_update_net
       (z_int consensus_key_activation_delay)
       (az b)
       (az new_pkh)
       (net_state_in n))

(** [historical_consensus_pkh b cycle n]: resolve baker [b]'s active
    consensus pkh at the requested [cycle] via "largest registered
    activation_cycle ≤ cycle".  Falls back to [b] itself when no
    rotation is registered (= delegate is its own consensus key by
    default).  Mirrors proto's
    [Delegate_consensus_key.active_pubkey_for_cycle b cycle]. *)
let historical_consensus_pkh (b : address) (cycle : Cycle.t)
    (n : network_state) : address =
  ai (Z_in.historical_consensus_pkh (az b) (z_cycle cycle) (net_state_in n))

(* ========================================================================= *)
(*  Finding F-11 closure (lens-1 top-5, 2026-05-08): batched                 *)
(*  denunciation aggregating co-denounced rights into one quadratic          *)
(*  slash percent (preserves the proto-side fragmentation deterrent).        *)
(* ========================================================================= *)

(** Per-entry attesting rights count, plus the address rewarded for
    that delegate's denunciation. *)
type denunciation_entry = {
  de_baker : address;
  de_rights : int;
  de_rewarded : address;
}

(** [do_denounce_batch_net r p p_db n_attesters m entries net]: T9
    batched denunciation.  Computes [combined_N = Σ entry.de_rights],
    then applies [do_denounce_baker] to each entry's baker with the
    misbehaviour kind set to [Double_attestation combined_N] (= same
    quadratic percent across all denounced bakers), mirroring proto's
    [Slash_percentage.for_double_attestation] which sums attesting
    rights before applying the [(N²/T²)·max_slashing] formula.

    Atomic: if any per-baker [do_denounce_baker] fails (e.g.
    already-fully-slashed, deactivated, or already-forbidden), the
    entire batch fails; spec mirrors proto's all-or-nothing
    [punish_double_signing] application semantics. *)
let do_denounce_batch_net (r : int) (p : Pct.t) (p_db : Pct.t)
    (n_attesters : int) (m : Cycle.t) ~(level : int) ~(round : int)
    (entries : denunciation_entry list) (n : network_state) :
    network_state option =
  let entries_z =
    List.map
      (fun e -> ((az e.de_baker, z_int e.de_rights), az e.de_rewarded))
      entries
  in
  net_opt_out
    (Z_in.do_denounce_batch_net
       (z_int r)
       (z_pct p)
       (z_pct p_db)
       (z_int n_attesters)
       (z_cycle m)
       (z_int level)
       (z_int round)
       entries_z
       (net_state_in n))

(* ========================================================================= *)
(*  Phase 6.6.1 — per-block reward formula (RewardFormula.v)                 *)
(* ========================================================================= *)

type issuance_weights = {
  iw_base_total_issued_per_minute : Mutez.t;
  iw_baking_reward_fixed_portion_weight : int;
  iw_baking_reward_bonus_weight : int;
  iw_attesting_reward_weight : int;
  iw_other_weights_sum : int;
}

let iw_in (w : issuance_weights) : Z_in.issuance_weights =
  {
    Z_in.iw_base_total_issued_per_minute =
      z_mutez w.iw_base_total_issued_per_minute;
    iw_baking_reward_fixed_portion_weight =
      z_int w.iw_baking_reward_fixed_portion_weight;
    iw_baking_reward_bonus_weight = z_int w.iw_baking_reward_bonus_weight;
    iw_attesting_reward_weight = z_int w.iw_attesting_reward_weight;
    iw_other_weights_sum = z_int w.iw_other_weights_sum;
  }

let per_block_baker_reward (w : issuance_weights) (block_delay_seconds : int)
    ~(ai_coeff_num : int) ~(ai_coeff_den : int) : Mutez.t =
  i_mutez
    (Z_in.per_block_baker_reward
       (iw_in w)
       (z_int block_delay_seconds)
       (z_int ai_coeff_num)
       (z_int ai_coeff_den))

let per_block_proposer_reward (w : issuance_weights) (block_delay_seconds : int)
    ~(ai_coeff_num : int) ~(ai_coeff_den : int) ~(slots_attested : int)
    ~(committee_size : int) : Mutez.t =
  i_mutez
    (Z_in.per_block_proposer_reward
       (iw_in w)
       (z_int block_delay_seconds)
       (z_int ai_coeff_num)
       (z_int ai_coeff_den)
       (z_int slots_attested)
       (z_int committee_size))

(* Phase 7 follow-up (session 42, 2026-05-04): expose the two
   constituent pots of [per_block_proposer_reward] separately so the
   harness can mirror proto's two distinct [Token.transfer] invocations
   per block ([Baking_rewards] for fixed, [Baking_bonuses] for bonus).
   Prior to this, [inject_block_reward] passed the SUM through
   [do_reward_net], collapsing two ceil-rounded splits into one.
   Spec equivalence is by construction: both wrappers delegate to the
   auto-extracted [Z_in.per_block_*_reward], whose definitions live in
   [theories/RewardFormula.v]. *)
let per_block_fixed_reward (w : issuance_weights) (block_delay_seconds : int)
    ~(ai_coeff_num : int) ~(ai_coeff_den : int) : Mutez.t =
  i_mutez
    (Z_in.per_block_fixed_reward
       (iw_in w)
       (z_int block_delay_seconds)
       (z_int ai_coeff_num)
       (z_int ai_coeff_den))

let per_block_bonus_reward (w : issuance_weights) (block_delay_seconds : int)
    ~(ai_coeff_num : int) ~(ai_coeff_den : int) ~(slots_attested : int)
    ~(committee_size : int) : Mutez.t =
  i_mutez
    (Z_in.per_block_bonus_reward
       (iw_in w)
       (z_int block_delay_seconds)
       (z_int ai_coeff_num)
       (z_int ai_coeff_den)
       (z_int slots_attested)
       (z_int committee_size))
