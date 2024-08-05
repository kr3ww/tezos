(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(** This module is responsible for maintaining the
    {!Storage.Contract.Frozen_deposits_pseudotokens} and
    {!Storage.Contract.Staking_pseudotokens} tables. *)

(** When a delegate gets totally slashed, the value of its
    pseudotokens becomes 0 and before minting any new token we would
    need to iterate over all stakers to empty their pseudotoken
    balances. We want to avoid iterating over stakers so we forbid
    {!stake} in this case. *)
type error += Cannot_stake_on_fully_slashed_delegate

(** [stake ctxt ~contract ~delegate amount] credits the [contract]'s
    staking pseudotokens and the [delegate]'s frozen deposits pseudotokens by
    an amount of pseudotokens corresponding to [amount] using [delegate]'s
    staked frozen deposits pseudotokens/tez rate.

    This function must be called on "stake" **before** transferring tez to
    [delegate]'s frozen deposits.

    Precondition: [delegate] must be [contract]'s delegate. (If this
    is not the case, this function will not fail, but the returned
    context will have broken invariants and will not make sense.)

    If [contract = Implicit delegate], this function does nothing,
    ie. it returns the unchanged [ctxt] and empty balance updates.

    If [amount = 0], this function successfully credits zero
    pseudotokens, with balance updates that indicate this. However,
    note that a "stake" operation of [amount = 0] actually fails
    before this function gets called.

    Returns error [Cannot_stake_on_fully_slashed_delegate] when the
    {!Full_staking_balance_repr.staked_frozen} balance of [delegate]
    is zero. This can only happen if [delegate] has been fully
    slashed. In this case, we forbid staking to avoid having to
    iterate over all stakers to reset their pseudotoken balances. *)
val stake :
  Raw_context.t ->
  contract:Contract_repr.t ->
  delegate:Signature.Public_key_hash.t ->
  Tez_repr.t ->
  (Raw_context.t * Receipt_repr.balance_updates) tzresult Lwt.t

(** [request_unstake ctxt ~contract ~delegate amount] debits the [contract]'s
    staking pseudotokens and the [delegate]'s frozen deposits pseudotokens by
    an amount of pseudotokens corresponding to [amount] using [delegate]'s
    staked frozen deposits pseudotokens/tez rate capped by [contract]'s staking
    pseudotokens balance.

    It returns the tez amount corresponding to the debited pseudotokens.

    Precondition: [delegate] must be [contract]'s delegate. (If this
    is not the case, this function will not fail, but the returned
    context will have broken invariants and will not make sense.)

    If [amount = 0], this function does nothing, ie. returns the
    unchanged [ctxt], zero tez, and empty balance updates. This is the
    expected behavior for an "unstake" operation when the requested
    amount is zero.

    If [contract = Implicit delegate], this function returns the
    unchanged [ctxt] and empty balance updates, because
    staking/unstaking by the delegate itself is not handled through
    pseudotokens. Nevertheless, the tez returned is the actual amount
    to be unstaked, that is, the min between the requested [amount]
    and the actual {!Full_staking_balance_repr.own_frozen} balance of
    the delegate.

    If the [contract <> Implicit delegate], and either [delegate]'s
    {!Full_staking_balance_repr.staked_frozen} balance is zero or
    [contract] has no pseudotokens, returns the unchanged [ctxt], zero
    tez, and empty balance updates.

 *)
val request_unstake :
  Raw_context.t ->
  contract:Contract_repr.t ->
  delegate:Signature.Public_key_hash.t ->
  Tez_repr.t ->
  (Raw_context.t * Tez_repr.t * Receipt_repr.balance_updates) tzresult Lwt.t

module For_RPC : sig
  (** [staked_balance ctxt ~contract ~delegate] returns [contract]'s
    current staked tez.
    For delegate, it is their own frozen deposits.
    For delegators, their staking balance in pseudotokens is converted into tez
    using [delegate]'s staked frozen deposits tez/pseudotokens rate.

    The given [delegate] should be [contract]'s delegate. Otherwise the given
    [Tez.t] amount will not make sense. *)
  val staked_balance :
    Raw_context.t ->
    contract:Contract_repr.t ->
    delegate:Signature.Public_key_hash.t ->
    Tez_repr.t tzresult Lwt.t

  val staking_pseudotokens_balance :
    Raw_context.t ->
    delegator:Contract_repr.t ->
    Staking_pseudotoken_repr.t tzresult Lwt.t

  val get_frozen_deposits_pseudotokens :
    Raw_context.t ->
    delegate:Signature.public_key_hash ->
    Staking_pseudotoken_repr.t tzresult Lwt.t

  val get_frozen_deposits_staked_tez :
    Raw_context.t ->
    delegate:Signature.public_key_hash ->
    Tez_repr.t tzresult Lwt.t
end
