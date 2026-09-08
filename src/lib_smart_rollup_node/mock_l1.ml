(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

module Events = Mock_l1_events
module Sqlite = Octez_sqlite.Sqlite

(** {2 Operations} *)

type message = External of string | Serialized of string

let message_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"external"
        (obj1 (req "external" (string' Hex)))
        (function External s -> Some s | _ -> None)
        (fun s -> External s);
      case
        (Tag 1)
        ~title:"serialized"
        (obj1 (req "serialized" (string' Hex)))
        (function Serialized s -> Some s | _ -> None)
        (fun s -> Serialized s);
    ]

(* The operations the rollup node itself injects, plus a sandbox-only case for
   messages given in their serialized form. Sharing [L1_operation.t] with the
   injector keeps one representation per kind of operation. *)
type content = L1 of L1_operation.t | Serialized_messages of string list

let content_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"l1"
        (obj1 (req "l1" L1_operation.encoding))
        (function L1 operation -> Some operation | _ -> None)
        (fun operation -> L1 operation);
      case
        (Tag 1)
        ~title:"serialized_messages"
        (obj1 (req "serialized_messages" (list (string' Hex))))
        (function Serialized_messages messages -> Some messages | _ -> None)
        (fun messages -> Serialized_messages messages);
    ]

let operation_kind_of_l1 : L1_operation.t -> Operation_kind.t = function
  | Add_messages _ -> Add_messages
  | Cement _ -> Cement
  | Publish _ -> Publish
  | Timeout _ -> Timeout
  | Refute _ -> Refute
  | Recover_bond _ -> Recover
  | Execute_outbox_message _ -> Execute_outbox_message
  | Publish_dal_commitment _ -> Publish_dal_commitment

let kind_of_content = function
  | L1 operation -> Operation_kind.to_string (operation_kind_of_l1 operation)
  | Serialized_messages _ -> "serialized_messages"

let num_messages_of_content = function
  | L1 (Add_messages {messages}) -> List.length messages
  | L1 _ -> 0
  | Serialized_messages messages -> List.length messages

(* One operation per run of messages of the same kind, so that the order of
   injection is the order of the messages in the inbox. *)
let contents_of_messages messages =
  let flush current contents =
    match current with
    | `None -> contents
    | `External payloads ->
        L1 (Add_messages {messages = List.rev payloads}) :: contents
    | `Serialized messages ->
        Serialized_messages (List.rev messages) :: contents
  in
  let rec loop contents current = function
    | [] -> List.rev (flush current contents)
    | External payload :: rest -> (
        match current with
        | `External payloads ->
            loop contents (`External (payload :: payloads)) rest
        | _ -> loop (flush current contents) (`External [payload]) rest)
    | Serialized message :: rest -> (
        match current with
        | `Serialized messages ->
            loop contents (`Serialized (message :: messages)) rest
        | _ -> loop (flush current contents) (`Serialized [message]) rest)
  in
  loop [] `None messages

type operation = {branch : Block_hash.t; seq : int64; content : content}

let operation_encoding =
  let open Data_encoding in
  conv
    (fun {branch; seq; content} -> (branch, seq, content))
    (fun (branch, seq, content) -> {branch; seq; content})
    (obj3
       (req "branch" Block_hash.encoding)
       (req "seq" int64)
       (req "content" content_encoding))

(* Hash of the wire bytes, as on a real node. *)
let hash_operation operation =
  Operation_hash.hash_bytes
    [Data_encoding.Binary.to_bytes_exn operation_encoding operation]

type receipt = Applied | Failed of string

(* An object rather than a bare string, so that the receipts of the operations
   the injector will inject can gain fields without breaking the RPC shape. *)
let receipt_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"applied"
        (obj1 (req "status" (constant "applied")))
        (function Applied -> Some () | _ -> None)
        (fun () -> Applied);
      case
        (Tag 1)
        ~title:"failed"
        (obj2 (req "status" (constant "failed")) (req "error" string))
        (function Failed error -> Some ((), error) | _ -> None)
        (fun ((), error) -> Failed error);
    ]

type pending_operation = {hash : Operation_hash.t; operation : operation}

let pending_operation_encoding =
  let open Data_encoding in
  conv
    (fun {hash; operation} -> (hash, operation))
    (fun (hash, operation) -> {hash; operation})
    (merge_objs (obj1 (req "hash" Operation_hash.encoding)) operation_encoding)

type included_operation = {
  hash : Operation_hash.t;
  operation : operation;
  receipt : receipt;
}

let included_operation_encoding =
  let open Data_encoding in
  conv
    (fun {hash; operation; receipt} ->
      (({hash; operation} : pending_operation), receipt))
    (fun (({hash; operation} : pending_operation), receipt) ->
      {hash; operation; receipt})
    (merge_objs
       pending_operation_encoding
       (obj1 (req "receipt" receipt_encoding)))

(** {2 Chain parameters and blocks} *)

type params = {
  rollup_address : Address.t;
  kind : Kind.t;
  boot_sector : string;
  protocol : Protocol_hash.t;
  proto_level : int;
  origination_level : int32;
  genesis_commitment : Commitment.t;
  constants : Rollup_constants.protocol_constants;
  chain_id : Chain_id.t;
}

let params_encoding =
  let open Data_encoding in
  conv
    (fun {
           rollup_address;
           kind;
           boot_sector;
           protocol;
           proto_level;
           origination_level;
           genesis_commitment;
           constants;
           chain_id;
         }
       ->
      ( rollup_address,
        kind,
        boot_sector,
        protocol,
        proto_level,
        origination_level,
        genesis_commitment,
        constants,
        chain_id ))
    (fun ( rollup_address,
           kind,
           boot_sector,
           protocol,
           proto_level,
           origination_level,
           genesis_commitment,
           constants,
           chain_id )
       ->
      {
        rollup_address;
        kind;
        boot_sector;
        protocol;
        proto_level;
        origination_level;
        genesis_commitment;
        constants;
        chain_id;
      })
    (obj9
       (req "rollup_address" Address.encoding)
       (req "kind" Kind.encoding)
       (req "boot_sector" (string' Hex))
       (req "protocol" Protocol_hash.encoding)
       (req "proto_level" int31)
       (req "origination_level" int32)
       (req "genesis_commitment" Commitment.encoding)
       (req "constants" Rollup_constants.encoding)
       (req "chain_id" Chain_id.encoding))

type genesis_params = {
  address : Address.t;
  pvm_kind : Kind.t;
  boot_sector_file : string;
  boot_sector_content : string;
  proto : Protocol_hash.t;
  proto_constants : Rollup_constants.protocol_constants;
  genesis_timestamp : Time.Protocol.t;
}

type block = {hash : Block_hash.t; header : Block_header.shell_header}

type baked = {level : int32; block_hash : Block_hash.t; num_messages : int}

let baked_encoding =
  let open Data_encoding in
  conv
    (fun {level; block_hash; num_messages} -> (level, block_hash, num_messages))
    (fun (level, block_hash, num_messages) -> {level; block_hash; num_messages})
    (obj3
       (req "level" int32)
       (req "block_hash" Block_hash.encoding)
       (req "num_messages" int31))

type t = {
  db : Sqlite.t;
  params : params;
  block_time : int64;
  heads_input : (Block_hash.t * Block_header.t) Lwt_watcher.input;
  bake_lock : Lwt_mutex.t;
  mutable head : block;
  mutable auto_bake : unit Lwt.t option;  (** The auto-bake loop, if running. *)
}

(* The daemon needs the predecessor of the origination block and, when it
   processes that block, records [predecessor.level - 1] as the finalized
   level. Originating at level 2 keeps both non-negative. *)
let origination_level = 2l

(* One block on top of the origination level: the head seen at start-up then
   has the origination block as predecessor, and finalized-head iteration
   (head - 2) has a block to start from. *)
let bootstrap_levels_after_origination = 1l

(* Fixed, so that a script run twice produces the same block and operation
   hashes; wall-clock time only sets the auto-bake period. *)
let default_genesis_timestamp =
  Time.Protocol.of_notation_exn "2026-01-01T00:00:00Z"

let default_constants =
  {
    Rollup_constants.minimal_block_delay = 1L;
    delay_increment_per_round = 1L;
    sc_rollup =
      {
        challenge_window_in_blocks = 40;
        commitment_period_in_blocks = 20;
        reveal_activation_level =
          Some
            {
              blake2B = 0l;
              metadata = 0l;
              dal_page = 0l;
              dal_parameters = 0l;
              dal_attested_slots_validity_lag = 0l;
            };
        max_number_of_stored_cemented_commitments = 5;
        max_active_outbox_levels = 80;
        max_lookahead_in_blocks = 30_000l;
      };
    dal =
      {
        feature_enable = false;
        attestation_lag = 8;
        attestation_lags = [];
        dynamic_lag_enable = false;
        number_of_slots = 0;
        cryptobox_parameters =
          {
            redundancy_factor = 1;
            page_size = 4096;
            slot_size = 32768;
            number_of_shards = 1;
          };
      };
  }

(** {2 Shell headers} *)

(* Tenderbake fitness at round 0 without locked round, laid out as
   [Fitness_repr.to_raw] does: the injector reads the round from it. *)
let fitness ~level =
  let int32_to_bytes i =
    let b = Bytes.make 4 '\000' in
    Bytes.set_int32_be b 0 i ;
    b
  in
  [
    Bytes.of_string "\002";
    int32_to_bytes level;
    Bytes.empty;
    int32_to_bytes (-1l);
    int32_to_bytes 0l;
  ]

let make_shell ~level ~proto_level ~predecessor ~timestamp =
  {
    Block_header.level;
    proto_level;
    predecessor;
    timestamp;
    validation_passes = 4;
    operations_hash = Operation_list_list_hash.zero;
    fitness = fitness ~level;
    context = Context_hash.zero;
  }

let block_header shell = {Block_header.shell; protocol_data = Bytes.empty}

let hash_of_shell shell = Block_header.hash (block_header shell)

(* Like the Tezos genesis, block 0 has a fixed hash and is its own
   predecessor. Deriving the hash from the rollup gives each sandbox its own
   chain id. *)
let genesis_hash rollup_address =
  Block_hash.hash_string ["mock_l1_genesis"; Address.to_b58check rollup_address]

(** {2 Database} *)

let db_file_name = "mock_l1.sqlite"

module type B58 = sig
  type t

  val to_b58check : t -> string

  val of_b58check_opt : string -> t option
end

module Db = struct
  open Caqti_type.Std

  let from_encoding ~name encoding =
    custom
      ~encode:(fun v ->
        Data_encoding.Binary.to_string encoding v
        |> Result.map_error
             (Format.asprintf
                "Fail to encode %s for database: %a"
                name
                Data_encoding.Binary.pp_write_error))
      ~decode:(fun s ->
        Data_encoding.Binary.of_string encoding s
        |> Result.map_error
             (Format.asprintf
                "Fail to decode %s in database: %a"
                name
                Data_encoding.Binary.pp_read_error))
      octets

  (* Hashes are stored as base58 text so that the database can be inspected
     with the sqlite3 command line tool. *)
  let b58 (type h) ~name (module H : B58 with type t = h) =
    custom
      ~encode:(fun h -> Ok (H.to_b58check h))
      ~decode:(fun s ->
        match H.of_b58check_opt s with
        | Some h -> Ok h
        | None -> Error (Format.sprintf "Invalid %s %S in database" name s))
      string

  let block_hash = b58 ~name:"block hash" (module Block_hash)

  let operation_hash = b58 ~name:"operation hash" (module Operation_hash)

  let shell_header =
    from_encoding ~name:"shell_header" Block_header.shell_header_encoding

  let operation = from_encoding ~name:"operation" operation_encoding

  let receipt = from_encoding ~name:"receipt" receipt_encoding

  let params = from_encoding ~name:"params" params_encoding

  let block =
    product (fun hash header -> {hash; header})
    @@ proj block_hash (fun b -> b.hash)
    @@ proj shell_header (fun b -> b.header)
    @@ proj_end

  let pending_operation =
    product (fun hash operation -> {hash; operation})
    @@ proj operation_hash (fun (o : pending_operation) -> o.hash)
    @@ proj operation (fun (o : pending_operation) -> o.operation)
    @@ proj_end

  let included_operation =
    product (fun hash operation receipt -> {hash; operation; receipt})
    @@ proj operation_hash (fun (o : included_operation) -> o.hash)
    @@ proj operation (fun (o : included_operation) -> o.operation)
    @@ proj receipt (fun (o : included_operation) -> o.receipt)
    @@ proj_end

  module Q = struct
    open Sqlite.Request

    let insert_params =
      (params ->. unit) ~name:__FUNCTION__ ~table:"params"
      @@ {sql|INSERT INTO params (id, value) VALUES (0, ?)|sql}

    let select_params =
      (unit ->? params) ~name:__FUNCTION__ ~table:"params"
      @@ {sql|SELECT value FROM params WHERE id = 0|sql}

    let insert_block =
      (t2 int32 block ->. unit) ~name:__FUNCTION__ ~table:"blocks"
      @@ {sql|INSERT INTO blocks (level, hash, shell_header) VALUES (?, ?, ?)|sql}

    let select_block_by_level =
      (int32 ->? block) ~name:__FUNCTION__ ~table:"blocks"
      @@ {sql|SELECT hash, shell_header FROM blocks WHERE level = ?|sql}

    let select_block_by_hash =
      (block_hash ->? block) ~name:__FUNCTION__ ~table:"blocks"
      @@ {sql|SELECT hash, shell_header FROM blocks WHERE hash = ?|sql}

    let select_head =
      (unit ->? block) ~name:__FUNCTION__ ~table:"blocks"
      @@ {sql|SELECT hash, shell_header FROM blocks ORDER BY level DESC LIMIT 1|sql}

    let select_hashes_from_level =
      (t2 int32 int ->* block_hash) ~name:__FUNCTION__ ~table:"blocks"
      @@ {sql|
      SELECT hash FROM blocks WHERE level <= ? ORDER BY level DESC LIMIT ?
      |sql}

    let insert_block_operation =
      (t2 int32 (t2 (t2 int string) included_operation) ->. unit)
        ~name:__FUNCTION__
        ~table:"block_operations"
      @@ {sql|
      INSERT INTO block_operations
      (level, position, kind, hash, operation, receipt)
      VALUES (?, ?, ?, ?, ?, ?)
      |sql}

    let select_operations_of_level =
      (int32 ->* included_operation)
        ~name:__FUNCTION__
        ~table:"block_operations"
      @@ {sql|
      SELECT hash, operation, receipt FROM block_operations
      WHERE level = ? ORDER BY position ASC
      |sql}

    let select_operation_by_hash =
      (operation_hash ->? t2 int32 included_operation)
        ~name:__FUNCTION__
        ~table:"block_operations"
      @@ {sql|
      SELECT level, hash, operation, receipt FROM block_operations
      WHERE hash = ?
      |sql}

    (* [sqlite_sequence] keeps the last id handed out to the mempool; ids are
       never reused, even after the mempool is emptied. *)
    let next_mempool_seq =
      (unit ->! int64) ~name:__FUNCTION__ ~table:"mempool"
      @@ {sql|
      SELECT COALESCE((SELECT seq FROM sqlite_sequence WHERE name = 'mempool'), 0) + 1
      |sql}

    let insert_mempool =
      (t2 (t2 int64 string) pending_operation ->. unit)
        ~name:__FUNCTION__
        ~table:"mempool"
      @@ {sql|
      INSERT INTO mempool (id, kind, hash, operation) VALUES (?, ?, ?, ?)
      |sql}

    let select_mempool =
      (unit ->* pending_operation) ~name:__FUNCTION__ ~table:"mempool"
      @@ {sql|SELECT hash, operation FROM mempool ORDER BY id ASC|sql}

    let clear_mempool =
      (unit ->. unit) ~name:__FUNCTION__ ~table:"mempool"
      @@ {sql|DELETE FROM mempool|sql}
  end
end

module Migration = Sqlite.Migration.Make (struct
  let table_name = "migrations"

  let version = 0

  let all_migrations =
    [
      Sqlite.Migration.make_sql
        ~name:"initial"
        {sql|
        CREATE TABLE params (
          id INTEGER PRIMARY KEY CHECK (id = 0),
          value BLOB NOT NULL
        );
        CREATE TABLE blocks (
          level INTEGER PRIMARY KEY,
          hash TEXT NOT NULL UNIQUE,
          shell_header BLOB NOT NULL
        );
        CREATE TABLE block_operations (
          hash TEXT PRIMARY KEY,
          level INTEGER NOT NULL,
          position INTEGER NOT NULL,
          kind TEXT NOT NULL,
          operation BLOB NOT NULL,
          receipt BLOB NOT NULL
        );
        CREATE INDEX block_operations_level ON block_operations (level, position);
        CREATE TABLE mempool (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          hash TEXT NOT NULL UNIQUE,
          kind TEXT NOT NULL,
          operation BLOB NOT NULL
        )
        |sql};
    ]
end)

let open_db ~data_dir =
  let path = Filename.concat data_dir db_file_name in
  Sqlite.init ~path ~perm:Sqlite.Read_write @@ fun conn ->
  Sqlite.assert_in_transaction conn ;
  Sqlite.with_connection conn @@ fun db -> Migration.apply db ()

let with_db t k = Sqlite.use t.db @@ fun conn -> Sqlite.with_connection conn k

let with_db_transaction t k =
  Sqlite.use t.db @@ fun conn ->
  Sqlite.with_transaction conn @@ fun conn -> Sqlite.with_connection conn k

(** {2 Genesis} *)

(* What the protocol computes at origination: the hash of the PVM state right
   after the boot sector is installed. Done in a scratch context so that the
   node's own context directory is untouched until the node opens it. *)
let compute_genesis_commitment (module Plugin : Protocol_plugin_sig.S) ~data_dir
    ~kind ~boot_sector =
  let open Lwt_result_syntax in
  let scratch_dir = Filename.concat data_dir "mock_l1_genesis_scratch" in
  let (module C) = Plugin.Pvm.context kind in
  let* index =
    Context.load
      (module C)
      ~cache_size:Configuration.default_irmin_cache_size
      Access_mode.Read_write
      scratch_dir
  in
  let*! genesis_state_hash =
    Lwt.finalize
      (fun () ->
        let open Lwt_syntax in
        let state = Context.PVMState.empty index in
        let* () = Plugin.Pvm.set_initial_state kind ~empty:state in
        let* () = Plugin.Pvm.install_boot_sector kind state boot_sector in
        Plugin.Pvm.state_hash kind state)
      (fun () ->
        let open Lwt_syntax in
        let* () = Context.close index in
        Lwt_utils_unix.remove_dir scratch_dir)
  in
  return (Commitment.genesis_commitment ~origination_level ~genesis_state_hash)

let bootstrap_blocks ~rollup_address ~proto_level ~genesis_timestamp ~block_time
    =
  let genesis_hash = genesis_hash rollup_address in
  let genesis =
    {
      hash = genesis_hash;
      header =
        make_shell
          ~level:0l
          ~proto_level
          ~predecessor:genesis_hash
          ~timestamp:genesis_timestamp;
    }
  in
  let last_level =
    Int32.add origination_level bootstrap_levels_after_origination
  in
  let rec build rev_blocks (predecessor : block) =
    let level = Int32.succ predecessor.header.level in
    if level > last_level then List.rev rev_blocks
    else
      let header =
        make_shell
          ~level
          ~proto_level
          ~predecessor:predecessor.hash
          ~timestamp:(Time.Protocol.add predecessor.header.timestamp block_time)
      in
      let block = {hash = hash_of_shell header; header} in
      build (block :: rev_blocks) block
  in
  build [genesis] genesis

let create_chain db ~data_dir ~block_time
    {
      address;
      pvm_kind;
      boot_sector_file;
      boot_sector_content;
      proto;
      proto_constants;
      genesis_timestamp;
    } =
  let open Lwt_result_syntax in
  let*? (module Plugin : Protocol_plugin_sig.S) =
    Protocol_plugins.proto_plugin_for_protocol proto
  in
  let*? boot_sector =
    record_trace_eval
      (fun () ->
        error_of_fmt
          "%s does not hold a %s boot sector.%s"
          boot_sector_file
          (Kind.to_string pvm_kind)
          (match pvm_kind with
          | Wasm_2_0_0 ->
              " Boot sectors of this kind are hex encoded, like the \
               installer.hex produced by smart-rollup-installer."
          | Example_arith | Riscv -> ""))
      (Option.value_e
         ~error:
           [Rollup_node_errors.Unparsable_boot_sector {path = boot_sector_file}]
         (Plugin.Pvm.parse_boot_sector pvm_kind boot_sector_content))
  in
  let* genesis_commitment =
    compute_genesis_commitment
      (module Plugin)
      ~data_dir
      ~kind:pvm_kind
      ~boot_sector
  in
  let proto_level = 1 in
  let params =
    {
      rollup_address = address;
      kind = pvm_kind;
      boot_sector;
      protocol = proto;
      proto_level;
      origination_level;
      genesis_commitment;
      constants = proto_constants;
      chain_id = Chain_id.of_block_hash (genesis_hash address);
    }
  in
  let blocks =
    bootstrap_blocks
      ~rollup_address:address
      ~proto_level
      ~genesis_timestamp
      ~block_time
  in
  let* () =
    Sqlite.use db @@ fun conn ->
    Sqlite.with_transaction conn @@ fun conn ->
    Sqlite.with_connection conn @@ fun db ->
    let* () = Sqlite.Db.exec db Db.Q.insert_params params in
    List.iter_es
      (fun block ->
        Sqlite.Db.exec db Db.Q.insert_block (block.header.level, block))
      blocks
  in
  let*! () =
    Events.(emit bootstrapped) (address, pvm_kind, origination_level)
  in
  return params

(* Reads the chain parameters without opening the chain, so that the command
   can default the rollup address to the one the chain was created for. *)
let read_params ~data_dir =
  let open Lwt_result_syntax in
  let*! exists = Lwt_unix.file_exists (Filename.concat data_dir db_file_name) in
  if not exists then return_none
  else
    let* db = open_db ~data_dir in
    Lwt.finalize
      (fun () ->
        Sqlite.use db @@ fun conn ->
        Sqlite.with_connection conn @@ fun db ->
        Sqlite.Db.find_opt db Db.Q.select_params ())
      (fun () -> Sqlite.close db)

let init ~data_dir ~block_time ?genesis () =
  let open Lwt_result_syntax in
  let*! () = Lwt_utils_unix.create_dir data_dir in
  let* db = open_db ~data_dir in
  let* stored =
    Sqlite.use db @@ fun conn ->
    Sqlite.with_connection conn @@ fun db ->
    Sqlite.Db.find_opt db Db.Q.select_params ()
  in
  let* params =
    match (stored, genesis) with
    | Some params, None -> return params
    | Some params, Some _ ->
        let*! () = Events.(emit ignored_genesis_parameters) () in
        return params
    | None, Some genesis -> create_chain db ~data_dir ~block_time genesis
    | None, None ->
        failwith
          "The data directory %s holds no mock Layer 1 chain yet. Give a boot \
           sector with --boot-sector-file (and the PVM kind with --pvm-kind) \
           to create one."
          data_dir
  in
  let* head =
    Sqlite.use db @@ fun conn ->
    Sqlite.with_connection conn @@ fun db ->
    Sqlite.Db.find_opt db Db.Q.select_head ()
  in
  let* head =
    match head with
    | Some head -> return head
    | None -> failwith "The mock Layer 1 chain in %s has no block." data_dir
  in
  let*! () =
    if Option.is_none stored then Lwt.return_unit
    else Events.(emit resumed) head.header.level
  in
  return
    {
      db;
      params;
      block_time;
      heads_input = Lwt_watcher.create_input ();
      bake_lock = Lwt_mutex.create ();
      head;
      auto_bake = None;
    }

let stop_auto_bake t =
  match t.auto_bake with
  | None -> ()
  | Some loop ->
      t.auto_bake <- None ;
      Lwt.cancel loop

let close t =
  (* Stop the loop first: a tick landing after the database is closed would
     reopen it and bake a block the node never sees. *)
  stop_auto_bake t ;
  Sqlite.close t.db

(** {2 Read accessors} *)

let params t = t.params

let head t = t.head

let genesis_info t =
  {
    Node_context.level = t.params.origination_level;
    commitment_hash = Commitment.hash t.params.genesis_commitment;
  }

let lcc t =
  {
    Node_context.commitment = Commitment.hash t.params.genesis_commitment;
    level = t.params.origination_level;
  }

let find_block_by_hash t hash =
  if Block_hash.equal hash t.head.hash then Lwt_result_syntax.return_some t.head
  else
    with_db t @@ fun db -> Sqlite.Db.find_opt db Db.Q.select_block_by_hash hash

let find_block_by_level t level =
  if Int32.equal level t.head.header.level then
    Lwt_result_syntax.return_some t.head
  else
    with_db t @@ fun db ->
    Sqlite.Db.find_opt db Db.Q.select_block_by_level level

let block_by_level t level =
  let open Lwt_result_syntax in
  let* block = find_block_by_level t level in
  match block with
  | Some block -> return block
  | None -> failwith "Mock Layer 1: no block at level %ld" level

let block_by_hash t hash =
  let open Lwt_result_syntax in
  let* block = find_block_by_hash t hash in
  match block with
  | Some block -> return block
  | None -> failwith "Mock Layer 1: unknown block %a" Block_hash.pp hash

let hashes_from_level t ~level ~length =
  with_db t @@ fun db ->
  Sqlite.Db.collect_list db Db.Q.select_hashes_from_level (level, length)

let operations t block_hash =
  let open Lwt_result_syntax in
  let* block = block_by_hash t block_hash in
  with_db t @@ fun db ->
  Sqlite.Db.collect_list db Db.Q.select_operations_of_level block.header.level

let find_operation t hash =
  with_db t @@ fun db ->
  Sqlite.Db.find_opt db Db.Q.select_operation_by_hash hash

let mempool t =
  with_db t @@ fun db -> Sqlite.Db.collect_list db Db.Q.select_mempool ()

let heads_stream t =
  let stream, stopper = Lwt_watcher.create_stream t.heads_input in
  (* Read the head after the stream is created: a block baked in between shows
     up twice, which is harmless, rather than not at all. *)
  let head = t.head in
  ( Lwt_stream.append
      (Lwt_stream.return (head.hash, block_header head.header))
      stream,
    stopper )

(** {2 Writes} *)

let pending_messages_count db =
  let open Lwt_result_syntax in
  let+ pending = Sqlite.Db.collect_list db Db.Q.select_mempool () in
  List.fold_left
    (fun acc (op : pending_operation) ->
      acc + num_messages_of_content op.operation.content)
    0
    pending

(* A message the protocol refuses would make the daemon fail on the block that
   includes it, and the block is persisted, so every restart would replay the
   failure. Run the protocol's own check at injection time instead. *)
let validate_messages t messages =
  let open Result_syntax in
  let* (module Plugin : Protocol_plugin_sig.S) =
    Protocol_plugins.proto_plugin_for_protocol t.params.protocol
  in
  List.iter_e
    (function
      | External payload ->
          let+ (_ : string) =
            record_trace_eval
              (fun () ->
                error_of_fmt
                  "Mock Layer 1: the protocol refuses this external message of \
                   %d bytes, its limit is %d"
                  (String.length payload)
                  Plugin.Batcher_constants.message_size_limit)
              (Plugin.Inbox.serialize_external_message payload)
          in
          ()
      | Serialized message ->
          (* Only the size is checked: the plugins expose no deserialization,
             so a payload that is not a valid serialized inbox message is the
             caller's responsibility. *)
          error_unless
            Compare.Int.(
              String.length message
              <= Plugin.Batcher_constants.message_size_limit)
            (error_of_fmt
               "Mock Layer 1: serialized message of %d bytes, the protocol \
                accepts at most %d"
               (String.length message)
               Plugin.Batcher_constants.message_size_limit))
    messages

let inject_messages t messages =
  let open Lwt_result_syntax in
  let*? () = validate_messages t messages in
  let* hashes, pending =
    with_db_transaction t @@ fun db ->
    let* hashes =
      List.map_es
        (fun content ->
          let* seq = Sqlite.Db.find db Db.Q.next_mempool_seq () in
          let operation = {branch = t.head.hash; seq; content} in
          let hash = hash_operation operation in
          let+ () =
            Sqlite.Db.exec
              db
              Db.Q.insert_mempool
              ((seq, kind_of_content content), {hash; operation})
          in
          hash)
        (contents_of_messages messages)
    in
    let+ pending = pending_messages_count db in
    (hashes, pending)
  in
  let*! () = Events.(emit injected_messages) (List.length messages, pending) in
  return (hashes, pending)

let bake ?timestamp t =
  let open Lwt_result_syntax in
  Lwt_mutex.with_lock t.bake_lock @@ fun () ->
  let predecessor = t.head in
  let level = Int32.succ predecessor.header.level in
  let*? timestamp =
    match timestamp with
    | None -> Ok (Time.Protocol.add predecessor.header.timestamp t.block_time)
    | Some timestamp ->
        if Time.Protocol.compare timestamp predecessor.header.timestamp <= 0
        then
          error_with
            "Mock Layer 1: timestamp %a is not after the predecessor's (%a)"
            Time.Protocol.pp_hum
            timestamp
            Time.Protocol.pp_hum
            predecessor.header.timestamp
        else Ok timestamp
  in
  let header =
    make_shell
      ~level
      ~proto_level:t.params.proto_level
      ~predecessor:predecessor.hash
      ~timestamp
  in
  let hash = hash_of_shell header in
  let block = {hash; header} in
  let* included =
    with_db_transaction t @@ fun db ->
    let* pending = Sqlite.Db.collect_list db Db.Q.select_mempool () in
    let* () = Sqlite.Db.exec db Db.Q.clear_mempool () in
    let* () = Sqlite.Db.exec db Db.Q.insert_block (level, block) in
    let included =
      List.map
        (fun ({hash; operation} : pending_operation) ->
          {hash; operation; receipt = Applied})
        pending
    in
    let+ () =
      List.iteri_es
        (fun position (op : included_operation) ->
          Sqlite.Db.exec
            db
            Db.Q.insert_block_operation
            (level, ((position, kind_of_content op.operation.content), op)))
        included
    in
    included
  in
  t.head <- block ;
  Lwt_watcher.notify t.heads_input (hash, block_header header) ;
  let num_messages =
    List.fold_left
      (fun acc (op : included_operation) ->
        acc + num_messages_of_content op.operation.content)
      0
      included
  in
  let*! () = Events.(emit baked_block) (level, hash, num_messages) in
  return {level; block_hash = hash; num_messages}

let start_auto_bake t =
  let open Lwt_syntax in
  let period = Int64.to_float t.block_time in
  let rec loop failures =
    (* Back off on repeated failures, so that a persistent one does not fill
       the logs at every block time. *)
    let capped = if Compare.Int.(failures > 6) then 6 else failures in
    let* () = Lwt_unix.sleep (period *. Float.of_int (1 lsl capped)) in
    let* result =
      Lwt.catch (fun () -> bake t) (fun exn -> Lwt.return_error [Exn exn])
    in
    match result with
    | Ok (_ : baked) -> loop 0
    | Error trace ->
        let* () = Events.(emit auto_bake_error) trace in
        loop (failures + 1)
  in
  let promise =
    Lwt.catch
      (fun () ->
        let* () = Events.(emit auto_bake_started) t.block_time in
        loop 0)
      (function
        | Lwt.Canceled -> return_unit
        | exn -> Events.(emit auto_bake_error) [Exn exn])
  in
  t.auto_bake <- Some promise ;
  Lwt.dont_wait (fun () -> promise) (fun _exn -> ())
