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

    {2 How the adapter forwards a call}

    A call flows EVM → gateway → adapter → target contract. The
    parameters travels over the wire as an opaque [bytes] blob, and
    the adapter is the component responsible for turning that blob
    back into a typed Michelson value before forwarding to the target
    with [TRANSFER_TOKENS]. The approach is to [PACK] the parameter on
    the EVM side, [UNPACK] on Michelson.


    {3 EVM side: packable rewrite}

    But this approach hits a blocker for [contract T] parameters,
    because Michelson's [PACK] rejects [contract T] values (along with
    other non-packable types such as [operation], [ticket], [big_map],
    [sapling_state]).

    The EVM-side encoder serializes the parameter using a {e
    packable} form of the entrypoint type: every [contract T]
    sub-term is replaced by a plain [address] (which {e is}
    packable). The result is [PACK]ed and the bytes shipped through
    the gateway as the adapter's parameter.

    On entry, the forwarding entrypoint [UNPACK]s the bytes back to a
    value whose type has [address] slots wherever the target's
    parameter type has [contract T] slots. Each [address] is then
    promoted back to a real [contract T] handle by

    {[
      CONTRACT T ;
      IF_NONE { PUSH string "Invalid contract address" ; FAILWITH } {}
    ]}

    For composite types, the rebuilder threads through the matching
    Michelson container instructions to reach the [contract] leaves:
    [UNPAIR]/[PAIR] for [pair], [IF_LEFT] for [or], [MAP] for [list]
    and [map], [IF_NONE] for [option]. Subtrees that contain no
    [contract] are left untouched. The reconstructed value has
    exactly the type the target's entrypoint declared, and the
    adapter ends with [TRANSFER_TOKENS] to the target.

    For example, an entrypoint typed [pair address (contract nat)] is
    packed as [pair address address] on the EVM side, and
    reconstructed on L1 with:

    {[
      UNPAIR ;
      SWAP ;
      CONTRACT nat ;
      IF_NONE { PUSH string "Invalid contract address" ; FAILWITH } {} ;
      SWAP ;
      PAIR
    ]}

    Replies (the [contract T] callback the target eventually invokes)
    are routed back through the gateway's [%collect_result]
    mechanism, so the EVM caller observes the Tezos call
    synchronously.

    Note that this round-trip cannot wrap entrypoints whose parameter
    type contains a non-packable Michelson type at a position other
    than [contract T] (e.g., a [ticket] payload): the deriver
    surfaces such cases as [Derive_non_packable_type] rather than
    emitting an adapter that would fail at [PACK] time.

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
