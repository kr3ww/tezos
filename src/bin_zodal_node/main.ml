(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [octez-dal-node] — the post-quantum (ZODA) DAL node.

    This binary took over the [octez-dal-node] name; the legacy KZG node is now
    [octez-kzgdal-node] and is no longer used.

    At milestone M3 step 6a it exposes:
    - [run], the daemon skeleton — connects to a Layer 1 node and follows the
      chain (no data plane yet; gossipsub/P2P, store and dissemination land in
      the later steps);
    - [config init], to persist a configuration file;
    - [compute-publication-commitment], the offline tool that ZODA-encodes a
      slot and prints its on-chain publication-commitment bundle. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Configuration = Tezos_zodal_node_lib.Configuration
module Daemon = Tezos_zodal_node_lib.Daemon
module Slot_production = Tezos_zodal_node_lib.Slot_production

(* Run an Lwt daemon action that may run forever, wiring it to the Octez event
   loop and exit handling. Mirrors the KZG node's [Cli.wrap_action]. *)
let wrap_action action =
  Lwt.Exception_filter.(set handle_all_except_runtime) ;
  Tezos_base_unix.Event_loop.main_run
    ~eio:true
    ~process_name:"zodal node"
    (fun () ->
      let open Lwt_syntax in
      let* r = Lwt_exit.wrap_and_exit action in
      match r with
      | Ok () -> Lwt_exit.exit_and_wait 0
      | Error err ->
          let* () = Lwt_io.eprint (Format.asprintf "%a" pp_print_trace err) in
          Lwt_exit.exit_and_wait 1)

let data_dir_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt string Configuration.default_data_dir
    & info ["data-dir"] ~docv:"DIR" ~doc:"The node's data directory.")

let endpoint_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt string Configuration.default.endpoint
    & info ["endpoint"] ~docv:"URI" ~doc:"The URI of the Tezos L1 node.")

let rpc_addr_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt string Configuration.default.rpc_addr
    & info
        ["rpc-addr"]
        ~docv:"ADDR:PORT"
        ~doc:"The node's RPC listening address.")

let default_net_addr = P2p_point.Id.to_string Configuration.default.listen_addr

let net_addr_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt string default_net_addr
    & info ["net-addr"] ~docv:"ADDR:PORT" ~doc:"The P2P listening address.")

let public_addr_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt string default_net_addr
    & info
        ["public-addr"]
        ~docv:"ADDR:PORT"
        ~doc:"The P2P address at which this node can be reached by peers.")

let peers_arg =
  let open Cmdliner in
  Arg.(
    value & opt_all string []
    & info
        ["peers"]
        ~docv:"ADDR:PORT"
        ~doc:"A P2P peer to connect to at startup.")

let expected_pow_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt float Configuration.default.expected_pow
    & info
        ["expected-pow"]
        ~docv:"FLOAT"
        ~doc:"The expected proof-of-work for the peer identity.")

(* Default metrics port: the P2P listen port (11732, {!Configuration.default}) + 1,
   matching the KZG node's [listening_port + 1] convention. *)
let default_metrics_port = 11733

let metrics_addr_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt (some string) None
    & info
        ["metrics-addr"]
        ~docv:"ADDR:PORT"
        ~doc:
          (Format.sprintf
             "Serve Prometheus metrics on this address (the port defaults to \
              %d). Unset means no metrics server."
             default_metrics_port))

(* Parse a base58check delegate public key hash. *)
let public_key_hash_parse str =
  match Signature.Public_key_hash.of_b58check_opt str with
  | Some pkh -> Ok pkh
  | None -> Error (`Msg "expected a base58check public key hash, e.g. [tz1...]")

(* Parse a (non-negative) slot index. *)
let slot_index_parse str =
  match int_of_string_opt str with
  | Some i when i >= 0 -> Ok i
  | _ ->
      Error
        (`Msg (Format.asprintf "expected a non-negative slot index, got %S" str))

(* [comma_separated_conv ~parse ~pp] lifts a single-value parser into a Cmdliner
   converter that also accepts a comma-separated list of values in one flag.
   Combined with [opt_all] below, each profile option then accepts both the ZODA
   one-value-per-flag form ([--attester tz1a --attester tz1b]) and the KZG DAL
   node's comma-separated form ([--attester-profiles tz1a,tz1b]) that the
   full-node Tezt template emits. Mirrors [Cli.Term.arg_list] in the KZG node. *)
let comma_separated_conv ~parse ~pp =
  let open Cmdliner in
  let parse_list str =
    let rec traverse acc = function
      | [] -> Ok (List.rev acc)
      | x :: xs -> (
          match parse x with
          | Ok v -> traverse (v :: acc) xs
          | Error _ as e -> e)
    in
    traverse [] (String.split_on_char ',' str)
  in
  let pp_list =
    Format.pp_print_list ~pp_sep:(fun fmt () -> Format.pp_print_char fmt ',') pp
  in
  Arg.conv (parse_list, pp_list)

