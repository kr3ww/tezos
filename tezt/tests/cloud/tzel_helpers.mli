(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** Helpers for initializing the tzel stack (operator + proving-service +
    wallet-daemon) within tezt-cloud scenarios.

    The design and init sequence are specified in
    [docs/shadownet-tezt-cloud-analysis.md] in tzel-infra — §3.1–§3.4 for
    the module shape, §3.2 for the [init_tzel] call sequence.

    Track C chose the lighter shim over [Agent.docker_run_command] +
    manual process handle + [/healthz] polling, rather than
    instantiating one [Daemon.Make] per tzel binary. Rationale: tzel
    services do not emit the structured ready/level events the
    [Daemon.Make] functor is designed around; their readiness is probed
    via HTTP [GET /healthz]. The extra per-binary scaffolding would
    have doubled the LOC without functional benefit. The abstract
    [daemon_handle] keeps the option open. *)

(** Abstract handle for a running tzel HTTP daemon. Holds the spawned
    process, the endpoint URL, and the agent it runs on. *)
type daemon_handle

(** [daemon_endpoint h] returns the HTTP base URL (e.g.
    ["http://host:port"]) of a running tzel daemon. *)
val daemon_endpoint : daemon_handle -> string

(** [daemon_process h] returns the underlying [Process.t] of the
    spawned daemon. Useful for log-watch or custom termination. *)
val daemon_process : daemon_handle -> Process.t

(** Static knobs wired from the scenario CLI / config. *)
type tzel_configuration = {
  bridge_ticketer : string option;
      (** Pre-originated bridge ticketer KT1. [None] means originate
          fresh per run. *)
  rollup_address : string option;
      (** Pre-originated rollup sr1. [None] means originate fresh per run. *)
  dal_fee : int;  (** DAL fee the operator charges. Sandbox default: [1]. *)
  operator_bearer_token : string option;
      (** Shared secret between operator and wallet-daemon. [None] means
          generate 32 random bytes per run. *)
  source_alias : string;
      (** Client alias for the operator tz1 key. Default: ["operator"]. *)
  state_file : string option;
      (** If set, persist the expensive one-shot artefacts (operator sk,
          bridge ticketer KT1, rollup sr1) to JSON at this path. On a
          subsequent run, if the file exists, load and reuse them
          instead of re-originating. Meant for shadownet where
          re-origination burns tez every run. *)
  smoke_test : bool;
      (** When [true], spawn the extra tzel-wallet-daemon agent and
          drive the 6-op bridge flow (CI / smoke-test path). When
          [false] (default), bring up only operator +
          proving-service + rollup-node — users run their wallet
          locally and connect to the cloud-side services. *)
}

(** Per-run runtime handles + keys + on-disk paths produced by
    [init_tzel]. *)
type tzel_setup = {
  operator : daemon_handle;
  proving_service : daemon_handle;
  wallet_daemon : daemon_handle option;
      (** Smoke-test only: the cloud-side wallet-daemon spawn. None in
          default --tzel mode — the user runs their daemon locally. *)
  bridge_ticketer : string;  (** KT1 of the originated bridge ticketer. *)
  rollup_address : string;  (** sr1 of the originated (or attached) rollup. *)
  operator_key : Account.key;  (** Funded + revealed tz1 operator key. *)
  wallet_dir : string;
      (** Directory on the wallet-daemon agent that holds [wallet.json],
          [dal-fee-address.json] and [view-material.json]. *)
  rollup_endpoint : string;  (** RPC URL of the operator-mode rollup-node. *)
  l1_node_endpoint : string;  (** L1 RPC URL used by the operator/daemon. *)
  chain_id : string;  (** Chain-id of the L1 at setup time (Temple hint). *)
  wallet_daemon_agent : Agent.t;
      (** Agent hosting the wallet-daemon. Needed by the flow driver to
          run [tzel-wallet receive --json] for the [send] step. *)
  wallet_file : string;  (** Path to [wallet.json] on the wallet-daemon agent. *)
}

(** Initialize the full tzel stack for one scenario run. Implements
    the 10-step sequence from §3.2 of the design doc:
    operator-key lifecycle (gen + fund + reveal), wallet bootstrap,
    bridge-ticketer + rollup origination, rollup-node startup, then
    proving-service, operator, wallet profile init, wallet-daemon, plus
    per-service teardown hooks.

    Phase B: [proving_service_agent] is required (not optional). The
    opt-out lands in Phase C together with a
    [--tzel-proving-service-url] flag. *)
val init_tzel :
  cloud:Cloud.t ->
  operator_agent:Agent.t ->
  proving_service_agent:Agent.t ->
  wallet_daemon_agent:Agent.t ->
  client:Client.t ->
  node:Node.t ->
  dal_node:Dal_node.t option ->
  fundraiser:string option ->
  network:Network.t ->
  tzel_configuration ->
  tzel_setup Lwt.t

(** [run_bridge_flow setup ~client] executes the 6-op flow (deposit →
    shield → send → unshield → withdraw → outbox-execute) against the
    wallet-daemon. Port of [services/wallet/scripts/e2e-sandbox.sh]
    ~930–1380. *)
val run_bridge_flow : tzel_setup -> client:Client.t -> unit Lwt.t

(** [emit_temple_info_block setup ~client] logs the Temple-setup info
    block modeled on [install-sandbox.sh:156–186]. Surfaces the daemon
    URL, chain-id, rollup/bridge/operator addresses so a human can
    paste them into Temple for manual UI testing under
    [--keep-alive]. *)
val emit_temple_info_block : tzel_setup -> client:Client.t -> unit Lwt.t
