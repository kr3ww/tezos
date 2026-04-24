(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** See [tzel_helpers.mli] for the module contract.

    The design and init sequence are specified in
    [docs/shadownet-tezt-cloud-analysis.md] in tzel-infra — §3.1–§3.4 for
    the module shape, §3.2 for the [init_tzel] call sequence.

    Phase B: types + signatures only. The body of [init_tzel] is a
    [failwith] stub — Track C owns the implementation. *)

(* Abstract alias for a Phase-B-unknown daemon handle. Track C will replace
   this with a concrete per-service type (one [Daemon.Make] instance per
   tzel binary, or a lighter shim over [Agent.docker_run_command]). Left
   abstract so the scenario code compiles today without committing to the
   wrong shape. *)
type daemon_handle = unit

type tzel_configuration = {
  bridge_ticketer : string option;
  rollup_address : string option;
  dal_fee : int;
  operator_bearer_token : string option;
  source_alias : string;
}

type tzel_setup = {
  operator : daemon_handle;
  proving_service : daemon_handle;
  wallet_daemon : daemon_handle;
  bridge_ticketer : string;
  rollup_address : string;
  operator_key : Account.key;
  wallet_dir : string;
}

let init_tzel ~operator_agent:_ ~proving_service_agent:_ ~wallet_daemon_agent:_
    ~client:_ ~fundraiser:_ ~network:_ (_cfg : tzel_configuration) :
    tzel_setup Lwt.t =
  (* TODO(Track C): implement the 10-step init sequence from
     docs/shadownet-tezt-cloud-analysis.md §3.2 in tzel-infra.

     1. Operator key lifecycle: gen tz1, fund from fundraiser, reveal,
        wait for inclusion.
     2. Wallet bootstrap on wallet-daemon agent: [tzel-wallet init],
        [receive --json] -> dal-fee-address.json,
        [export-view] -> view-material.json.
     3. Originate bridge ticketer via the funded+revealed operator key.
     4. Originate rollup (or attach to [cfg.rollup_address]).
     5. Start rollup-node in operator mode.
     6. Start proving-service; wait for /healthz.
     7. Start operator with view-material + bearer-token; wait for /healthz.
     8. [tzel-wallet profile init-shadownet] against the now-live operator.
     9. Start wallet-daemon; wait for /healthz.
     10. Register per-daemon shutdown callbacks with [Cloud.service_register]. *)
  failwith "Tzel_helpers.init_tzel: TODO — Track C"
