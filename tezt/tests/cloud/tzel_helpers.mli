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

    This is Phase B scaffolding: types and signatures only. The body of
    [init_tzel] is a [failwith] stub, to be filled in by Track C.

    Phase B constrains the stack to the "everything-spawned" shape:
    the proving-service is always started locally. The opt-out for a
    shared external proving-service (the Phase C flag
    [--tzel-no-proving-service]) will extend this module — do not anticipate
    it here. *)

(** Abstract handle for a running tzel HTTP daemon.

    {b Track-C gotcha}: there is no bare [Daemon.t] in tezt — the
    [Daemon.Make] functor produces one [t] per binary (see
    [tezt/lib_tezos/daemon.mli:100] and
    [tezt/lib_tezos/sc_rollup_node.ml:240] for the pattern). When Track C
    lands the real init bodies, the three tzel services will each need
    their own [Daemon.Make] instantiation (or a simpler
    [Agent.docker_run_command] + process handle shim if no event loop is
    required). This abstract alias keeps the Phase-B signatures compilable
    without committing to either choice. *)
type daemon_handle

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
}

(** Per-run runtime handles + keys + on-disk paths produced by
    [init_tzel]. *)
type tzel_setup = {
  operator : daemon_handle;
  proving_service : daemon_handle;
  wallet_daemon : daemon_handle;
  bridge_ticketer : string;  (** KT1 of the originated bridge ticketer. *)
  rollup_address : string;  (** sr1 of the originated (or attached) rollup. *)
  operator_key : Account.key;  (** Funded + revealed tz1 operator key. *)
  wallet_dir : string;
      (** Directory on the wallet-daemon agent that holds [wallet.json],
          [dal-fee-address.json] and [view-material.json]. *)
}

(** Initialize the full tzel stack for one scenario run.

    Executes the 10-step sequence from §3.2 of the design doc:
    operator-key lifecycle (gen + fund + reveal), wallet bootstrap,
    bridge-ticketer + rollup origination, rollup-node startup, then
    proving-service, operator, wallet profile init, wallet-daemon, plus
    per-service teardown hooks.

    Phase B: [proving_service_agent] is required (not optional). The
    opt-out lands in Phase C together with a
    [--tzel-proving-service-url] flag. *)
val init_tzel :
  operator_agent:Agent.t ->
  proving_service_agent:Agent.t ->
  wallet_daemon_agent:Agent.t ->
  client:Client.t ->
  fundraiser:string option ->
  network:Network.t ->
  tzel_configuration ->
  tzel_setup Lwt.t
