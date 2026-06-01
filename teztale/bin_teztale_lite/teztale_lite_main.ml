(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [octez-teztale-lite] — minimal P2P observer that joins a Tezos chain's
    swarm to record consensus operations and block headers in a
    teztale-compatible SQLite database.

    SECURITY MODEL — see README.md.  In short: this binary does NOT validate
    block or attestation signatures.  It trusts that peers serving it data
    have themselves validated it.  Mitigation: connect to multiple peers.  *)

open Cmdliner

(* === Network resolution ===

   Accepts either a builtin alias (mainnet, shadownet, ...) or a path to a
   custom-network JSON config file, mirroring [octez-node --network]. *)
let resolve_network s =
  let open Lwt_result_syntax in
  match
    List.assoc_opt ~equal:String.equal s Config_file.builtin_blockchain_networks
  with
  | Some net -> return net
  | None ->
      let* json = Lwt_utils_unix.Json.read_file s in
      return
        (Data_encoding.Json.destruct
           Config_file.blockchain_network_encoding
           json)

(* === Parsed CLI === *)

type config = {
  network_arg : string;
  data_dir : string;
  db : string;
  retention_days : int;
  listen_port : int option;
  rights_sources : string list;
  http_port : int option;
}

(* === Main === *)

(* Capacities are intentionally small — see README "memory budget".  ~24h of
   shadownet block headers at ~5s per block fits well below 5 000 entries;
   10 000 consensus ops is well above one round's worth of attestations. *)
let header_capacity = 5_000

let op_capacity = 10_000

(* The single source name written to the [nodes] table for our observer. *)
let self_node_name = "octez-teztale-lite"

let run_lwt cfg =
  let open Lwt_result_syntax in
  let* network = resolve_network cfg.network_arg in
  let listen_port =
    Option.value cfg.listen_port ~default:Config_file.default_p2p_port
  in
  let headers = Header_store.create ~capacity:header_capacity in
  let ops = Op_store.create ~capacity:op_capacity in
  let* pool =
    Lwt_result.map_error
      (fun e -> [Exn (Failure (Caqti_error.show e))])
      (Db.init ~uri:cfg.db ~self_node_name)
  in
  let rights = Rights.create ~pool ~sources:cfg.rights_sources ~headers in
  let router = Router.create ~headers ~ops ~pool ~rights ~self_node_name in
  let* observer =
    P2p_observer.create
      ~data_dir:cfg.data_dir
      ~network
      ~listen_port
      ~expected_pow:26.
      ~handle:(Router.handle router)
  in
  Format.printf
    "[boot] network=%s data_dir=%s db=%s@."
    cfg.network_arg
    cfg.data_dir
    cfg.db ;
  Format.printf
    "[boot] retention_days=%d listen_port=%d@."
    cfg.retention_days
    listen_port ;
  Format.printf
    "[boot] rights_sources=[%s]@."
    (String.concat ", " cfg.rights_sources) ;
  (* Fire up the rights bootstrap: just fetches blocks_per_cycle.  Per-level
     rights are fetched lazily by the router via [Rights.ensure_level]. *)
  let*! () = Rights.bootstrap rights in
  (* Retention pruner.  Block-time defaulted to 10s as a safe upper bound
     across mainnet/shadownet/protocolnet (real values 8-15s); over-estimating
     means we retain slightly more than --retention-days, which is harmless. *)
  let pruner =
    Pruner.create
      ~pool
      ~headers
      ~retention_days:cfg.retention_days
      ~block_time_seconds:10
      ~interval_seconds:300.
  in
  Lwt.async (fun () -> Pruner.run_loop pruner) ;
  (* Missing-block scanner.  Periodically inserts a [missing_blocks] row for
     each cached (level, round, baker) baking right where no block arrived. *)
  Lwt.async (fun () -> Missing.run_loop ~pool ~headers ~rights ~self_node_name) ;
  (* JSON read API.  Optional — when [--listen-http] is omitted the binary
     stays headless and only writes to SQLite. *)
  Option.iter
    (fun port -> Lwt.async (fun () -> Server.serve ~pool ~port))
    cfg.http_port ;
  (* Wait for SIGINT. *)
  let forever, _ = Lwt.task () in
  let*! () =
    Lwt.catch (fun () -> forever) (fun _ -> P2p_observer.shutdown observer)
  in
  return_unit

let run cfg =
  match Lwt_main.run (run_lwt cfg) with
  | Ok () -> 0
  | Error errs ->
      Format.eprintf "%a@." Error_monad.pp_print_trace errs ;
      1

(* === CLI === *)

let network_arg =
  let doc =
    "Network to join. Either an alias from the builtin networks table (e.g. \
     \"mainnet\", \"shadownet\") or a path to a custom-network JSON config \
     file."
  in
  Arg.(value & opt string "shadownet" & info ["network"] ~doc ~docv:"NET")

let data_dir_arg =
  let doc = "Directory used for peer identity and persisted peer set." in
  let default =
    Filename.concat
      (try Sys.getenv "HOME" with Not_found -> ".")
      ".octez-teztale-lite"
  in
  Arg.(value & opt string default & info ["data-dir"] ~doc ~docv:"DIR")

let db_arg =
  let doc =
    "Caqti DB URI for persisted observations (e.g. \
     \"sqlite3:/path/to/file.sqlite\")."
  in
  Arg.(
    value
    & opt string "sqlite3:./chain-health.sqlite"
    & info ["db"] ~doc ~docv:"URI")

let retention_days_arg =
  let doc = "How many days of history to retain in the DB before pruning." in
  Arg.(value & opt int 3 & info ["retention-days"] ~doc ~docv:"N")

let listen_port_arg =
  let doc =
    "TCP port to listen on for incoming P2P connections (default: 9732)."
  in
  Arg.(value & opt (some int) None & info ["listen-port"] ~doc ~docv:"PORT")

let rights_sources_arg =
  let doc =
    "HTTP(S) endpoint of a trusted L1 node used to fetch baking + attestation \
     rights at each cycle boundary.  May be specified multiple times: \
     endpoints are tried in order until one succeeds.  Required for the \
     [blocks] and [operations] tables to populate (without it the binary still \
     ingests headers and consensus ops over P2P but cannot resolve baker / \
     endorser identities).  IMPORTANT: this binary does NOT verify signatures; \
     the rights source is a trust anchor for delegate identities.  See \
     README.md \"Security model\"."
  in
  Arg.(value & opt_all string [] & info ["rights-source"] ~doc ~docv:"URL")

let http_port_arg =
  let doc =
    "TCP port on which to expose the teztale-compatible JSON read API.  If \
     omitted, the binary runs headless (DB-only).  See README.md \"JSON read \
     API\" for the route list."
  in
  Arg.(value & opt (some int) None & info ["listen-http"] ~doc ~docv:"PORT")

let cmd =
  let term =
    let make network_arg data_dir db retention_days listen_port http_port
        rights_sources =
      run
        {
          network_arg;
          data_dir;
          db;
          retention_days;
          listen_port;
          rights_sources;
          http_port;
        }
    in
    Term.(
      const make $ network_arg $ data_dir_arg $ db_arg $ retention_days_arg
      $ listen_port_arg $ http_port_arg $ rights_sources_arg)
  in
  let info =
    let doc = "Minimal P2P observer for Tezos consensus-health monitoring." in
    let man =
      [
        `S "DESCRIPTION";
        `P
          "$(tname) joins the Tezos P2P swarm and records consensus operations \
           and block headers in a teztale-compatible SQLite database.  Unlike \
           $(b,octez-node) it does NOT validate signatures, runs no \
           prevalidator, and maintains no context store.  See README.md for \
           the trust model.";
      ]
    in
    Cmd.info "octez-teztale-lite" ~version:"0.1-dev" ~doc ~man
  in
  Cmd.v info term

let () = exit (Cmd.eval' cmd)