let attester_list_conv =
  comma_separated_conv
    ~parse:public_key_hash_parse
    ~pp:Signature.Public_key_hash.pp

let slot_list_conv =
  comma_separated_conv ~parse:slot_index_parse ~pp:Format.pp_print_int

(* Each occurrence contributes a (possibly comma-separated) list of values, so
   [opt_all] yields a list of lists that we flatten with [List.concat]. *)
let attesters_arg =
  let open Cmdliner in
  Term.(
    const List.concat
    $ Arg.(
        value
        & opt_all attester_list_conv []
        & info
            ["attester"; "attester-profiles"]
            ~docv:"PKH[,PKH...]"
            ~doc:
              "Serve this delegate as a DAL attester (HLP step 9-c): subscribe \
               to exactly its protocol-assigned line topics (across all slots) \
               and report attestability restricted to its assigned lines. \
               Repeatable; each occurrence may also be a comma-separated list. \
               [--attester-profiles] is an alias, accepting the KZG node's \
               comma-separated syntax."))

let operators_arg =
  let open Cmdliner in
  Term.(
    const List.concat
    $ Arg.(
        value & opt_all slot_list_conv []
        & info
            ["operator"; "operator-profiles"]
            ~docv:"SLOT_INDEX[,SLOT_INDEX...]"
            ~doc:
              "Serve slot index SLOT_INDEX as an operator: subscribe to all of \
               its line topics (the whole square for that slot). Repeatable; \
               each occurrence may also be a comma-separated list. \
               [--operator-profiles] is an alias, accepting the KZG node's \
               comma-separated syntax."))

let observers_arg =
  let open Cmdliner in
  Term.(
    const List.concat
    $ Arg.(
        value & opt_all slot_list_conv []
        & info
            ["observer"; "observer-profiles"]
            ~docv:"SLOT_INDEX[,SLOT_INDEX...]"
            ~doc:
              "Serve slot index SLOT_INDEX as an observer: subscribe to all of \
               its line topics (the whole square for that slot). Repeatable; \
               each occurrence may also be a comma-separated list. \
               [--observer-profiles] is an alias, accepting the KZG node's \
               comma-separated syntax."))

let bootstrap_arg =
  let open Cmdliner in
  Arg.(
    value & flag
    & info
        ["bootstrap"; "bootstrap-profile"]
        ~doc:
          "Run as a bootstrap node: a peer-discovery (peer-exchange) hub. It \
           joins all topics but keeps every gossipsub mesh degree at 0, so it \
           relays no data and answers each graft with a prune carrying PX \
           peers, letting producers and attesters discover one another. \
           [--bootstrap-profile] is an alias. Incompatible with \
           --attester/--operator/--observer.")

(* Parses the [--publish-slots-regularly] value, [frequency-slot_index-secret_key],
   mirroring the KZG node. The secret key is base58check-encoded, whose alphabet
   excludes ['-'], so splitting on ['-'] is unambiguous. *)
