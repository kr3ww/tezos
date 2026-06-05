(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [octez-teztale-node] — a storage-less node façade for the teztale
    archiver.

    It exposes the node RPC surface the (unmodified) [octez-teztale-archiver]
    drives, but holds no context and no history on disk.  Latency-sensitive
    feeds (head / block / mempool monitor streams) are served locally from a
    direct P2P view so the archiver records accurate local reception times;
    every context-derived RPC (operation receipts, block metadata,
    attestation / baking rights, constants, DAL shards) is reverse-proxied to
    a configured upstream node. *)

open Cmdliner

type config = {
  network_arg : string;
  data_dir : string;
  listen_port : int;
  rpc_addr : string;
  rpc_port : int;
  upstream : Uri.t;
}

let log fmt = Format.kasprintf (fun s -> Format.printf "[node] %s@." s) fmt

let resolve_network s =
  match
    List.assoc_opt ~equal:String.equal s Config_file.builtin_blockchain_networks
  with
  | Some net -> net
  | None ->
      Format.eprintf "Unknown network alias %S@." s ;
      exit 1

(* Mempool monitor instances the binary is linked with (active protocols +
   alpha).  The matching one — selected from the upstream head protocol — serves
   [mempool/monitor_operations] locally; any other protocol falls through to the
   proxy. *)
let mempool_instances =
  [Alpha_mempool.instance; Tallin_mempool.instance; Ushuai_mempool.instance]

let find_mempool_instance protocol_hash =
  List.find_opt
    (fun i -> Protocol_hash.equal i.Mempool_monitor.protocol_hash protocol_hash)
    mempool_instances

(* Decode the [{protocol; next_protocol}] payload of GET .../head/protocols. *)
let protocols_encoding =
  let open Data_encoding in
  obj2
    (req "protocol" Protocol_hash.encoding)
    (req "next_protocol" Protocol_hash.encoding)

(* The mempool advertised on the network is validated against the protocol that
   will apply the next block, i.e. [next_protocol] of the current head. *)
