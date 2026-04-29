(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [generate ~endpoint ~target] generates a Michelson adapter contract
    for CRAC (Cross-Runtime Atomic Calls).

    [target] is either a [.tz] file path or a KT1 address. When [target]
    is a KT1 address, [endpoint] must be provided (the URI of an
    octez-node) to fetch the contract's entrypoints.

    The adapter wraps every entrypoint of the target contract that takes
    a [contract] callback parameter, producing forwarding and callback
    entrypoint pairs that interact with the Michelson Gateway.

    Returns the generated Michelson source as a string.

    {2 Examples}

    Each example below shows a [parameter] section the deriver currently
    understands, and the entrypoints/callbacks it identifies. Follow-up
    MRs will extend both the deriver and these examples.

    {3 Or-tree of entrypoints with a single callback}

    {[
      parameter
        (or (pair %getBalance address (contract nat))
            (pair %transfer (pair address address) nat))
    ]}

    The or-tree is unfolded into two entrypoints, named after their
    field annotations:
    - [getBalance], with one callback [getBalance_callback : nat];
    - [transfer], with no callbacks.

    {3 Multiple callbacks disambiguated by field annotations}

    {[
      parameter
        (pair %swap
              nat
              (pair (contract %on_success nat)
                    (contract %on_failure string)))
    ]}

    A single entrypoint [swap] is identified, with two callbacks
    distinguished by their field annotations:
    - [swap_on_success : nat];
    - [swap_on_failure : string].

    {3 Callback name collision}

    {[
      parameter (pair %swap (contract nat) (contract string))
    ]}

    Both [contract T] sub-terms lack a discriminating field annotation
    and resolve to the same callback name [swap_callback], so the
    deriver fails with [Derive_callback_name_collision]. Adding two
    distinct field annotations (e.g. [%on_success] / [%on_failure])
    fixes it. *)
val generate :
  endpoint:Uri.t option -> target:string -> unit -> string tzresult Lwt.t