let publish_slots_regularly_conv =
  let open Cmdliner in
  let invalid =
    `Msg
      "expected [frequency-slot_index-secret_key], e.g. [4-0-edsk...] (two \
       ints and a base58check secret key)"
  in
  let parse str =
    match String.split_on_char '-' str with
    | [frequency; slot_index; secret_key] -> (
        match
          ( int_of_string_opt frequency,
            int_of_string_opt slot_index,
            Signature.Secret_key.of_b58check_opt secret_key )
        with
        | Some frequency, Some slot_index, Some secret_key ->
            Ok Configuration.{frequency; slot_index; secret_key}
        | _ -> Error invalid)
    | _ -> Error invalid
  in
  let print fmt {Configuration.frequency; slot_index; secret_key} =
    Format.fprintf
      fmt
      "%d-%d-%a"
      frequency
      slot_index
      Signature.Secret_key.pp
      secret_key
  in
  Arg.conv (parse, print)

let publish_slots_regularly_arg =
  let open Cmdliner in
  Arg.(
    value
    & opt (some publish_slots_regularly_conv) None
    & info
        ["publish-slots-regularly"]
        ~docv:"INT-INT-STR"
        ~doc:
          "Run as a producer: every [frequency] finalized L1 levels, \
           ZODA-encode a dummy slot on [slot_index] and inject its \
           publish-commitment operation, signed with [secret_key]. The value \
           is [frequency-slot_index-secret_key].")

let config_of_args data_dir endpoint rpc_addr net_addr public_addr peers
    expected_pow metrics_addr publish_slots_regularly operators observers
    attesters bootstrap : (Configuration.t, string) result =
  let open Result_syntax in
  let parse_addr = P2p_point.Id.of_string_exn ~default_port:11732 in
  let metrics_addr =
    Option.map
      (P2p_point.Id.of_string_exn ~default_port:default_metrics_port)
      metrics_addr
  in
  let* profile =
    if bootstrap then
      (* A bootstrap node is a peer-discovery hub with zero mesh degree; it
         cannot also serve controller (sub)profiles. Mirrors the KZG node. *)
      if attesters <> [] || operators <> [] || observers <> [] then
        Error
          "--bootstrap is incompatible with --attester/--operator/--observer."
      else Ok Configuration.Bootstrap
    else
      Ok
        (Configuration.Controller
           (Configuration.profile_of_lists ~attesters ~operators ~observers))
  in
  Ok
    {
      Configuration.data_dir;
      endpoint;
      rpc_addr;
      listen_addr = parse_addr net_addr;
      public_addr = parse_addr public_addr;
      peers;
      expected_pow;
      metrics_addr;
      publish_slots_regularly;
      profile;
    }

let config_term =
  let open Cmdliner in
  Term.(
    const config_of_args $ data_dir_arg $ endpoint_arg $ rpc_addr_arg
    $ net_addr_arg $ public_addr_arg $ peers_arg $ expected_pow_arg
    $ metrics_addr_arg $ publish_slots_regularly_arg $ operators_arg
    $ observers_arg $ attesters_arg $ bootstrap_arg)

let run_cmd =
  let open Cmdliner in
  let run = function
    | Error msg -> `Error (false, msg)
    | Ok (config : Configuration.t) ->
        let (_ : int) = wrap_action (Daemon.run config) in
        `Ok ()
  in
  let term = Term.(ret (const run $ config_term)) in
  let info =
    Cmd.info "run" ~doc:"Run the post-quantum (ZODA) DAL node daemon."
  in
  Cmd.v info term

let config_init_cmd =
  let open Cmdliner in
  let run = function
    | Error msg -> `Error (false, msg)
    | Ok (config : Configuration.t) -> (
        match
          Lwt_main.run (Configuration.save ~allow_overwrite:false config)
        with
        | Ok () ->
            Format.printf
              "Wrote %s@."
              (Configuration.config_file ~data_dir:config.data_dir) ;
            `Ok ()
        | Error err -> `Error (false, Format.asprintf "%a" pp_print_trace err))
  in
  let term = Term.(ret (const run $ config_term)) in
  let info = Cmd.info "init" ~doc:"Initialize the node's configuration file." in
  Cmd.v info term

let config_cmd =
  let open Cmdliner in
  let info = Cmd.info "config" ~doc:"Manage the node's configuration." in
  Cmd.group info [config_init_cmd]

let compute_publication_commitment_cmd =
  let open Cmdliner in
  let redundancy_factor =
    Arg.(
      value & opt int 2
      & info
          ["redundancy-factor"]
          ~docv:"N"
          ~doc:"Per-dimension inverse rate. The ZODA backend supports only 2.")
  in
  let page_size =
    Arg.(
      value & opt int 15
      & info ["page-size"] ~docv:"BYTES" ~doc:"DAL page size in bytes.")
  in
  let slot_size =
    Arg.(
      value & opt int 1024
      & info ["slot-size"] ~docv:"BYTES" ~doc:"DAL slot size in bytes.")
  in
  let slot_content =
    Arg.(
      value & opt string ""
      & info
          ["slot-content"]
          ~docv:"STRING"
          ~doc:
            "Slot content; right-padded with zero bytes up to [slot-size]. \
             Defaults to a zero slot.")
  in
  let run redundancy_factor page_size slot_size slot_content =
    let parameters = Cryptobox.{redundancy_factor; page_size; slot_size} in
    match
      Slot_production.produce_publication_commitment
        ~parameters
        ~padding:'\000'
        slot_content
    with
    | Ok publication_commitment ->
        let bytes =
          Data_encoding.Binary.to_bytes_exn
            Cryptobox.publication_commitment_encoding
            publication_commitment
        in
        (* No trailing newline: the hex is meant to be captured verbatim and
           passed to [octez-client publish dal commitment]. *)
        print_string (Hex.show (Hex.of_bytes bytes)) ;
        `Ok ()
    | Error (`Fail msg) -> `Error (false, msg)
  in
  let term =
    Cmdliner.Term.(
      ret (const run $ redundancy_factor $ page_size $ slot_size $ slot_content))
  in
  let info =
    Cmd.info
      "compute-publication-commitment"
      ~doc:
        "ZODA-encode a slot and print the hexadecimal of its on-chain \
         publication-commitment bundle (row-root, column-root, proof-vector \
         digest)."
  in
  Cmd.v info term

let () =
  let open Cmdliner in
  let info =
    Cmd.info
      "octez-dal-node"
      ~version:Tezos_version_value.Bin_version.octez_version_string
      ~doc:"Post-quantum (ZODA) DAL node."
  in
  exit
    (Cmd.eval
       (Cmd.group
          info
          [run_cmd; config_cmd; compute_publication_commitment_cmd]))
