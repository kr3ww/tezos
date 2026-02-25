(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** CLST stake allocation at cycle boundaries.

    Computes per-delegate allocation amounts from the [CLST_deposits] pool,
    up to a per-delegate cap derived from staking parameters. Allocations
    are pure accounting (no tez movement): the amounts stored in
    [Clst.Allocated_stake] are used by the baking-rights computation but
    the tez remains in the pool so that stakers can always redeem.

    Allocations are tracked in direct tez (no pseudotokens), eliminating
    rounding issues. *)

(** [rebalance ctxt] recomputes CLST stake allocations for all registered
    delegates.

    1. Clear allocations for unregistered delegates.
    2. Compute target allocations for registered delegates.
    3. Greedily allocate from [CLST_deposits] in public-key-hash order.

    Precondition: {!Clst_delegates_storage.activate} has already been called
    for the current new cycle, so [Storage.Clst.Registered_delegates] contains
    the up-to-date set of registered delegates.

    Returns the updated context and an empty list of balance updates (no tez
    is physically moved). *)
val rebalance :
  Raw_context.t -> (Raw_context.t * Receipt_repr.balance_updates) tzresult Lwt.t

(** [allocated_tez_of_delegate ctxt delegate] returns the current tez
    allocated to [delegate] from the CLST pool. Returns [Tez_repr.zero] if
    no CLST stake is allocated to the delegate. *)
val allocated_tez_of_delegate :
  Raw_context.t -> Signature.Public_key_hash.t -> Tez_repr.t tzresult Lwt.t

(** [total_allocated_tez ctxt] returns the total tez allocated across all
    delegates from the CLST pool. *)
val total_allocated_tez : Raw_context.t -> Tez_repr.t tzresult Lwt.t