let fetch_head_protocol upstream =
  let open Lwt_syntax in
  let target =
    Proxy.append_path upstream "/chains/main/blocks/head/protocols"
  in
  Lwt.catch
    (fun () ->
      let* resp, body = Cohttp_lwt_unix.Client.get target in
      let* body_s = Cohttp_lwt.Body.to_string body in
      if Cohttp.Response.status resp <> `OK then Lwt.return_none
      else
        match Data_encoding.Json.from_string body_s with
        | Error _ -> Lwt.return_none
        | Ok json -> (
            match Data_encoding.Json.destruct protocols_encoding json with
            | _current, next -> Lwt.return_some next
            | exception _ -> Lwt.return_none))
    (fun exn ->
      log "could not fetch head protocol: %s" (Printexc.to_string exn) ;
      Lwt.return_none)

(* Pick the mempool instance for the upstream head protocol, if linked, and
   record the detected protocol in [state] (used to answer the [protocols] RPC
   for observed blocks). *)
let select_mempool_instance state upstream =
  let open Lwt_syntax in
  let* proto = fetch_head_protocol upstream in
  match proto with
  | None ->
      log "head protocol unknown; serving mempool/monitor_operations via proxy" ;
      Lwt.return_none
  | Some ph -> (
      State.set_protocol state ph ;
      match find_mempool_instance ph with
      | Some i ->
          log
            "serving mempool/monitor_operations locally for protocol %a"
            Protocol_hash.pp
            ph ;
          Lwt.return_some i
      | None ->
          log
            "protocol %a not linked; serving mempool/monitor_operations via \
             proxy"
            Protocol_hash.pp
            ph ;
          Lwt.return_none)

(* Bounded set of operation hashes we have already requested, so we don't keep
   re-fetching the same mempool operations as peers re-advertise them. *)
module Op_requests = struct
  let max = 8192

  type t = {tbl : unit Operation_hash.Table.t; queue : Operation_hash.t Queue.t}

  let create () =
    {tbl = Operation_hash.Table.create max; queue = Queue.create ()}

  let mem t oph = Operation_hash.Table.mem t.tbl oph

  let add t oph =
    if not (Operation_hash.Table.mem t.tbl oph) then (
      Operation_hash.Table.add t.tbl oph () ;
      Queue.add oph t.queue ;
      if Queue.length t.queue > max then
        match Queue.take_opt t.queue with
        | Some h -> Operation_hash.Table.remove t.tbl h
        | None -> ())
end

let rec chunk n = function
  | [] -> []
  | l ->
      let rec take i acc = function
        | x :: tl when i > 0 -> take (i - 1) (x :: acc) tl
        | rest -> (List.rev acc, rest)
      in
      let head, tail = take n [] l in
      head :: chunk n tail

(* Pull the operations a peer advertises in its [Current_head] mempool digest
   that we have not requested yet, via [Get_operations]. *)
let request_mempool_ops p2p conn requested (mempool : Mempool.t) =
  let candidates =
    Operation_hash.Set.union mempool.Mempool.known_valid mempool.Mempool.pending
  in
  let to_fetch =
    Operation_hash.Set.fold
      (fun oph acc ->
        if Op_requests.mem requested oph then acc
        else (
          Op_requests.add requested oph ;
          oph :: acc))
      candidates
      []
  in
  List.iter
    (fun batch ->
      ignore
        (P2p.try_send p2p conn (Distributed_db_message.Get_operations batch)
          : bool))
    (chunk 100 to_fetch)

let run_lwt cfg =
  let open Lwt_result_syntax in
  let network = resolve_network cfg.network_arg in
  let state = State.create () in
  (* Set once we know which protocol's mempool to decode; [None] means we relay
     mempool operations to no local view (the path is proxied instead). *)
  let ingest : (Operation.t -> unit) option ref = ref None in
  let requested = Op_requests.create () in
  let handle p2p conn (msg : Distributed_db_message.t) =
    (match msg with
    | Block_header hdr ->
        let hash = Block_header.hash hdr in
        State.observe_block state hash hdr ;
        State.set_head state hash hdr
    | Current_head (_chain, hdr, mempool) ->
        let hash = Block_header.hash hdr in
        State.observe_block state hash hdr ;
        State.set_head state hash hdr ;
        request_mempool_ops p2p conn requested mempool
    | Current_branch (_chain, locator) ->
        let hash = Block_header.hash locator.head_header in
        State.observe_block state hash locator.head_header ;
        State.set_head state hash locator.head_header
    | Operation op -> (
        match !ingest with Some add_raw -> add_raw op | None -> ())
    | _ -> ()) ;
    Lwt.return_unit
  in
  let* _observer =
    P2p_observer.create
      ~data_dir:cfg.data_dir
      ~network
      ~listen_port:cfg.listen_port
      ~expected_pow:26.
      ~handle
  in
  let*! mempool_instance = select_mempool_instance state cfg.upstream in
  (match mempool_instance with
  | Some i ->
      ingest := Some i.Mempool_monitor.add_raw ;
      (* Flush the mempool view on every new head, so open monitor_operations
         streams end and the archiver dumps the level and re-subscribes. *)
      let head_stream, _stopper = State.new_head_watcher state in
      Lwt.async (fun () ->
          Lwt_stream.iter (fun _ -> i.Mempool_monitor.flush ()) head_stream)
  | None -> ()) ;
  let dir = Rpc_directory.build state in
  let dir =
    match mempool_instance with
    | Some i -> i.Mempool_monitor.register dir
    | None -> dir
  in
  let server =
    Tezos_rpc_http_server.RPC_server.init_server
      ~cors:{allowed_headers = ["content-type"]; allowed_origins = ["*"]}
      ~media_types:Media_type.all_media_types
      dir
  in
  let resto = Tezos_rpc_http_server.RPC_server.resto_callback server in
  let callback conn req body =
    let open Lwt_syntax in
    (* A locally-registered handler signals "I don't serve this" by raising
       [Not_found]; an unregistered path yields a 404 response.  Both fall back
       to the upstream proxy. *)
    Lwt.catch
      (fun () ->
        let* action = resto conn req body in
        match action with
        | `Response (resp, _) when Cohttp.Response.status resp = `Not_found ->
            Proxy.forward ~upstream:cfg.upstream req body
        | other -> Lwt.return other)
      (function
        | Not_found -> Proxy.forward ~upstream:cfg.upstream req body
        | exn -> Lwt.reraise exn)
  in
  let mode = `TCP (`Port cfg.rpc_port) in
  log
    "RPC on %s:%d (P2P %s), proxying context RPCs to %s"
    cfg.rpc_addr
    cfg.rpc_port
    cfg.network_arg
    (Uri.to_string cfg.upstream) ;
  let*! () =
    Tezos_rpc_http_server.RPC_server.launch
      ~host:cfg.rpc_addr
      server
      ~callback
      mode
  in
  let forever, _ = Lwt.task () in
  let*! () = forever in
  return_unit

let run cfg =
  match Lwt_main.run (run_lwt cfg) with
  | Ok () -> 0
  | Error err ->
      Format.eprintf "%a@." Error_monad.pp_print_trace err ;
      1

(* === CLI === *)

let network_arg =
  let doc =
    "Network to join (alias from the builtin networks table, e.g. \"mainnet\", \
     \"shadownet\")."
  in
  Arg.(value & opt string "mainnet" & info ["network"] ~doc ~docv:"NET")

let data_dir_arg =
  let doc = "Directory for the P2P identity and peer set." in
  let default =
    Filename.concat
      (try Sys.getenv "HOME" with Not_found -> ".")
      ".octez-teztale-node"
  in
  Arg.(value & opt string default & info ["data-dir"] ~doc ~docv:"DIR")

let listen_port_arg =
  let doc = "TCP port for incoming P2P connections." in
  Arg.(
    value & opt int 9732 & info ["net-addr"; "listen-port"] ~doc ~docv:"PORT")

let upstream_arg =
  let doc =
    "Upstream node RPC endpoint to proxy context-dependent RPCs to (e.g. \
     \"http://127.0.0.1:8732\" or a public RPC)."
  in
  Arg.(
    required
    & opt (some string) None
    & info ["endpoint"; "upstream"] ~doc ~docv:"URL")

let rpc_addr_arg =
  let doc = "Address to bind the RPC server to." in
  Arg.(value & opt string "127.0.0.1" & info ["rpc-addr"] ~doc ~docv:"ADDR")

let rpc_port_arg =
  let doc = "TCP port for the RPC server (the archiver's --endpoint port)." in
  Arg.(value & opt int 8732 & info ["rpc-port"] ~doc ~docv:"PORT")

let cmd =
  let term =
    let make network_arg data_dir listen_port upstream rpc_addr rpc_port =
      run
        {
          network_arg;
          data_dir;
          listen_port;
          upstream = Uri.of_string upstream;
          rpc_addr;
          rpc_port;
        }
    in
    Term.(
      const make $ network_arg $ data_dir_arg $ listen_port_arg $ upstream_arg
      $ rpc_addr_arg $ rpc_port_arg)
  in
  let info =
    let doc = "Storage-less node façade feeding the teztale archiver." in
    let man =
      [
        `S "DESCRIPTION";
        `P
          "$(tname) exposes the node RPC surface the octez-teztale-archiver \
           drives, holding no context or history on disk. It joins the P2P \
           network directly and serves the monitor streams (heads, blocks, \
           mempool operations) locally for accurate local reception times; \
           every context-derived RPC is reverse-proxied to an upstream node.";
      ]
    in
    Cmd.info "octez-teztale-node" ~version:"0.1-dev" ~doc ~man
  in
  Cmd.v info term

let () = exit (Cmd.eval' cmd)
