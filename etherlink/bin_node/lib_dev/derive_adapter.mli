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

    When [evm_caller] is provided, the adapter's forwarding entrypoints
    include a [SENDER] check against the Michelson alias of the given
    EVM address. Only that EVM contract can trigger forwarding calls.

    Returns the generated Michelson source as a string. *)
val generate :
  endpoint:Uri.t option ->
  target:string ->
  ?evm_caller:string ->
  unit ->
  string tzresult Lwt.t
