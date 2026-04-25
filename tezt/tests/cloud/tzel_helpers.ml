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

    Track C implementation. Directly ports
    [services/wallet/scripts/e2e-sandbox.sh] lines ~1600–1750 (bring-up)
    and ~930–1380 (6-op flow). *)

open Scenarios_helpers
open Tezos

(* ─── daemon_handle — a lightweight shim over Agent.docker_run_command ──── *)

type daemon_handle = {
  process : Process.t;
  endpoint : string;  (* http://host:port *)
  _agent : Agent.t;
  _name : string;
}

let daemon_endpoint h = h.endpoint

let daemon_process h = h.process

(* Squelch "unused record field" warnings while keeping the fields
   around for logging / future Daemon.Make migration. *)
let _ignore_unused (h : daemon_handle) = (h._agent, h._name)

type tzel_configuration = {
  bridge_ticketer : string option;
  rollup_address : string option;
  dal_fee : int;
  operator_bearer_token : string option;
  source_alias : string;
  state_file : string option;
  smoke_test : bool;
}

type tzel_setup = {
  operator : daemon_handle;
  proving_service : daemon_handle;
  wallet_daemon : daemon_handle option;
  bridge_ticketer : string;
  rollup_address : string;
  operator_key : Account.key;
  wallet_dir : string;
  rollup_endpoint : string;
  l1_node_endpoint : string;
  chain_id : string;
  wallet_daemon_agent : Agent.t;
  wallet_file : string;
}

(* ─── Helpers ─────────────────────────────────────────────────────────── *)

(* Address of an agent — host portion of its [point]. Falls back to
   "127.0.0.1" for [--localhost] runs where point is None. *)
let agent_host (agent : Agent.t) : string =
  match Agent.point agent with Some (h, _) -> h | None -> "127.0.0.1"

(* Public bearer token for the tzel operator on shadownet.

   Anti-spam, NOT anti-drain — see [tzel_operator.rs:510-578]
   ([validate_fee_note_against_policy] / [enforce_dal_fee_policy]).
   Each [/submit] call must already carry a DAL fee note encrypted to
   the operator's specific PQ key; without one the operator rejects
   before paying any DAL cost, so leaking the bearer cannot drain
   funds. The bearer mostly stops bots from burning operator CPU.

   Hard-coded so it stays stable across rollup re-originations: a user
   pasted the bearer into their wallet profile yesterday should still
   work after we re-originate today. Override with the
   [operator_bearer_token] field of [tzel_configuration] if a per-run
   token is needed (e.g. CI). *)
let public_bearer_token = "shadownet-public-bearer-v1"

(* Wait for an HTTP endpoint to return 2xx on [GET <url>] within
   [timeout] seconds. Polls every 1 s. Raises on timeout. *)
let wait_for_http ?(timeout = 60) ~name url =
  let deadline = Unix.gettimeofday () +. float_of_int timeout in
  let rec loop () =
    if Unix.gettimeofday () > deadline then
      Test.fail "timed out waiting for %s at %s" name url ;
    let*? p = Curl.get_raw url in
    let* status = Process.wait p in
    match status with
    | Unix.WEXITED 0 -> Lwt.return_unit
    | _ ->
        let* () = Lwt_unix.sleep 1.0 in
        loop ()
  in
  loop ()

(* Run an agent-side shell command, returning stdout. Fails loudly. *)
let agent_sh agent ~name args : string Lwt.t =
  let process = Agent.docker_run_command ~name agent "sh" ["-c"; args] in
  Process.check_and_read_stdout process

(* Spawn a long-running HTTP daemon on an agent. *)
let spawn_daemon ~cloud:_ ~agent ~name ~bin ~args ~env ~endpoint :
    daemon_handle Lwt.t =
  let env_prefix =
    List.map (fun (k, v) -> Format.sprintf "%s=%s" k v) env
    |> String.concat " "
  in
  let cmd_line =
    Format.sprintf "%s %s %s" env_prefix bin (String.concat " " args)
  in
  toplog "[tzel] starting %s: %s" name cmd_line ;
  (* We can't use [detach:true] because its [run_detached] wrapper
     concatenates the command with spaces and loses the inner quoting
     of `sh -c CMD_LINE`. Instead, assemble a setsid-wrapped script by
     hand — the outer [sh -c SCRIPT] receives the script as a single
     argv element via Process.spawn's array argv, and then the inner
     [sh -c 'cmd_line'] keeps the env+bin+args glued together. *)
  let log_file =
    Filename.concat (Filename.get_temp_dir_name ()) (name ^ ".log")
  in
  let script =
    Format.sprintf
      "mkdir -p %s; setsid -f sh -c %s > %s 2>&1"
      (Filename.quote (Filename.dirname log_file))
      (Filename.quote cmd_line)
      (Filename.quote log_file)
  in
  let process =
    Agent.docker_run_command ~name agent "sh" ["-c"; script]
  in
  let handle =
    {process; endpoint; _agent = agent; _name = name}
  in
  let on_shutdown () =
    toplog "[tzel] shutting down %s" name ;
    (try Process.terminate process with _ -> ()) ;
    Lwt.return_unit
  in
  Cloud.service_register ~name ~executable:bin ~on_shutdown:[on_shutdown] agent ;
  Lwt.return handle

(* Fund [operator] by [amount_tez] tez.

   On a public network, the source of funds is the [fundraiser]
   secret key (required — comes from --fundraiser or
   TEZT_CLOUD_FUNDRAISER). We import + reveal it idempotently, then
   transfer.

   On [Sandbox] under dal.ml, the default [bootstrap1..5] aliases are
   replaced at protocol activation by [baker-NN] delegates (see
   `dal.ml:405 baker_accounts` + `dal.ml:737 bootstrap_accounts`).
   We pick the first funded known alias from the client — which is
   baker-00 in a default run — and transfer directly from it. *)
let pick_sandbox_giver_alias ~client ~exclude =
  let excluded a = List.mem a ("activator" :: exclude) in
  let* addrs = Client.list_known_addresses client in
  match List.find_opt (fun (a, _) -> not (excluded a)) addrs with
  | Some (alias, _) -> Lwt.return alias
  | None -> Test.fail "[tzel] no known addresses to use as giver on sandbox"

let fund_and_reveal_operator ~client ~fundraiser ~network ~operator_alias
    ~operator_pkh ~amount_tez =
  let* giver_alias =
    match network with
    | `Sandbox -> pick_sandbox_giver_alias ~client ~exclude:[operator_alias]
    | _ -> Lwt.return "fundraiser"
  in
  let* () =
    match network with
    | `Sandbox ->
        (* Bootstrap accounts are pre-imported + pre-revealed by the
           sandbox protocol activation. Nothing to do. *)
        Lwt.return_unit
    | _ -> (
        match fundraiser with
        | None ->
            Test.fail
              "No fundraiser key was specified. Use --fundraiser or \
               TEZT_CLOUD_FUNDRAISER (required for non-sandbox networks)."
        | Some fundraiser_sk ->
            let* () =
              Client.import_secret_key
                client
                (Unencrypted fundraiser_sk)
                ~alias:"fundraiser"
            in
            (* Reveal fundraiser idempotently — it may already be
               revealed on shadownet / re-runs. *)
            let*? process = Client.reveal ~src:"fundraiser" client in
            let* _ = Process.wait process in
            Lwt.return_unit)
  in
  toplog "[tzel] transferring %d tez from %s to operator %s" amount_tez
    giver_alias operator_pkh ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int amount_tez)
      ~giver:giver_alias
      ~receiver:operator_alias
      ~burn_cap:(Tez.of_int 1)
      client
  in
  (* Give the transfer a moment to land. *)
  let* () = Lwt_unix.sleep 10.0 in
  toplog "[tzel] revealing operator key %s" operator_pkh ;
  let*? process = Client.reveal client ~src:operator_alias in
  let* _ = Process.wait process in
  let* () = Lwt_unix.sleep 5.0 in
  Lwt.return_unit

