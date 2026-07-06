(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** This module is a Tezt wrapper around the Tezos remote signer "Signatory".

    It allows to run a signatory signer and to interact with it. *)

(** The type of a generic operation that can be signed by the signatory. *)
type generic =
  [ `Activate_account
  | `Attestation
  | `Attestation_with_dal
  | `Ballot
  | `Dal_publish_commitment
  | `Delegation
  | `Double_attestation_evidence
  | `Double_baking_evidence
  | `Double_preattestation_evidence
  | `Drain_delegate
  | `Failing_noop
  | `Finalize_unstake
  | `Increase_paid_storage
  | `Origination
  | `Preattestation
  | `Proposals
  | `Register_global_constant
  | `Reveal
  | `Seed_nonce_revelation
  | `Set_delegate_parameters
  | `Set_deposits_limit
  | `Signature_prefix
  | `Smart_rollup_add_messages
  | `Smart_rollup_cement
  | `Smart_rollup_execute_outbox_message
  | `Smart_rollup_originate
  | `Smart_rollup_publish
  | `Smart_rollup_recover_bond
  | `Smart_rollup_refute
  | `Smart_rollup_timeout
  | `Stake
  | `Transaction
  | `Transfer_ticket
  | `Unstake
  | `Update_consensus_key
  | `Vdf_revelation
  | `Zk_rollup_origination
  | `Zk_rollup_publish
  | `Zk_rollup_update ]

(** The type of a restriction on the operations that can be signed by the
    signatory. *)
type restriction =
  [`Block | `Attestation | `Generic of generic list | `Preattestation]

(** The type of a key that can be used by the signatory. *)
type key = {
  account : Account.key;  (** The account associated with the key. *)
  active : bool;  (** Whether the key is active. *)
  log_payloads : bool;  (** Whether to log the payloads of the operations. *)
  allow_proof_of_possession : bool;
      (** Whether the key is allowed to answer BLS proof-of-possession
          requests. Required for BLS (tz4) key reveals, consensus key updates
          and companion key registration. *)
  restrictions : restriction list;
      (** The restrictions on the operations that can be signed by the key. *)
}

(** The type for a signatory signer. *)
type t

(** [port signatory] returns the port on which the signatory signer is
    listening. *)
val port : t -> int

(** [create ?name ?color ?path ?base_dir ?port ?runner ?config_file ?vault_name
    keys] creates a new signatory signer instance (without starting it).

    [path] is the signatory binary to run. It defaults to the [SIGNATORY_BIN]
    environment variable when set, and to ["signatory"] (looked up in [$PATH])
    otherwise. The signatory binary is not built by Octez: it is an external
    release from {{:https://github.com/ecadlabs/signatory}ecadlabs/signatory}. *)
val create :
  ?name:string ->
  ?color:Log.Color.t ->
  ?path:string ->
  ?base_dir:string ->
  ?port:int ->
  ?runner:Runner.t ->
  ?config_file:string ->
  ?vault_name:string ->
  key list ->
  t Lwt.t

(** [uri signatory] returns the base URI ([http://localhost:<port>]) at which
    the signatory signer answers remote-signer requests. Pass it to
    {!Client.import_signer_key} or as a client's [remote_signer]. *)
val uri : t -> Uri.t

(** [init ... keys] is [create ... keys] followed by [run], i.e. it creates the
    signer, starts it and waits for it to be ready before returning. *)
val init :
  ?name:string ->
  ?color:Log.Color.t ->
  ?path:string ->
  ?base_dir:string ->
  ?port:int ->
  ?runner:Runner.t ->
  ?config_file:string ->
  ?vault_name:string ->
  key list ->
  t Lwt.t

(** A signing policy permissive enough for a baker and its wallet (every
    request kind and every generic operation). Used by {!back_client} so that
    signatory's policy engine does not mask what a baker-backed test exercises. *)
val permissive_restrictions : restriction list

(** [signing_key ?allow_proof_of_possession ?restrictions account] builds a
    {!key} for [account]. [allow_proof_of_possession] defaults to [true] and
    [restrictions] to {!permissive_restrictions}. *)
val signing_key :
  ?allow_proof_of_possession:bool ->
  ?restrictions:restriction list ->
  Account.key ->
  key

(** [back_client ?name ?port ?allow_proof_of_possession ?restrictions client
    keys] starts a signatory serving [keys] and re-imports each of them into
    [client]'s wallet as a remote signatory key (with [~force:true]). After
    this, any baker or client using [client]'s base directory signs through
    signatory for those keys, without needing a [--remote-signer] flag.

    This is the entry point to make an existing baker test signatory-backed:
    call it after creating the client and before starting the baker. The keys
    must carry their secret key (e.g. bootstrap accounts or keys obtained via
    [Client.gen_and_show_keys]) so signatory's file vault can hold them.

    Returns the running signatory (terminate it at the end of the test). *)
val back_client :
  ?name:string ->
  ?port:int ->
  ?allow_proof_of_possession:bool ->
  ?restrictions:restriction list ->
  Client.t ->
  Account.key list ->
  t Lwt.t

(** [back_client_wallet ?name ?port ?allow_proof_of_possession ?restrictions
    client] backs every unencrypted key found in [client]'s wallet with
    signatory (via {!back_client}). Encrypted and already-remote keys are
    skipped. Returns [None] if there is nothing to back (no wallet or no
    unencrypted key). Used to make a whole baker/client test signatory-backed
    transparently, without knowing the delegate list upfront. *)
val back_client_wallet :
  ?name:string ->
  ?port:int ->
  ?allow_proof_of_possession:bool ->
  ?restrictions:restriction list ->
  Client.t ->
  t option Lwt.t

(** [wait_for_ready signatory] waits for the signatory signer to be ready to
    accept requests. *)
val wait_for_ready : t -> unit Lwt.t

(** [run signatory] runs the signatory signer. *)
val run : t -> unit Lwt.t

(** [terminate ?timeout signatory] terminates the signatory signer. *)
val terminate : ?timeout:float -> t -> unit

(** [restart signatory] restarts the signatory signer. *)
val restart : t -> unit Lwt.t
