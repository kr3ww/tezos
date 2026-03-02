(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type history_mode = Archive | Rolling of int | Full of int

type tez_contract = {address : string; path : string; initial_storage : string}

type l2_setup = {
  l2_chain_id : int;
  l2_chain_family : string;
  world_state_path : string option;
  eth_bootstrap_accounts : string list option;
  tez_bootstrap_accounts : Account.key list option;
  tez_bootstrap_contracts : tez_contract list option;
  sequencer_pool_address : string option;
  minimum_base_fee_per_gas : Wei.t option;
  da_fee_per_byte : Wei.t option;
  maximum_gas_per_transaction : int64 option;
}

type rpc_server = Resto | Dream

(** [update_or_create_json ~origin key f json] is equivalent to
    [JSON.update key f json] but [json] can be [Null] in which case an
    object is created *)
let update_or_create_json ~origin key f json =
  JSON.update
    key
    (fun json ->
      let json =
        if JSON.is_null json then JSON.annotate ~origin (`O []) else json
      in
      f json)
    json

let json_put ~name value_json json =
  JSON.put
    (name, JSON.annotate ~origin:"evm_node.config_patch" @@ value_json)
    json

let conditional_json_put ~name cond value_json json =
  if cond then json_put ~name value_json json else json

let conditional_json_put_default ~name cond value_json ~default json =
  json_put ~name (if cond then value_json else default) json

let optional_json_put ~name v f json =
  match v with None -> json | Some v -> json_put ~name (f v) json

let json_update_experimental_feature f config =
  update_or_create_json ~origin:"config_update" "experimental_features" f config

let patch_with_experimental_feature ?(drop_duplicate_when_injection = false)
    ?(blueprints_publisher_order_enabled = false) ?(next_wasm_runtime = true)
    ?rpc_server ?spawn_rpc ?periodic_snapshot_path ?l2_chains
    ?preconfirmation_stream_enabled () =
  json_update_experimental_feature @@ fun json ->
  conditional_json_put
    drop_duplicate_when_injection
    ~name:"drop_duplicate_on_injection"
    (`Bool true)
    json
  |> conditional_json_put
       blueprints_publisher_order_enabled
       ~name:"blueprints_publisher_order_enabled"
       (`Bool true)
  |> conditional_json_put
       next_wasm_runtime
       ~name:"next_wasm_runtime"
       (`Bool true)
  |> optional_json_put ~name:"rpc_server" rpc_server (function
       | Resto -> `String "resto"
       | Dream -> `String "dream")
  |> optional_json_put spawn_rpc ~name:"spawn_rpc" (fun port ->
         `O [("protected_port", `Float (float_of_int port))])
  |> optional_json_put
       ~name:"periodic_snapshot_path"
       periodic_snapshot_path
       (fun path -> `String path)
  |> optional_json_put ~name:"l2_chains" l2_chains (fun l2_chains ->
         `A
           (List.map
              (fun {l2_chain_id; l2_chain_family; _} ->
                `O
                  [
                    ("chain_id", `String (string_of_int l2_chain_id));
                    ("chain_family", `String l2_chain_family);
                  ])
              l2_chains))
  |> optional_json_put
       preconfirmation_stream_enabled
       ~name:"preconfirmation_stream_enabled"
       (fun bool -> `Bool bool)

let patch_websockets_if_enabled ?max_message_length ?(monitor_heartbeat = true)
    ?rate_limit =
  JSON.update "websockets" @@ fun json ->
  if JSON.is_null json then json
  else
    optional_json_put
      max_message_length
      ~name:"max_message_length"
      (fun max -> `Float (float_of_int max))
      json
    (* Monitor websocket connections with frequent heartbeats and small timeout
       for the tests. *)
    |> conditional_json_put_default
         monitor_heartbeat
         ~name:"monitor_heartbeat"
         (`O [("ping_interval", `Float 0.5); ("ping_timeout", `Float 2.)])
         ~default:(`String "disabled")
    |> optional_json_put rate_limit ~name:"rate_limit" Fun.id

let patch_gc ?history_mode json =
  json
  |> optional_json_put ~name:"history" history_mode (function
       | Archive -> `String "archive"
       | Rolling retention -> `String (Format.sprintf "rolling:%d" retention)
       | Full retention -> `String (Format.sprintf "full:%d" retention))

let patch_finalized_view json =
  JSON.(put ("finalized_view", annotate ~origin:"" (`Bool true)) json)

let patch_fail_on_divergence ?(fail_on_divergence = true) json =
  JSON.update
    "observer"
    (fun obs ->
      let obs = if JSON.is_null obs then JSON.parse ~origin:"" "{}" else obs in
      JSON.put
        ( "fail_on_divergence",
          JSON.annotate ~origin:"" (`Bool fail_on_divergence) )
        obs)
    json

let default_patch json =
  json |> patch_with_experimental_feature () |> patch_fail_on_divergence
