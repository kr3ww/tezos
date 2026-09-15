(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_shell_services
module Directory = Tezos_rpc.Directory

(** {2 Sandbox services} *)

module Sandbox_services = struct
  let path = Tezos_rpc.Path.(root / "sandbox" / "l1")

  let injected_encoding =
    Data_encoding.(
      obj2
        (req
           "hashes"
           ~description:"Hashes of the operations added to the mempool"
           (list Operation_hash.encoding))
        (req
           "pending"
           ~description:"Number of messages now waiting for the next block"
           int31))

  let inject_inbox_messages =
    Tezos_rpc.Service.post_service
      ~description:
        "Add the given inbox messages to the mempool of the mock Layer 1, as \
         one operation per run of messages of the same kind. Messages the \
         protocol would refuse are rejected: an \"external\" payload is \
         checked with the protocol's serialization, a \"serialized\" one only \
         against the protocol's size limit."
      ~query:Tezos_rpc.Query.empty
      ~input:
        Data_encoding.(
          def "messages" ~description:"Messages to inject"
          @@ list Mock_l1.message_encoding)
      ~output:injected_encoding
      Tezos_rpc.Path.(path / "inbox" / "injection")

  let mempool =
    Tezos_rpc.Service.get_service
      ~description:"The operations waiting for the next block, in order."
      ~query:Tezos_rpc.Query.empty
      ~output:Data_encoding.(list Mock_l1.pending_operation_encoding)
      Tezos_rpc.Path.(path / "mempool")

  (* [Time.Protocol.rpc_arg] only reads seconds since the epoch; a date is
     what a user of this RPC has at hand. *)
  let timestamp_arg =
    Tezos_rpc.Arg.make
      ~name:"timestamp"
      ~descr:"A date in RFC 3339 notation, or seconds since the epoch"
      ~destruct:(fun s ->
        match Time.Protocol.of_notation s with
        | Some timestamp -> Ok timestamp
        | None -> (
            match Int64.of_string_opt s with
            | Some seconds -> Ok (Time.Protocol.of_seconds seconds)
            | None ->
                Error
                  (Format.sprintf
                     "%S is neither an RFC 3339 date nor a number of seconds \
                      since the epoch"
                     s)))
      ~construct:Time.Protocol.to_notation
      ()

  let bake_query =
    let open Tezos_rpc.Query in
    query (fun timestamp -> timestamp)
    |+ opt_field
         "timestamp"
         ~descr:
           "Timestamp of the baked block, later than the predecessor's. \
            Defaults to the predecessor's timestamp plus the block time."
         timestamp_arg
         (fun timestamp -> timestamp)
    |> seal

  let bake =
    Tezos_rpc.Service.post_service
      ~description:"Bake the next Layer 1 block with the whole mempool."
      ~query:bake_query
      ~input:Data_encoding.unit
      ~output:Mock_l1.baked_encoding
      Tezos_rpc.Path.(path / "bake")
end

let sandbox_directory mock =
  let dir = Directory.empty in
  let dir =
    Directory.register0 dir Sandbox_services.inject_inbox_messages
    @@ fun () messages -> Mock_l1.inject_messages mock messages
  in
  let dir =
    Directory.register0 dir Sandbox_services.mempool @@ fun () () ->
    Mock_l1.mempool mock
  in
  Directory.register0 dir Sandbox_services.bake @@ fun timestamp () ->
  Mock_l1.bake ?timestamp mock

(** {2 Shell services} *)

(* Negative offsets designate successors, as on a real node. *)
let block_of_id mock (block : Block_services.block) =
  let open Lwt_result_syntax in
  let at_offset level offset =
    Mock_l1.block_by_level mock (Int32.sub level (Int32.of_int offset))
  in
  let head_level = (Mock_l1.head mock).header.level in
  match block with
  | `Genesis -> Mock_l1.block_by_level mock 0l
  | `Head n | `Alias ((`Checkpoint | `Savepoint), n) -> at_offset head_level n
  | `Alias (`Caboose, n) -> at_offset 0l n
  | `Level level -> Mock_l1.block_by_level mock level
  | `Hash (hash, n) ->
      let* block = Mock_l1.block_by_hash mock hash in
      if n = 0 then return block else at_offset block.header.level n

let block_prefix = Tezos_rpc.Path.prefix Chain_services.path Block_services.path

let register_block_service dir service handler =
  Directory.register dir service @@ fun (((), _chain), block) query input ->
  handler block query input

let shell_directory mock =
  let open Lwt_result_syntax in
  let Mock_l1.{chain_id; protocol; _} = Mock_l1.params mock in
  let chain_directory =
    let dir = Directory.empty in
    let dir =
      Directory.register dir Chain_services.S.chain_id @@ fun _chain () () ->
      return chain_id
    in
    let dir =
      Directory.register dir Chain_services.S.Blocks.list
      @@ fun ((), _chain) query () ->
      let length = max 1 (Option.value query#length ~default:1) in
      let heads =
        match query#heads with
        | [] -> [(Mock_l1.head mock).hash]
        | heads -> heads
      in
      List.map_es
        (fun hash ->
          let* block = Mock_l1.block_by_hash mock hash in
          Mock_l1.hashes_from_level mock ~level:block.header.level ~length)
        heads
    in
    let dir =
      Directory.register dir Chain_services.S.Protocols.list
      @@ fun ((), _chain) () () ->
      (* The daemon records the protocol of each block itself from
         [protocols]; an activation entry here would only be replaced. *)
      return []
    in
    Directory.prefix Chain_services.path dir
  in
  let block_directory =
    let dir = Directory.empty in
    let dir =
      register_block_service dir Block_services.Empty.S.hash
      @@ fun block () () ->
      let+ block = block_of_id mock block in
      block.hash
    in
    let dir =
      register_block_service dir Block_services.Empty.S.Header.shell_header
      @@ fun block () () ->
      let+ block = block_of_id mock block in
      block.header
    in
    let dir =
      register_block_service dir Block_services.Empty.S.protocols
      @@ fun block () () ->
      let+ (_ : Mock_l1.block) = block_of_id mock block in
      {Block_services.current_protocol = protocol; next_protocol = protocol}
    in
    Directory.prefix block_prefix dir
  in
  let monitor_directory =
    Directory.gen_register1 Directory.empty Monitor_services.S.heads
    @@ fun _chain _query () ->
    let stream, stopper = Mock_l1.heads_stream mock in
    Tezos_rpc.Answer.return_stream
      {
        next = (fun () -> Lwt_stream.get stream);
        shutdown = (fun () -> Lwt_watcher.shutdown stopper);
      }
  in
  List.fold_left
    Directory.merge
    Directory.empty
    [chain_directory; block_directory; monitor_directory]

let directory mock =
  Directory.merge (shell_directory mock) (sandbox_directory mock) |> fun dir ->
  Directory.register_describe_directory_service
    dir
    Tezos_rpc.Service.description_service

(** {2 Server and client} *)

(* [Rpc_server.start] binds asynchronously, so a port already taken surfaces
   only at shutdown, after the node has spent its start-up following whichever
   chain the other process serves. Bind once here to answer straight away. *)
let check_port_available ~rpc_addr ~rpc_port =
  let open Lwt_result_syntax in
  let*! addresses =
    Lwt_unix.getaddrinfo
      rpc_addr
      (string_of_int rpc_port)
      [Unix.AI_SOCKTYPE Unix.SOCK_STREAM; Unix.AI_PASSIVE]
  in
  match addresses with
  | [] -> failwith "Cannot resolve the mock Layer 1 address %s" rpc_addr
  | (address : Unix.addr_info) :: _ -> (
      let socket =
        Lwt_unix.socket
          address.ai_family
          address.ai_socktype
          address.ai_protocol
      in
      Lwt_unix.setsockopt socket Unix.SO_REUSEADDR true ;
      let*! bound =
        Lwt.finalize
          (fun () ->
            Lwt.catch
              (fun () ->
                Lwt.map (fun () -> Ok ()) (Lwt_unix.bind socket address.ai_addr))
              (fun exn -> Lwt.return_error exn))
          (fun () -> Lwt_unix.close socket)
      in
      match bound with
      | Ok () -> return_unit
      | Error exn ->
          failwith
            "The mock Layer 1 cannot listen on %s:%d (%s). Pass a free port \
             with --mock-l1-port."
            rpc_addr
            rpc_port
            (Printexc.to_string exn))

let start_server mock ~rpc_addr ~rpc_port ~acl ~cors =
  let open Lwt_result_syntax in
  let* () = check_port_available ~rpc_addr ~rpc_port in
  let* server =
    Rpc_server.start ~rpc_addr ~rpc_port ~acl ~cors (directory mock)
  in
  let*! () = Mock_l1_events.(emit server_started) (rpc_addr, rpc_port) in
  return server

let client_context (cctxt : #Client_context.full) ~endpoint =
  let open Tezos_rpc_http_client_unix in
  let rpc_config = {RPC_client_unix.default_config with endpoint} in
  let rpc_ctxt =
    new RPC_client_unix.http_ctxt
      rpc_config
      Tezos_rpc_http.Media_type.all_media_types
  in
  new Client_context.proxy_context_with_rpc
    (cctxt :> Client_context.full)
    rpc_ctxt