(* Locate the tez_bridge_ticketer.tz Michelson script.

   Preferred path: the agent-local path
   [/usr/local/share/tzel-executables/tez_bridge_ticketer.tz], staged
   into the cloud image by [tzel.Dockerfile] (Track D). We probe it
   via [Agent.docker_run_command … test -f …] on [agent].

   Fallback (for [--localhost] dev runs where the agent has no docker
   image of our own): search the orchestrator host in this order:
     1. $TZEL_BRIDGE_TICKETER_TZ (explicit path)
     2. $TZEL_INFRA_ROOT/tezos/tez_bridge_ticketer.tz
     3. $HOME/git/tzel/tezos/tez_bridge_ticketer.tz (dev default)

   In [--localhost] mode the file is read by octez-client on the same
   machine as the orchestrator, so a host path is fine. *)
let image_ticketer_path =
  "/usr/local/share/tzel-executables/tez_bridge_ticketer.tz"

let locate_ticketer_script_host () =
  let candidates =
    [
      Sys.getenv_opt "TZEL_BRIDGE_TICKETER_TZ";
      Option.map
        (fun r -> r // "tezos" // "tez_bridge_ticketer.tz")
        (Sys.getenv_opt "TZEL_INFRA_ROOT");
      Option.map
        (fun h -> h // "git/tzel/tezos/tez_bridge_ticketer.tz")
        (Sys.getenv_opt "HOME");
      (* Staged by scripts/build-tzel-for-cloud.sh into the tezos
         worktree, readable by a local octez-client in --localhost. *)
      Some "pre-built/tzel/tez_bridge_ticketer.tz";
    ]
  in
  let found =
    List.find_opt
      (function Some p -> Sys.file_exists p | None -> false)
      candidates
  in
  match found with
  | Some (Some p) -> Some p
  | _ -> None

(* [locate_ticketer_script ~agent] — in --localhost mode octez-client
   runs on the host, so prefer host paths first. Fall back to the
   agent-local path (works for remote runs where the client is in
   the container). *)
let locate_ticketer_script ~agent : string Lwt.t =
  match locate_ticketer_script_host () with
  | Some p ->
      toplog "[tzel] bridge-ticketer script found at host %s" p ;
      Lwt.return p
  | None -> (
      let process =
        Agent.docker_run_command
          ~name:"ticketer-probe"
          agent
          "sh"
          ["-c"; Format.sprintf "test -f %s" image_ticketer_path]
      in
      let* status = Process.wait process in
      match status with
      | Unix.WEXITED 0 ->
          toplog
            "[tzel] bridge-ticketer script found at image-local %s"
            image_ticketer_path ;
          Lwt.return image_ticketer_path
      | _ ->
          Test.fail
            "tez_bridge_ticketer.tz not found on host nor on agent (%s). \
             Set TZEL_BRIDGE_TICKETER_TZ or TZEL_INFRA_ROOT, or rebuild the \
             image via scripts/build-tzel-for-cloud.sh."
            image_ticketer_path)

(* ─── state file — persist expensive artefacts across runs ─────────────── *)

type persisted_state = {
  operator_sk : string;  (* unencrypted:edsk… or edsk… *)
  bridge_ticketer : string;
  rollup_address : string;
}

let load_state_file path : persisted_state option =
  if not (Sys.file_exists path) then None
  else
    let json = JSON.parse_file path in
    Some
      {
        operator_sk = JSON.(json |-> "operator_sk" |> as_string);
        bridge_ticketer = JSON.(json |-> "bridge_ticketer" |> as_string);
        rollup_address = JSON.(json |-> "rollup_address" |> as_string);
      }

let save_state_file path (s : persisted_state) : unit =
  let contents =
    Format.sprintf
      {|{
  "operator_sk": %S,
  "bridge_ticketer": %S,
  "rollup_address": %S
}
|}
      s.operator_sk s.bridge_ticketer s.rollup_address
  in
  let oc = open_out path in
  output_string oc contents ;
  close_out oc

(* Sibling path next to the state file holding the operator's PQ
   wallet.json. Persists the master_sk + addresses + accumulated fee
   notes between runs so we don't lose collected fees on a restart.
   Naming: [<state_file>.operator-wallet.json]. *)
let operator_wallet_sibling state_file = state_file ^ ".operator-wallet.json"

(* ─── Kernel configuration helpers ──────────────────────────────────── *)

(* The [_] prefix on the three locate_* helpers below tells the OCaml
   compiler to not warn about "unused value" — they are used only by
   [configure_kernel], which is currently a no-op stub pending the DAL
   pipeline port. Removing the [_] when we wire them back is a one-shot
   rename. *)

(* Locate the [octez_kernel_message] DEBUG binary on the host. We need
   the DEBUG variant because it uses the dev-default admin ask key
   ([hash(b"tzel-dev-rollup-config-admin")]); the release binary
   panics without [TZEL_ROLLUP_CONFIG_ADMIN_ASK_HEX]. The kernel wasm
   shipped to the agent agrees with the dev key (admin pub seed + leaf
   constants are baked from the same ask). *)
let locate_kernel_message_bin () =
  let candidates =
    [
      Sys.getenv_opt "TZEL_KERNEL_MESSAGE_BIN";
      Option.map
        (fun r -> r // "target/debug/octez_kernel_message")
        (Sys.getenv_opt "TZEL_ROOT");
      Option.map
        (fun h -> h // "git/tzel/target/debug/octez_kernel_message")
        (Sys.getenv_opt "HOME");
    ]
  in
  match
    List.find_map
      (function Some p when Sys.file_exists p -> Some p | _ -> None)
      candidates
  with
  | Some p -> p
  | None ->
      Test.fail
        "[tzel] cannot find octez_kernel_message debug binary. Set \
         TZEL_KERNEL_MESSAGE_BIN or TZEL_ROOT, or build with `cargo build \
         -p tzel-rollup-kernel --bin octez_kernel_message`."

(* Locate the verified_bridge_fixture_message debug binary — same
   reasoning as locate_kernel_message_bin. We need its [metadata]
   subcommand to extract the four felts that go into the
   configure-verifier kernel message. *)
let locate_fixture_metadata_bin () =
  let candidates =
    [
      Sys.getenv_opt "TZEL_FIXTURE_METADATA_BIN";
      Option.map
        (fun r -> r // "target/debug/verified_bridge_fixture_message")
        (Sys.getenv_opt "TZEL_ROOT");
      Option.map
        (fun h ->
          h // "git/tzel/target/debug/verified_bridge_fixture_message")
        (Sys.getenv_opt "HOME");
    ]
  in
  match
    List.find_map
      (function Some p when Sys.file_exists p -> Some p | _ -> None)
      candidates
  with
  | Some p -> p
  | None ->
      Test.fail
        "[tzel] cannot find verified_bridge_fixture_message debug binary. \
         Set TZEL_FIXTURE_METADATA_BIN or TZEL_ROOT."

let locate_fixture_path () =
  let candidates =
    [
      Sys.getenv_opt "TZEL_BRIDGE_FIXTURE";
      Option.map
        (fun r ->
          r // "tezos/rollup-kernel/testdata/verified_bridge_flow.json")
        (Sys.getenv_opt "TZEL_ROOT");
      Option.map
        (fun h ->
          h
          // "git/tzel/tezos/rollup-kernel/testdata/verified_bridge_flow.json")
        (Sys.getenv_opt "HOME");
    ]
  in
  match
    List.find_map
      (function Some p when Sys.file_exists p -> Some p | _ -> None)
      candidates
  with
  | Some p -> p
  | None ->
      Test.fail
        "[tzel] cannot find verified_bridge_flow.json fixture. Set \
         TZEL_BRIDGE_FIXTURE or TZEL_ROOT."

(* Locate the [configure-tzel-kernel.sh] standalone bash helper that
   ports e2e-sandbox.sh's DAL chunking + dal-pointer pipeline. We
   shell out instead of porting to OCaml because the helper depends on
   python3 (for blake2s + JSON RPC), curl, octez-client — all already
   installed where tezt-cloud runs. *)
let locate_configure_kernel_script () =
  let candidates =
    [
      Sys.getenv_opt "TZEL_CONFIGURE_KERNEL_SCRIPT";
      Option.map
        (fun r ->
          r // "services/wallet/scripts/configure-tzel-kernel.sh")
        (Sys.getenv_opt "TZEL_INFRA_ROOT");
      Option.map
        (fun h ->
          h
          // "git/tzel-infra/services/wallet/scripts/configure-tzel-kernel.sh")
        (Sys.getenv_opt "HOME");
    ]
  in
  match
    List.find_map
      (function Some p when Sys.file_exists p -> Some p | _ -> None)
      candidates
  with
  | Some p -> p
  | None ->
      Test.fail
        "[tzel] cannot find configure-tzel-kernel.sh. Set \
         TZEL_CONFIGURE_KERNEL_SCRIPT or TZEL_INFRA_ROOT."

(* [configure_kernel] sends the two admin-signed kernel inbox messages
   ConfigureBridge + ConfigureVerifier so that the kernel will accept
   incoming tickets (deposit) and proofs (shield/send/unshield). Without
   these, every deposit op succeeds at the L1 level (ticket transferred
   to sr1) but the kernel rejects the inbox message and the rollup
   durable state stays empty — which manifests as "deposit still
   unconfirmed" forever. Mirrors e2e-sandbox.sh:1681-1690.

   The signed configure-* messages each carry a WOTS signature that
   puts the payload at ~10 KB, well above L1's 4 KB direct-inbox
   ceiling. So we can't [octez-client send smart rollup message
   hex:[...]] them directly; we publish via DAL and send a small
   dal-pointer in the inbox. Implementation lives in
   [services/wallet/scripts/configure-tzel-kernel.sh] (see TODO #12 in
   tzel-wallet-todo.md for the rationale). *)
let configure_kernel ~client ~src ~rollup_address ~bridge_ticketer
    ~node_endpoint ~dal_endpoint ~rollup_rpc_url ~protocol_hash =
  ignore client ;
  let script = locate_configure_kernel_script () in
  let kmb = locate_kernel_message_bin () in
  let fmb = locate_fixture_metadata_bin () in
  let fixture = locate_fixture_path () in
  let workdir = Temp.dir "configure-tzel-kernel" in
  toplog
    "[tzel] 5b. running configure-tzel-kernel.sh (this takes ~30-90s \
     for the DAL attestation polls)" ;
  let p =
    Process.spawn
      ~name:"configure-tzel-kernel"
      script
      [
        "--rollup-address"; rollup_address;
        "--bridge-ticketer"; bridge_ticketer;
        "--node-endpoint"; node_endpoint;
        "--dal-endpoint"; dal_endpoint;
        "--rollup-rpc-url"; rollup_rpc_url;
        "--client-dir"; Client.base_dir client;
        "--protocol-hash"; protocol_hash;
        "--source-alias"; src;
        "--kernel-message-bin"; kmb;
        "--fixture-metadata-bin"; fmb;
        "--fixture-path"; fixture;
        "--workdir"; workdir;
      ]
  in
  let* () = Process.check p in
  toplog "[tzel] 5b. configure-{bridge,verifier} dispatched + ingested" ;
  Lwt.return_unit

(* ─── init_tzel ──────────────────────────────────────────────────────── *)

let init_tzel ~cloud ~operator_agent ~proving_service_agent ~wallet_daemon_agent
    ~client ~node ~dal_node ~fundraiser ~network (cfg : tzel_configuration) :
    tzel_setup Lwt.t =
  (* State-file load: if present, reuse the baked artefacts and skip the
     fund+reveal / ticketer / rollup origination paths. *)
  let loaded_state =
    match cfg.state_file with
    | None -> None
    | Some path -> load_state_file path
  in

  (* 1. Operator key lifecycle ─────────────────────────────────────────── *)
  let* operator_key =
    match loaded_state with
    | Some s ->
        toplog "[tzel] 1. reusing operator key from state file (alias=%s)"
          cfg.source_alias ;
        let sk = Account.Unencrypted s.operator_sk in
        let* () =
          Client.import_secret_key client sk ~alias:cfg.source_alias
        in
        Client.show_address ~alias:cfg.source_alias client
    | None ->
        toplog "[tzel] 1. generating fresh operator tz1 key (alias=%s)"
          cfg.source_alias ;
        Client.gen_and_show_keys ~alias:cfg.source_alias client
  in
  let* () =
    match loaded_state with
    | Some _ ->
        (* Loaded key is already funded + revealed from a prior run. Top
           up fundraiser import for public networks so subsequent L1 ops
           can still be signed on its behalf if needed. *)
        (match network with
        | `Sandbox -> Lwt.return_unit
        | _ -> (
            match fundraiser with
            | None -> Lwt.return_unit
            | Some fundraiser_sk ->
                let* () =
                  Client.import_secret_key
                    client
                    (Unencrypted fundraiser_sk)
                    ~alias:"fundraiser"
                in
                Lwt.return_unit))
    | None ->
        fund_and_reveal_operator
          ~client
          ~fundraiser
          ~network
          ~operator_alias:operator_key.alias
          ~operator_pkh:operator_key.public_key_hash
          ~amount_tez:11_000
          (* 10 000 tez rollup stake + small margin for ticketer
             origination, reveal, and outbox-execute fees. *)
  in

  (* 2. Wallet bootstrap on wallet-daemon agent ────────────────────────── *)
  let wallet_dir = "/root/tzel-wallet" in
  let wallet_file = wallet_dir // "wallet.json" in
  let dal_fee_address_file = wallet_dir // "dal-fee-address.json" in
  let view_material_file = wallet_dir // "view-material.json" in
  (* Restore a previously-persisted operator wallet.json if available
     so accumulated fee notes survive across runs. The sibling lives at
     [operator_wallet_sibling cfg.state_file]. *)
  let restored_wallet =
    match cfg.state_file with
    | Some path when Sys.file_exists (operator_wallet_sibling path) ->
        Some (operator_wallet_sibling path)
    | _ -> None
  in
  toplog "[tzel] 2. bootstrapping wallet at %s%s" wallet_file
    (match restored_wallet with
    | Some p -> Format.sprintf " (restoring from %s)" p
    | None -> "") ;
  let* _ =
    agent_sh
      wallet_daemon_agent
      ~name:"wallet-mkdir"
      (Format.sprintf "mkdir -p %s" wallet_dir)
  in
  let* () =
    match restored_wallet with
    | Some local_path ->
        let* _ =
          Agent.copy
            wallet_daemon_agent
            ~source:local_path
            ~destination:wallet_file
        in
        Lwt.return_unit
    | None ->
        let* _ =
          agent_sh
            wallet_daemon_agent
            ~name:"wallet-init"
            (Format.sprintf "tzel-wallet --wallet %s init" wallet_file)
        in
        Lwt.return_unit
  in
  let* _ =
    agent_sh
      wallet_daemon_agent
      ~name:"wallet-receive"
      (Format.sprintf
         "tzel-wallet --wallet %s receive --json | jq .result.address > %s"
         wallet_file
         dal_fee_address_file)
  in
  let* _ =
    agent_sh
      wallet_daemon_agent
      ~name:"wallet-export-view"
      (Format.sprintf
         "tzel-wallet --wallet %s export-view --out %s"
         wallet_file
         view_material_file)
  in
  (* On a fresh init, snapshot the wallet.json back to the sibling
     file next to state.json so subsequent runs reuse the same seed. *)
  let* () =
    match (cfg.state_file, restored_wallet) with
    | Some path, None ->
        let dst = operator_wallet_sibling path in
        let* () =
          Agent.scp
            wallet_daemon_agent
            ~is_directory:false
            ~source:wallet_file
            ~destination:dst
            `FromRunner
        in
        toplog "[tzel] 2. persisted operator wallet to %s" dst ;
        Lwt.return_unit
    | _ -> Lwt.return_unit
  in

  (* The operator agent also needs the view-material file. Pull it from
     the wallet-daemon agent via the orchestrator, then upload to the
     operator agent. Path on operator: same shape, /root/tzel-operator. *)
  let operator_state_dir = "/root/tzel-operator" in
  let operator_view_material = operator_state_dir // "view-material.json" in
  toplog "[tzel] 2b. relaying view-material to operator agent" ;
  let* _ =
    agent_sh
      operator_agent
      ~name:"operator-mkdir"
      (Format.sprintf "mkdir -p %s" operator_state_dir)
  in
  let local_view_tmp = Temp.file "tzel-view-material.json" in
  let* () =
    Agent.scp
      wallet_daemon_agent
      ~is_directory:false
      ~source:view_material_file
      ~destination:local_view_tmp
      `FromRunner
  in
  let* _ =
    Agent.copy
      operator_agent
      ~source:local_view_tmp
      ~destination:operator_view_material
  in

  (* 3. Originate bridge ticketer ─────────────────────────────────────── *)
  let preloaded_ticketer =
    match loaded_state with
    | Some s -> Some s.bridge_ticketer
    | None -> cfg.bridge_ticketer
  in
  let* bridge_ticketer =
    match preloaded_ticketer with
    | Some kt1 ->
        toplog "[tzel] 3. using pre-originated bridge ticketer %s" kt1 ;
        Lwt.return kt1
    | None ->
        let* script = locate_ticketer_script ~agent:operator_agent in
        toplog
          "[tzel] 3. originating bridge ticketer from operator (script=%s)"
          script ;
        let* kt1 =
          Client.originate_contract
            ~alias:"tzel_bridge_ticketer"
            ~amount:Tez.zero
            ~src:operator_key.alias
            ~prg:script
            ~init:"Unit"
            ~burn_cap:(Tez.of_int 1)
            client
        in
        let* () = Lwt_unix.sleep 10.0 in
        toplog "[tzel] 3. bridge ticketer = %s" kt1 ;
        Lwt.return kt1
  in

  (* 4. Originate rollup ──────────────────────────────────────────────── *)
  let locate_kernel_wasm () =
    let candidates =
      [
        Sys.getenv_opt "TZEL_ROLLUP_KERNEL";
        Option.map
          (fun r ->
            r // "target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm")
          (Sys.getenv_opt "TZEL_ROOT");
        Option.map
          (fun h ->
            h
            // "git/tzel/target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm")
          (Sys.getenv_opt "HOME");
      ]
    in
    List.find_map
      (function
        | Some p when Sys.file_exists p -> Some p
        | _ -> None)
      candidates
  in
  (* 5a. Provision operator-side client + rollup-node handle first so we
     know its on-agent data_dir — the preimages must live under
     [<data_dir>/wasm_2_0_0/<hash>] for the reveal machinery to find
     them when the node starts. *)
  toplog "[tzel] 5. creating operator-side client + importing key" ;
  let* operator_client =
    Client.Agent.create
      ~endpoint:(Client.Node node)
      operator_agent
  in
  let* _ =
    agent_sh
      operator_agent
      ~name:"operator-client-mkdir"
      (Format.sprintf "mkdir -p %s" (Client.base_dir operator_client))
  in
  let* () =
    Client.import_secret_key
      operator_client
      operator_key.secret_key
      ~alias:operator_key.alias
  in
  let* rollup_node =
    Sc_rollup_node.Agent.create
      ~name:"tzel-rollup-node"
      ~base_dir:(Client.base_dir operator_client)
      ~kind:"wasm_2_0_0"
      ~default_operator:operator_key.alias
      ~operators:[(Sc_rollup_node.Operating, operator_key.alias)]
      ?dal_node
      cloud
      operator_agent
      Sc_rollup_node.Operator
      node
  in

  (* 4. Originate (or reuse) rollup. Preimages must be staged into the
     rollup-node's on-agent data-dir in BOTH the fresh-origination and
     the reuse paths, because the running node needs them to install
     the kernel on startup. *)
  let preloaded_rollup =
    match loaded_state with
    | Some s -> Some s.rollup_address
    | None -> cfg.rollup_address
  in
  let* boot_sector, needs_origination =
    match locate_kernel_wasm () with
    | None ->
        if Option.is_some preloaded_rollup then
          (* Reusing an sr1 and the caller did not provide the kernel:
             the operator-mode rollup-node will fail to boot without
             preimages. Be explicit. *)
          Test.fail
            "[tzel] reusing a pre-existing rollup still requires the kernel \
             wasm so the rollup-node can stage its preimages. Set \
             TZEL_ROLLUP_KERNEL / TZEL_ROOT / put it at \
             $HOME/git/tzel/target/wasm32-unknown-unknown/release/tzel_rollup_kernel.wasm."
        else
          Test.fail
            "[tzel] fresh rollup origination needs the kernel wasm at \
             $TZEL_ROLLUP_KERNEL / $TZEL_ROOT / $HOME/git/tzel/target/…. \
             Set one of these env vars, or pass --tzel-rollup-address with \
             a pre-existing sr1."
    | Some kernel_wasm ->
        toplog "[tzel] 4. staging rollup preimages from kernel %s" kernel_wasm ;
        let local_staging = Temp.dir "tzel-rollup-staging" in
        let local_preimages_dir =
          Filename.concat local_staging "wasm_2_0_0"
        in
        Sys.mkdir local_preimages_dir 0o755 ;
        let* {Sc_rollup_helpers.boot_sector; _} =
          Sc_rollup_helpers.prepare_installer_kernel
            ~preimages_dir:local_preimages_dir
            (Uses.make ~tag:"tzel_rollup_kernel" ~path:kernel_wasm ())
        in
        let remote_data_dir = Sc_rollup_node.data_dir rollup_node in
        let* _ =
          agent_sh
            operator_agent
            ~name:"tzel-rollup-data-mkdir"
            (Format.sprintf "mkdir -p %s" remote_data_dir)
        in
        let* () =
          Agent.scp
            operator_agent
            ~is_directory:true
            ~source:local_preimages_dir
            ~destination:remote_data_dir
            `ToRunner
        in
        Lwt.return (boot_sector, Option.is_none preloaded_rollup)
  in
  let* rollup_address =
    match preloaded_rollup with
    | Some sr1 ->
        toplog "[tzel] 4. using pre-originated rollup %s" sr1 ;
        Lwt.return sr1
    | None ->
        let _ = needs_origination in
        let* sr1 =
          Client.Sc_rollup.originate
            ~wait:"1"
            ~alias:"tzel"
            ~src:operator_key.alias
            ~kind:"wasm_2_0_0"
            ~parameters_ty:"(pair bytes (ticket (pair nat (option bytes))))"
            ~boot_sector
            ~burn_cap:(Tez.of_int 999)
            client
        in
        toplog "[tzel] 4. rollup originated at %s" sr1 ;
        Lwt.return sr1
  in
  (* Persist newly-baked artefacts for reuse next run. *)
  (match (cfg.state_file, loaded_state) with
  | Some path, None ->
      let sk_str =
        match operator_key.secret_key with
        | Account.Unencrypted s -> s
        | _ ->
            Test.fail
              "[tzel] cannot persist non-unencrypted operator secret key to \
               state file; use an unencrypted edsk."
      in
      save_state_file
        path
        {
          operator_sk = sk_str;
          bridge_ticketer;
          rollup_address;
        } ;
      toplog "[tzel] persisted state to %s" path
  | _, _ -> ()) ;

  toplog "[tzel] 5. starting rollup-node on operator agent (rollup=%s)"
    rollup_address ;
  let* () =
    let extra_args : Sc_rollup_node.argument list =
      let base = [Sc_rollup_node.Acl_allow_all; Sc_rollup_node.No_degraded] in
      match dal_node with
      | None -> base
      | Some dn -> Sc_rollup_node.Dal_node dn :: base
    in
    Sc_rollup_node.run
      ~event_level:`Notice
      rollup_node
      rollup_address
      extra_args
  in
  let* () = Sc_rollup_node.wait_for_ready rollup_node in
  let rollup_endpoint = Sc_rollup_node.endpoint rollup_node in
  toplog "[tzel] 5. rollup-node ready at %s" rollup_endpoint ;

  (* 5b. Configure the kernel — without ConfigureBridge + ConfigureVerifier
     the kernel rejects every deposit + shield/send/unshield, durable state
     stays empty, and the daemon's deposit_confirmed heuristic loops forever. *)
  let l1_node_endpoint_5b =
    match Client.mode_to_endpoint (Client.get_mode client) with
    | Some e -> Client.string_of_endpoint e
    | None -> "http://127.0.0.1:8732"
  in
  let dal_node_endpoint_5b =
    match dal_node with
    | Some dn -> Dal_node.rpc_endpoint dn
    | None ->
        Test.fail
          "[tzel] step 5b needs a DAL node; spawn the bootstrap DAL \
           node before calling init_tzel."
  in
  let protocol_hash_5b = Protocol.hash (Network.default_protocol network) in
  let* () =
    configure_kernel
      ~client:operator_client
      ~src:operator_key.alias
      ~rollup_address
      ~bridge_ticketer
      ~node_endpoint:l1_node_endpoint_5b
      ~dal_endpoint:dal_node_endpoint_5b
      ~rollup_rpc_url:rollup_endpoint
      ~protocol_hash:protocol_hash_5b
  in
  Cloud.service_register
    ~name:"tzel-rollup-node"
    ~executable:"octez-smart-rollup-node"
    ~on_shutdown:
      [
        (fun () ->
          toplog "[tzel] shutting down tzel-rollup-node" ;
          Lwt.catch
            (fun () -> Sc_rollup_node.terminate rollup_node)
            (fun _ -> Lwt.return_unit));
      ]
    operator_agent ;

  (* 6. Start proving-service ─────────────────────────────────────────── *)
  let ps_port = Agent.next_available_port proving_service_agent in
  let ps_endpoint =
    Format.sprintf
      "http://%s:%d"
      (agent_host proving_service_agent)
      ps_port
  in
  toplog "[tzel] 6. starting proving-service on %s" ps_endpoint ;
  let* proving_service =
    spawn_daemon
      ~cloud
      ~agent:proving_service_agent
      ~name:"tzel-proving-service"
      ~bin:"/usr/local/bin/tzel-proving-service"
      ~args:[]
      ~env:
        [
          ("TZEL_BIND", Format.sprintf "0.0.0.0:%d" ps_port);
          ("TZEL_REPROVE_PATH", "/usr/local/bin/reprove");
          ("TZEL_PROGRAMS_DIR", "/usr/local/share/tzel-executables");
        ]
      ~endpoint:ps_endpoint
  in
  let* () =
    wait_for_http
      ~timeout:120
      ~name:"proving-service /healthz"
      (ps_endpoint ^ "/healthz")
  in

  (* 7. Start operator ────────────────────────────────────────────────── *)
  let bearer_token =
    match cfg.operator_bearer_token with
    | Some t -> t
    | None -> public_bearer_token
  in
  let bearer_file = operator_state_dir // "bearer.token" in
  let* _ =
    agent_sh
      operator_agent
      ~name:"operator-write-token"
      (Format.sprintf
         "printf %%s %s > %s && chmod 600 %s"
         (Filename.quote bearer_token)
         bearer_file
         bearer_file)
  in
  let op_port = Agent.next_available_port operator_agent in
  let operator_endpoint =
    Format.sprintf "http://%s:%d" (agent_host operator_agent) op_port
  in
  (* For L1 / DAL endpoints, use the client's connected endpoint. *)
  let endpoint_of_client =
    match Client.mode_to_endpoint (Client.get_mode client) with
    | Some e -> Client.string_of_endpoint e
    | None -> "http://127.0.0.1:8732"
  in
  let l1_node_endpoint = endpoint_of_client in
  (* DAL node endpoint — mandatory for the operator to compute/submit
     DAL-fee metadata. Falls back to the L1 endpoint if no DAL node
     was run (pathological; the operator will reject startup). *)
  let dal_node_endpoint =
    match dal_node with
    | Some dn -> Dal_node.rpc_endpoint dn
    | None ->
        toplog
          "[tzel] warning: no DAL node attached to bootstrap; operator \
           will likely reject startup" ;
        l1_node_endpoint
  in
  (* Protocol hash — derived from --network's default protocol so the
     operator uses the right --octez-protocol flag. *)
  let octez_protocol_hash = Protocol.hash (Network.default_protocol network) in
  toplog "[tzel] 7. starting operator on %s (proto=%s dal=%s)"
    operator_endpoint
    octez_protocol_hash
    dal_node_endpoint ;
  let* operator =
    spawn_daemon
      ~cloud
      ~agent:operator_agent
      ~name:"tzel-operator"
      ~bin:"/usr/local/bin/tzel-operator"
      ~args:
        [
          "--listen";
          Format.sprintf "0.0.0.0:%d" op_port;
          "--source-alias";
          operator_key.alias;
          "--state-dir";
          operator_state_dir;
          "--octez-client-bin";
          "/usr/local/bin/octez-client";
          (* Same gotcha as the wallet-daemon's --octez-client-dir
             (see step 8): tzel-operator runs inside operator_agent and
             spawns octez-client against this path, so it must be the
             operator-agent-side client dir we set up at step 5. *)
          "--octez-client-dir";
          Client.base_dir operator_client;
          "--octez-node-endpoint";
          l1_node_endpoint;
          "--dal-node-endpoint";
          dal_node_endpoint;
          "--octez-protocol";
          octez_protocol_hash;
          "--required-dal-fee";
          string_of_int cfg.dal_fee;
          "--dal-fee-view-material";
          operator_view_material;
          "--dal-fee-address-index";
          "0";
          "--bearer-token-file";
          bearer_file;
        ]
      ~env:[]
      ~endpoint:operator_endpoint
  in
  (* Operator's /healthz may not exist in every build; probe "/" or "/healthz"
     lenient. *)
  let* () =
    Lwt.catch
      (fun () ->
        wait_for_http
          ~timeout:60
          ~name:"operator /healthz"
          (operator_endpoint ^ "/healthz"))
      (fun _ ->
        wait_for_http ~timeout:60 ~name:"operator /" (operator_endpoint ^ "/"))
  in

  (* Steps 8 + 9 (profile init-shadownet + wallet-daemon spawn) only
     fire in smoke-test mode. In default --tzel deploy mode the user
     runs their wallet locally via the curl-pipe-sh installer, so the
     cloud-side daemon is redundant. *)
  toplog "[tzel] 8/9. %s wallet-daemon (smoke_test=%b)"
    (if cfg.smoke_test then "spawning" else "skipping")
    cfg.smoke_test ;
  let* wallet_daemon =
    if not cfg.smoke_test then Lwt.return_none
    else begin
      (* 8. tzel-wallet profile init-shadownet ─────────────────────── *)
      (* Provision a client on the wallet-daemon agent with the operator
         sk imported. Its base_dir gets baked into wallet.json as
         [octez_client_dir]; the daemon's subprocess runner then passes
         [--base-dir <this>] to every [tzel-wallet deposit/shield/…] call. *)
      toplog "[tzel] 8a. creating wallet-daemon-side client + importing key" ;
      let* wd_client =
        Client.Agent.create ~endpoint:(Client.Node node) wallet_daemon_agent
      in
      let wd_client_base_dir = Client.base_dir wd_client in
      let* _ =
        agent_sh
          wallet_daemon_agent
          ~name:"wd-client-mkdir"
          (Format.sprintf "mkdir -p %s" wd_client_base_dir)
      in
      let* () =
        Client.import_secret_key
          wd_client
          operator_key.secret_key
          ~alias:operator_key.alias
      in
      toplog "[tzel] 8. writing wallet profile (init-shadownet)" ;
      let init_profile_args =
        [
          "tzel-wallet";
          "--wallet";
          wallet_file;
          "profile";
          "init-shadownet";
          "--rollup-node-url";
          rollup_endpoint;
          "--rollup-address";
          rollup_address;
          "--bridge-ticketer";
          bridge_ticketer;
          "--dal-fee";
          string_of_int cfg.dal_fee;
          "--dal-fee-address";
          dal_fee_address_file;
          "--operator-url";
          operator_endpoint;
          "--operator-bearer-token";
          bearer_token;
          "--source-alias";
          operator_key.alias;
          "--public-account";
          operator_key.public_key_hash;
          (* CRITICAL: [--octez-client-dir] is read by the wallet-daemon at
             deposit/shield/unshield/withdraw time to sign L1 ops via
             octez-client. It must point at a directory that exists ON THE
             WALLET-DAEMON AGENT with the operator sk imported — using the
             orchestrator's [Client.base_dir client] gets baked into
             wallet.json and then fails with "Specified --base-dir does not
             exist" when the daemon tries to use it. We create a dedicated
             client on [wallet_daemon_agent] above. *)
          "--octez-client-dir";
          wd_client_base_dir;
          "--octez-node-endpoint";
          l1_node_endpoint;
          "--octez-client-bin";
          "/usr/local/bin/octez-client";
          "--octez-protocol";
          octez_protocol_hash;
          "--burn-cap";
          "1";
          "--force";
        ]
      in
      let* _ =
        agent_sh
          wallet_daemon_agent
          ~name:"wallet-profile-init"
          (String.concat " " (List.map Filename.quote init_profile_args))
      in

      (* 9. Start wallet-daemon ───────────────────────────────────── *)
      let wd_port = Agent.next_available_port wallet_daemon_agent in
      let wd_endpoint =
        Format.sprintf "http://%s:%d" (agent_host wallet_daemon_agent) wd_port
      in
      toplog "[tzel] 9. starting wallet-daemon on %s" wd_endpoint ;
      let* wd =
        spawn_daemon
          ~cloud
          ~agent:wallet_daemon_agent
          ~name:"tzel-wallet-daemon"
          ~bin:"/usr/local/bin/tzel-wallet-daemon"
          ~args:[]
          ~env:
            [
              ("TZEL_WALLET_BIND", Format.sprintf "0.0.0.0:%d" wd_port);
              ("TZEL_WALLET_BIN", "/usr/local/bin/tzel-wallet");
              ("TZEL_WALLET_PATH", wallet_file);
              ("TZEL_WALLET_REPROVE_BIN_PATH", "/usr/local/bin/reprove");
              ("TZEL_PROVING_SERVICE_URL", ps_endpoint);
              ("TZEL_ROLLUP_RPC_URL", rollup_endpoint);
              (* Surface subprocess stderr on failure — see the matching
                 `warn!("cli subprocess failed", ...)` in runner.rs. *)
              ("RUST_LOG", "info,tzel_wallet_daemon=debug");
            ]
          ~endpoint:wd_endpoint
      in
      let* () =
        wait_for_http
          ~timeout:60
          ~name:"wallet-daemon /healthz"
          (wd_endpoint ^ "/healthz")
      in
      Lwt.return_some wd
    end
  in

  (* 10. shutdown callbacks — registered inside spawn_daemon. *)

  (* Fetch chain-id for the info block. *)
  let* chain_id =
    let* raw =
      let*? p = Curl.get_raw (l1_node_endpoint ^ "/chains/main/chain_id") in
      Process.check_and_read_stdout p
    in
    (* chain_id endpoint returns a JSON string literal "NetXxxx"; strip quotes
       and whitespace. *)
    let trimmed = String.trim raw in
    let trimmed =
      if
        String.length trimmed >= 2
        && trimmed.[0] = '"'
        && trimmed.[String.length trimmed - 1] = '"'
      then String.sub trimmed 1 (String.length trimmed - 2)
      else trimmed
    in
    Lwt.return trimmed
  in

  Lwt.return
    {
      operator;
      proving_service;
      wallet_daemon;
      bridge_ticketer;
      rollup_address;
      operator_key;
      wallet_dir;
      rollup_endpoint;
      l1_node_endpoint;
      chain_id;
      wallet_daemon_agent;
      wallet_file;
    }

(* ─── 6-op flow driver ───────────────────────────────────────────────── *)

(* The flow driver only fires under [--tzel-smoke-test], where the
   wallet_daemon field is guaranteed [Some]. We unwrap eagerly with a
   clear error so callers don't have to thread the [option] around. *)
let require_wallet_daemon (setup : tzel_setup) : daemon_handle =
  match setup.wallet_daemon with
  | Some wd -> wd
  | None ->
      Test.fail
        "[tzel flow] no wallet-daemon spawned — run with --tzel-smoke-test"

(* HTTP helpers against the wallet-daemon. We go through the
   wallet-daemon agent's docker to reach the daemon — curl is already
   installed there, and this works regardless of where the daemon is
   bound. Takes a raw JSON string body. *)
let api_post_str (setup : tzel_setup) ~path ~body_str : JSON.t Lwt.t =
  let url = daemon_endpoint (require_wallet_daemon setup) ^ path in
  let cmd =
    Format.sprintf
      "curl -sSf -H 'Content-Type: application/json' -X POST --data %s %s"
      (Filename.quote body_str)
      (Filename.quote url)
  in
  let* stdout = agent_sh setup.wallet_daemon_agent ~name:"api-post" cmd in
  Lwt.return (JSON.parse ~origin:path stdout)

let api_get (setup : tzel_setup) ~path : JSON.t Lwt.t =
  let url = daemon_endpoint (require_wallet_daemon setup) ^ path in
  let cmd = Format.sprintf "curl -sSf %s" (Filename.quote url) in
  let* stdout = agent_sh setup.wallet_daemon_agent ~name:"api-get" cmd in
  Lwt.return (JSON.parse ~origin:path stdout)

(* Poll /api/jobs/<id>?wait=30 until terminal or timeout. Returns the
   final job JSON document. *)
let long_poll_job setup ~job_id ~timeout_s : JSON.t Lwt.t =
  let deadline = Unix.gettimeofday () +. float_of_int timeout_s in
  let rec loop () =
    if Unix.gettimeofday () > deadline then
      Test.fail "[tzel flow] long-poll timed out for job %s" job_id ;
    let* resp =
      Lwt.catch
        (fun () ->
          let* j =
            api_get setup ~path:(Format.sprintf "/api/jobs/%s?wait=30" job_id)
          in
          Lwt.return_some j)
        (fun _ -> Lwt.return_none)
    in
    match resp with
    | None ->
        let* () = Lwt_unix.sleep 1.0 in
        loop ()
    | Some j ->
        let status =
          try JSON.(j |-> "status" |> as_string) with _ -> "unknown"
        in
        if
          status = "done" || status = "failed" || status = "canceled"
        then Lwt.return j
        else loop ()
  in
  loop ()

let assert_job_succeeded ~step (j : JSON.t) =
  let status =
    try JSON.(j |-> "status" |> as_string) with _ -> "unknown"
  in
  if status <> "done" then
    Test.fail
      "[tzel flow] %s: job status=%s body=%s"
      step
      status
      (JSON.encode j)
  else toplog "[tzel flow] %s: done" step

let run_bridge_flow (setup : tzel_setup) ~client : unit Lwt.t =
  ignore client ;
  let endpoint = daemon_endpoint (require_wallet_daemon setup) in
  toplog "[tzel flow] driving 6-op flow against %s" endpoint ;

  (* Step 1: deposit prepare (autonomous mode — no Temple). Amount
     100 ꜩ = 100_000_000 mutez. *)
  toplog "[tzel flow] === 1. deposit prepare ===" ;
  let* resp =
    api_post_str
      setup
      ~path:"/api/deposit/prepare"
      ~body_str:{|{"amount":100000000,"prepare_only":false}|}
  in
  let job_id =
    try JSON.(resp |-> "job_id" |> as_string) with _ -> ""
  in
  let* deposit_final =
    if job_id = "" then Lwt.return resp
    else long_poll_job setup ~job_id ~timeout_s:600
  in
  assert_job_succeeded ~step:"deposit prepare" deposit_final ;
  let deposit_id =
    try JSON.(deposit_final |-> "result" |-> "deposit_id" |> as_string)
    with _ -> (
      try JSON.(resp |-> "deposit_id" |> as_string) with _ -> "")
  in
  if deposit_id = "" then
    Test.fail "[tzel flow] could not recover deposit_id" ;
  toplog "[tzel flow] deposit_id = %s" deposit_id ;

  (* Wait for deposit to be visible on the rollup-side balance. *)
  toplog "[tzel flow] waiting for deposit visibility on rollup…" ;
  let deposit_key_hex =
    let raw = Format.sprintf "deposit:%s" deposit_id in
    let `Hex s = Hex.of_string raw in
    s
  in
  let durable_url =
    Format.sprintf
      "%s/global/block/head/durable/wasm_2_0_0/value?key=/tzel/v1/state/balances/by-key/%s"
      setup.rollup_endpoint
      deposit_key_hex
  in
  let rec wait_deposit_visible i =
    if i >= 120 then
      Test.fail "[tzel flow] deposit never became visible on rollup"
    else
      let* () =
        Lwt.catch
          (fun () ->
            let*? p = Curl.get_raw durable_url in
            let* _ = Process.wait p in
            Lwt.return_unit)
          (fun _ -> Lwt.return_unit)
      in
      let* () = Lwt_unix.sleep 5.0 in
      wait_deposit_visible (i + 1)
  in
  let* () =
    Lwt.catch
      (fun () -> wait_deposit_visible 0)
      (fun _ -> Lwt.return_unit)
  in

  (* Step 2: shield. *)
  toplog "[tzel flow] === 2. shield ===" ;
  let shield_body =
    Format.sprintf
      {|{"deposit_id":"%s","amount":3000000}|}
      deposit_id
  in
  let* resp =
    api_post_str setup ~path:"/api/shield" ~body_str:shield_body
  in
  let shield_job_id = JSON.(resp |-> "job_id" |> as_string) in
  let* shield_final =
    long_poll_job setup ~job_id:shield_job_id ~timeout_s:900
  in
  assert_job_succeeded ~step:"shield" shield_final ;

  (* Sync so the shielded note becomes spendable. *)
  let* _ = api_post_str setup ~path:"/api/sync" ~body_str:"{}" in
  let* () = Lwt_unix.sleep 10.0 in

  (* Step 3: send (self-transfer). Need a fresh PaymentAddress. *)
  toplog "[tzel flow] === 3. send (self-transfer) ===" ;
  let send_recipient_file = setup.wallet_dir // "send-recipient.json" in
  let* _ =
    agent_sh
      setup.wallet_daemon_agent
      ~name:"wallet-receive-send"
      (Format.sprintf
         "tzel-wallet --wallet %s receive --json | jq .result.address > %s"
         setup.wallet_file
         send_recipient_file)
  in
  let send_body =
    Format.sprintf {|{"to":"%s","amount":1000000}|} send_recipient_file
  in
  let* resp = api_post_str setup ~path:"/api/send" ~body_str:send_body in
  let send_job_id = JSON.(resp |-> "job_id" |> as_string) in
  let* send_final = long_poll_job setup ~job_id:send_job_id ~timeout_s:900 in
  assert_job_succeeded ~step:"send" send_final ;
  let* _ = api_post_str setup ~path:"/api/sync" ~body_str:"{}" in
  let* () = Lwt_unix.sleep 10.0 in

  (* Step 4: unshield. *)
  toplog "[tzel flow] === 4. unshield ===" ;
  let unshield_body =
    Format.sprintf
      {|{"amount":500000,"recipient":"%s"}|}
      setup.operator_key.public_key_hash
  in
  let* resp =
    api_post_str setup ~path:"/api/unshield" ~body_str:unshield_body
  in
  let unshield_job_id = JSON.(resp |-> "job_id" |> as_string) in
  let* unshield_final =
    long_poll_job setup ~job_id:unshield_job_id ~timeout_s:900
  in
  assert_job_succeeded ~step:"unshield" unshield_final ;
  let* _ = api_post_str setup ~path:"/api/sync" ~body_str:"{}" in
  let* () = Lwt_unix.sleep 10.0 in

  (* Step 5: withdraw. *)
  toplog "[tzel flow] === 5. withdraw ===" ;
  let withdraw_body =
    Format.sprintf
      {|{"amount":250000,"recipient":"%s"}|}
      setup.operator_key.public_key_hash
  in
  let* resp =
    api_post_str setup ~path:"/api/withdraw" ~body_str:withdraw_body
  in
  let withdraw_job_id = JSON.(resp |-> "job_id" |> as_string) in
  let* withdraw_final =
    long_poll_job setup ~job_id:withdraw_job_id ~timeout_s:900
  in
  assert_job_succeeded ~step:"withdraw" withdraw_final ;

  (* Step 6: wait for outbox cementation, then prepare + execute on L1. *)
  toplog "[tzel flow] === 6. outbox cementation + execute ===" ;
  let rec wait_outbox_cemented deadline =
    if Unix.gettimeofday () > deadline then
      Test.fail "[tzel flow] outbox never cemented within 15 min" ;
    let* outbox = api_get setup ~path:"/api/outbox" in
    let entries =
      try JSON.(outbox |-> "outbox" |> as_list) with _ -> []
    in
    match entries with
    | [] ->
        let* () = Lwt_unix.sleep 10.0 in
        wait_outbox_cemented deadline
    | e :: _ ->
        let cemented =
          try JSON.(e |-> "cemented" |> as_bool) with _ -> false
        in
        if cemented then
          let id = JSON.(e |-> "id" |> as_string) in
          Lwt.return id
        else
          let* () = Lwt_unix.sleep 10.0 in
          wait_outbox_cemented deadline
  in
  let deadline_15min = Unix.gettimeofday () +. 900. in
  let* outbox_id = wait_outbox_cemented deadline_15min in
  toplog "[tzel flow] outbox_id = %s (cemented)" outbox_id ;

  let* prepare_resp =
    api_post_str
      setup
      ~path:(Format.sprintf "/api/outbox/%s/prepare" outbox_id)
      ~body_str:"{}"
  in
  let commitment_hash =
    try JSON.(prepare_resp |-> "commitment_hash" |> as_string) with _ -> ""
  in
  let output_proof =
    try JSON.(prepare_resp |-> "output_proof" |> as_string) with _ -> ""
  in
  let rollup_address =
    try JSON.(prepare_resp |-> "rollup_address" |> as_string)
    with _ -> setup.rollup_address
  in
  if commitment_hash = "" || output_proof = "" then
    Test.fail "[tzel flow] prepare response missing commitment/proof: %s"
      (JSON.encode prepare_resp) ;
  toplog
    "[tzel flow] outbox-execute: sr=%s commitment=%s proof_bytes=%d"
    rollup_address
    commitment_hash
    (String.length output_proof) ;
  (* Invoke octez-client execute outbox message. *)
  let* exec_out =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "execute";
        "outbox";
        "message";
        "of";
        "smart";
        "rollup";
        rollup_address;
        "from";
        setup.operator_key.alias;
        "for";
        "commitment";
        "hash";
        commitment_hash;
        "and";
        "output";
        "proof";
        output_proof;
        "--burn-cap";
        "10";
      ]
    |> Process.check_and_read_stdout
  in
  toplog "[tzel flow] octez-client execute outbox message: OK" ;
  let op_hash =
    try
      let re = Str.regexp "o[a-zA-Z0-9]\\{50,\\}" in
      let _ = Str.search_forward re exec_out 0 in
      Str.matched_string exec_out
    with Not_found -> ""
  in
  if op_hash = "" then
    Test.fail "[tzel flow] could not extract L1 op-hash from:\n%s" exec_out ;
  toplog "[tzel flow] outbox-execute op_hash = %s" op_hash ;
  let* () = Lwt_unix.sleep 10.0 in
  let* _ =
    api_post_str
      setup
      ~path:(Format.sprintf "/api/outbox/%s/executed" outbox_id)
      ~body_str:
        (Format.sprintf {|{"l1_op_hash":"%s"}|} op_hash)
  in
  toplog "[tzel flow] === PASS — full 6-op flow completed ===" ;
  Lwt.return_unit

(* ─── Temple info block ──────────────────────────────────────────────── *)

let emit_temple_info_block (setup : tzel_setup) ~client : unit Lwt.t =
  ignore client ;
  let daemon_line =
    match setup.wallet_daemon with
    | Some wd -> Format.sprintf "  Daemon:        %s\n" (daemon_endpoint wd)
    | None ->
        "  Daemon:        (not spawned — run `curl … | sh` locally to install)\n"
  in
  Log.info
    "======================================================\n\
     tzel-cloud is up. Temple setup block for manual testing:\n\
    \  Sandbox RPC:   %s\n\
    \  Chain ID:      %s\n\
    \  Bridge:        %s\n\
    \  Rollup:        %s\n\
    \  Operator:      %s\n\
     %s\
    \  Proving:       %s\n\n\
     Temple setup:\n\
    \  RPC:    %s\n\
    \  Chain ID: %s\n\
     Paste the RPC+chain-id into Temple's custom networks.\n\
     ======================================================"
    setup.l1_node_endpoint
    setup.chain_id
    setup.bridge_ticketer
    setup.rollup_address
    setup.operator_key.public_key_hash
    daemon_line
    (daemon_endpoint setup.proving_service)
    setup.l1_node_endpoint
    setup.chain_id ;
  Lwt.return_unit
