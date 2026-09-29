(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(* SPDX-FileCopyrightText: 2026 Trilitech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

(** Shared scaffolding for the NDS-vs-Irmin storage benchmarks: the
    workload description, the deterministic key/value generation, and the
    result type with its reporting helpers.

    The goal is to measure raw key-value throughput of the two on-disk
    backends on a single database:

    - populate a fresh database with [n_populate] key/value pairs,
    - commit and check out fresh (so the working state starts from disk),
    - run [n_ops] operations split 50/50 between reads and writes, where
      writes are themselves split between updates of existing keys and
      inserts of brand new keys,
    - finish with a root-hash computation.

    The same {!workload} is handed to both backends so they perform
    exactly the same sequence of operations on identical data. *)

(** Wall-clock timer. *)
let now = Unix.gettimeofday

(** Benchmark parameters, typically overridden from the command line. *)
type params = {
  n_populate : int;  (** Number of key/value pairs inserted before commit. *)
  n_ops : int;  (** Number of read/write operations in the timed phase. *)
  hash_every : int;
      (** Compute a root hash every [hash_every] operations during the
          timed phase (in addition to a final one). *)
  commit_per_block : bool;
      (** If [true], commit at finalization boundaries instead of computing an
          in-memory root hash. *)
  commit_every_block : int;
      (** When [commit_per_block] is [true], commit every
          [commit_every_block] blocks. A block is [hash_every] operations. *)
  checkout_per_block : bool;
      (** If [true], check out the committed context afresh before each block,
          as a node replaying blocks from disk would. Implies
          [commit_per_block] (a checkout needs a commit to target). *)
  read_ratio : float;  (** Fraction of operations that are reads. *)
  insert_ratio : float;
      (** Among write operations, the fraction that insert a brand new key
          (the rest update an existing key). Set to [0.] to keep the
          context size fixed. *)
  key_size : int;  (** Key length in bytes (32 by default). *)
  value_size : int;  (** Value length in bytes (32 by default). *)
  seed : int;  (** PRNG seed, for reproducible workloads. *)
  base_dir : string;  (** Directory under which each backend stores its data. *)
  keep : bool;  (** Whether to keep the on-disk data after the run. *)
  prepare_only : bool;
      (** If [true], populate and commit the initial context, write metadata,
          and skip the timed phase. *)
  reuse_prepared : bool;
      (** If [true], skip population and check out a previously prepared
          context from metadata in [base_dir]. *)
}

(** A single operation of the timed phase. The [int] is an index into the
    workload's {!field:keys} / value arrays. *)
type trace_op =
  | Store_has of string
  | Store_read of string * int
  | Store_read_all of string * int
  | Store_read_slice of string * int
  | Store_value_size of string
  | Store_write of string * int
  | Store_write_all of string * int
  | Store_delete of string
  | Store_copy of {from_path : string; to_path : string}
  | Store_move of {from_path : string; to_path : string}
  | Store_get_hash of string

let trace_op_path = function
  | Store_has p
  | Store_read (p, _)
  | Store_read_all (p, _)
  | Store_read_slice (p, _)
  | Store_value_size p
  | Store_write (p, _)
  | Store_write_all (p, _)
  | Store_delete p
  | Store_get_hash p ->
      Some p
  | Store_copy _ | Store_move _ -> None

let trace_op_is_read = function
  | Store_has _ | Store_read _ | Store_read_all _ | Store_read_slice _
  | Store_value_size _ | Store_get_hash _ ->
      true
  | Store_write _ | Store_write_all _ | Store_delete _ | Store_copy _
  | Store_move _ ->
      false

let trace_op_is_write op = not (trace_op_is_read op)

let path_to_irmin_key path =
  String.split_on_char '/' path |> List.filter (fun s -> s <> "")

let path_to_nds_key path = Bytes.of_string (Digest.to_hex (Digest.string path))

let trace_value path size =
  let size = max 0 size in
  let b = Bytes.create size in
  for i = 0 to size - 1 do
    Bytes.set b i (Char.chr (Stdlib.Hashtbl.hash (path, i) land 0xff))
  done ;
  b

type op =
  | Read of int  (** Read the value associated with an existing key. *)
  | Update of int  (** Overwrite the value of an existing key. *)
  | Insert of int  (** Associate a value with a brand new key. *)
  | Trace of trace_op

(** A fully materialised workload, shared by every backend. *)
type workload = {
  ops : op array;  (** The timed operation sequence. *)
  keys : bytes array;
      (** [keys.(i)] is the i-th key (distinct 32-byte blob). *)
  insert_values : bytes array;  (** Values used for populate and insert ops. *)
  update_values : bytes array;  (** Values used for update ops. *)
  n_populate : int;
  total_keys : int;  (** [n_populate] plus the number of inserts. *)
  n_reads : int;
  n_updates : int;
  n_inserts : int;
  initial_values : (string * int) list;
      (** Initial durable paths and value sizes for trace-driven workloads. *)
}

(** The measurements collected from one backend run. Times are in seconds. *)
type result = {
  backend : string;
  root_hash : bytes;
  populate_time : float;
  commit_time : float;
  checkout_time : float;
  read_time : float;
  update_time : float;
  insert_time : float;
  n_root_hashes : int;
      (** Number of root hashes computed at block boundaries. *)
  root_hash_time : float;  (** Total time spent on those root hashes. *)
  n_commits : int;  (** Number of per-block commits in the timed phase. *)
  commit_loop_time : float;  (** Total time spent on those per-block commits. *)
  n_checkouts : int;  (** Number of per-block checkouts in the timed phase. *)
  checkout_loop_time : float;
      (** Total time spent on those per-block checkouts. *)
}

(** [fill seed size] produces a deterministic [size]-byte blob that looks
    pseudo-random (so keys spread across the Merkle/AVL trees the way real
    hashed storage paths would), fully determined by [seed]. Uses a small
    xorshift64 generator. *)
let fill seed size =
  let b = Bytes.create size in
  let state = ref Int64.(logxor (of_int seed) 0x9E3779B97F4A7C15L) in
  let next () =
    let x = !state in
    let x = Int64.logxor x (Int64.shift_left x 13) in
    let x = Int64.logxor x (Int64.shift_right_logical x 7) in
    let x = Int64.logxor x (Int64.shift_left x 17) in
    state := x ;
    x
  in
  let i = ref 0 in
  while !i < size do
    let w = next () in
    let m = min 8 (size - !i) in
    for j = 0 to m - 1 do
      let byte =
        Int64.(to_int (logand (shift_right_logical w (8 * j)) 0xffL))
      in
      Bytes.set b (!i + j) (Char.chr byte)
    done ;
    i := !i + m
  done ;
  b

(** [make_workload params] materialises the full operation sequence and the
    key/value arrays.

    Each op is a read with probability [read_ratio]; otherwise it is a write,
    which is an insert with probability [insert_ratio] and an update
    otherwise. Reads and updates only ever target keys that already exist at
    that point in the sequence (indices in [\[0, n_live)]), so every read and
    update hits a live key. Inserts allocate fresh indices
    [n_populate, n_populate + 1, ...]. When the context is empty the op is
    forced to an insert. *)
let make_workload params =
  let rng = Random.State.make [|params.seed|] in
  let ops = Array.make params.n_ops (Read 0) in
  let n_live = ref params.n_populate in
  let n_reads = ref 0 and n_updates = ref 0 and n_inserts = ref 0 in
  for k = 0 to params.n_ops - 1 do
    if !n_live = 0 then (
      ops.(k) <- Insert !n_live ;
      incr n_inserts ;
      incr n_live)
    else if Random.State.float rng 1.0 < params.read_ratio then (
      ops.(k) <- Read (Random.State.int rng !n_live) ;
      incr n_reads)
    else if Random.State.float rng 1.0 < params.insert_ratio then (
      ops.(k) <- Insert !n_live ;
      incr n_inserts ;
      incr n_live)
    else (
      ops.(k) <- Update (Random.State.int rng !n_live) ;
      incr n_updates)
  done ;
  let total_keys = !n_live in
  let keys = Array.init total_keys (fun i -> fill i params.key_size) in
  let insert_values =
    Array.init total_keys (fun i -> fill (i lxor 0x1000_0000) params.value_size)
  in
  let update_values =
    Array.init total_keys (fun i -> fill (i lxor 0x2000_0000) params.value_size)
  in
  {
    ops;
    keys;
    insert_values;
    update_values;
    n_populate = params.n_populate;
    total_keys;
    n_reads = !n_reads;
    n_updates = !n_updates;
    n_inserts = !n_inserts;
    initial_values = [];
  }

let setup_trace =
  [
    Store_has "/evm/keep_events";
    Store_read_slice ("/evm/events/length", 8);
    Store_delete "/evm/events/length";
    Store_write ("/evm/info_per_level/timestamp", 8);
    Store_write ("/evm/l1_level", 4);
    Store_read_slice ("/chunked_transactions/tx/num_chunks", 2);
    Store_write ("/chunked_transactions/tx/num_chunks", 2);
    Store_write ("/chunked_transactions/tx/chunk_hashes", 68);
    Store_read_all ("/chunked_transactions/tx/chunk_hashes", 68);
    Store_write ("/chunked_transactions/tx/1", 590);
    Store_write ("/chunked_transactions/tx/0", 2048);
    Store_write ("/chunked_transactions/tx/0", 1959);
    Store_read ("/chunked_transactions/tx/0", 2048);
    Store_read ("/chunked_transactions/tx/1", 2048);
    Store_delete "/chunked_transactions/tx/0";
    Store_delete "/chunked_transactions/tx/1";
    Store_delete "/chunked_transactions/tx/num_chunks";
    Store_delete "/chunked_transactions/tx/chunk_hashes";
    Store_write_all ("/evm/blueprints/0/0", 48027);
    Store_read_all ("/evm/blueprints/0/0", 48027);
    Store_delete "/tmp";
    Store_copy
      {from_path = "/evm/world_state"; to_path = "/tmp/evm/world_state"};
  ]

let pseudo_hex prefix len i =
  let rec loop acc n =
    if String.length acc >= len then String.sub acc 0 len
    else
      loop
        (acc
        ^ Digest.to_hex (Digest.string (Printf.sprintf "%s:%d:%d" prefix i n)))
        (n + 1)
  in
  loop "" 0

let account_path address = "/tmp/evm/world_state/eth_accounts/" ^ address

let code_path code_hash = "/tmp/evm/world_state/eth_codes/" ^ code_hash

let transaction_trace_for ~sender ~receiver ~contract ~code_hash
    ~empty_code_hash ~slot_a ~slot_b =
  let sender_info = account_path sender ^ "/info" in
  let receiver_info = account_path receiver ^ "/info" in
  let contract_info = account_path contract ^ "/info" in
  let contract_storage slot = account_path contract ^ "/storage/" ^ slot in
  let empty_code = code_path empty_code_hash in
  let contract_code = code_path code_hash in
  [
    Store_read (sender_info, 77);
    Store_read_all (empty_code ^ "/code", 0);
    Store_read (sender_info, 77);
    Store_read (sender_info, 77);
    Store_read (contract_info, 77);
    Store_read_all (contract_code ^ "/code", 3434);
    Store_read (contract_storage slot_a, 32);
    Store_read (contract_storage slot_b, 32);
    Store_read (receiver_info, 77);
    Store_has (empty_code ^ "/code");
    Store_read (empty_code ^ "/ref_count", 8);
    Store_write (empty_code ^ "/ref_count", 8);
    Store_write (sender_info, 77);
    Store_has (contract_code ^ "/code");
    Store_read (contract_code ^ "/ref_count", 8);
    Store_write (contract_code ^ "/ref_count", 8);
    Store_write (contract_storage slot_a, 32);
    Store_write (contract_storage slot_b, 32);
    Store_read (sender_info, 77);
    Store_write (sender_info, 77);
    Store_read ("/tmp/evm/world_state/fees/burned", 32);
    Store_write ("/tmp/evm/world_state/fees/burned", 32);
  ]

let block_creation_trace =
  [
    Store_read_slice ("/tmp/evm/world_state/fees/last_timestamp", 8);
    Store_write ("/tmp/evm/world_state/fees/last_timestamp", 8);
    Store_read_slice ("/tmp/evm/world_state/fees/backlog", 8);
    Store_write ("/tmp/evm/world_state/fees/backlog", 8);
    Store_get_hash "/tmp/evm/world_state/eth_accounts";
    Store_write_all
      ("/tmp/evm/world_state/blocks/current/transactions_receipts", 131220);
    Store_write_all
      ("/tmp/evm/world_state/blocks/current/transactions_objects", 77927);
    Store_write_all ("/tmp/evm/world_state/blocks/current/block", 7368);
    Store_move
      {from_path = "/tmp/evm/world_state"; to_path = "/evm/world_state"};
    Store_delete "/evm/blueprints/0/0";
    Store_delete "/evm/blueprints/0/generation";
    Store_delete "/evm/blueprints/0/nb_chunks";
    Store_write_all ("/evm/current_block_header", 147);
    Store_write_all ("/evm/events/0", 71);
    Store_read ("/evm/chain_id", 32);
    Store_read_all ("/evm/kernel_version", 40);
    Store_read
      ( "/evm/world_state/eth_accounts/0000000000000000000000000000000000000000/info",
        77 );
    Store_read
      ( "/evm/world_state/eth_accounts/ff00000000000000000000000000000000000001/info",
        77 );
    Store_read
      ( "/evm/world_state/eth_accounts/ff00000000000000000000000000000000000002/info",
        77 );
  ]

let transaction_trace_length =
  List.length
    (transaction_trace_for
       ~sender:(pseudo_hex "sender" 40 0)
       ~receiver:(pseudo_hex "receiver" 40 0)
       ~contract:(pseudo_hex "contract" 40 0)
       ~code_hash:(pseudo_hex "code" 64 0)
       ~empty_code_hash:(pseudo_hex "empty_code" 64 0)
       ~slot_a:(pseudo_hex "slot_a" 64 0)
       ~slot_b:(pseudo_hex "slot_b" 64 0))

let trace_ops_per_block ~tx_per_block =
  List.length setup_trace
  + (tx_per_block * transaction_trace_length)
  + List.length block_creation_trace

let make_trace_workload (params : params) ~blocks ~tx_per_block ~n_accounts
    ~n_contracts =
  let n_accounts = max 2 n_accounts in
  let n_contracts = max 1 n_contracts in
  let account i = pseudo_hex "account" 40 (i mod n_accounts) in
  let contract i = pseudo_hex "contract" 40 (i mod n_contracts) in
  let code_hash i = pseudo_hex "code" 64 (i mod n_contracts) in
  let empty_code_hash = pseudo_hex "empty_code" 64 0 in
  let slot_a i = pseudo_hex "slot_a" 64 (i mod n_contracts) in
  let slot_b i = pseudo_hex "slot_b" 64 (i mod n_contracts) in
  let ops = ref [] in
  for block = 0 to blocks - 1 do
    ops := List.rev_append setup_trace !ops ;
    for tx = 0 to tx_per_block - 1 do
      let i = (block * tx_per_block) + tx in
      let tx_trace =
        transaction_trace_for
          ~sender:(account i)
          ~receiver:(account (i + 1))
          ~contract:(contract i)
          ~code_hash:(code_hash i)
          ~empty_code_hash
          ~slot_a:(slot_a i)
          ~slot_b:(slot_b i)
      in
      ops := List.rev_append tx_trace !ops
    done ;
    ops := List.rev_append block_creation_trace !ops
  done ;
  let trace_ops = List.rev !ops in
  let n_reads = List.length (List.filter trace_op_is_read trace_ops) in
  let n_updates = List.length (List.filter trace_op_is_write trace_ops) in
  let initial = Stdlib.Hashtbl.create 128 in
  let remember p size =
    let previous =
      Option.value ~default:0 (Stdlib.Hashtbl.find_opt initial p)
    in
    Stdlib.Hashtbl.replace initial p (max previous size)
  in
  let tmp_world_state_prefix = "/tmp/evm/world_state" in
  let base_world_state_prefix = "/evm/world_state" in
  let remember_durable_path p size =
    if
      String.length p >= String.length tmp_world_state_prefix
      && String.sub p 0 (String.length tmp_world_state_prefix)
         = tmp_world_state_prefix
    then
      let suffix =
        String.sub
          p
          (String.length tmp_world_state_prefix)
          (String.length p - String.length tmp_world_state_prefix)
      in
      remember (base_world_state_prefix ^ suffix) size
    else remember p size
  in
  List.iter
    (function
      | Store_read (p, size)
      | Store_read_all (p, size)
      | Store_read_slice (p, size)
      | Store_write (p, size)
      | Store_write_all (p, size) ->
          remember_durable_path p (max 8 size)
      | Store_value_size p | Store_has p | Store_get_hash p ->
          remember_durable_path p 8
      | Store_delete _ -> ()
      | Store_copy {from_path; _} | Store_move {from_path; _} ->
          remember_durable_path (from_path ^ "/fees/burned") 32)
    trace_ops ;
  for i = 0 to params.n_populate - 1 do
    remember (Printf.sprintf "/evm/world_state/dummy/%08d" i) params.value_size
  done ;
  let initial_values =
    Stdlib.Hashtbl.fold (fun k v acc -> (k, v) :: acc) initial []
  in
  {
    ops = Array.of_list (List.map (fun op -> Trace op) trace_ops);
    keys = [||];
    insert_values = [||];
    update_values = [||];
    n_populate = List.length initial_values;
    total_keys = List.length initial_values;
    n_reads;
    n_updates;
    n_inserts = 0;
    initial_values;
  }

let metadata_file dir = Filename.concat dir "prepared_context.meta"

let write_prepared_metadata dir (params : params) root_hash =
  let oc = open_out (metadata_file dir) in
  Fun.protect
    ~finally:(fun () -> close_out oc)
    (fun () ->
      Printf.fprintf oc "version=2\n" ;
      Printf.fprintf oc "n_populate=%d\n" params.n_populate ;
      Printf.fprintf oc "key_size=%d\n" params.key_size ;
      Printf.fprintf oc "value_size=%d\n" params.value_size ;
      Printf.fprintf oc "seed=%d\n" params.seed ;
      Printf.fprintf oc "root_hash=%s\n" (Hex.show (Hex.of_bytes root_hash)))

let read_prepared_metadata dir (params : params) =
  let file = metadata_file dir in
  if not (Sys.file_exists file) then
    Stdlib.failwith
      (Printf.sprintf "missing prepared context metadata: %s" file) ;
  let ic = open_in file in
  let fields = Stdlib.Hashtbl.create 8 in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () ->
      (try
         while true do
           match String.split_on_char '=' (input_line ic) with
           | [k; v] -> Stdlib.Hashtbl.replace fields k v
           | _ -> ()
         done
       with End_of_file -> ()) ;
      let get k =
        match Stdlib.Hashtbl.find_opt fields k with
        | Some v -> v
        | None ->
            Stdlib.failwith
              (Printf.sprintf "prepared metadata %s misses field %s" file k)
      in
      let check_int k expected =
        let actual = int_of_string (get k) in
        if actual <> expected then
          Stdlib.failwith
            (Printf.sprintf
               "prepared metadata mismatch for %s: got %d, expected %d"
               k
               actual
               expected)
      in
      (match get "version" with
      | "2" -> ()
      | version ->
          Stdlib.failwith
            (Printf.sprintf
               "prepared metadata version mismatch: got %s, expected 2"
               version)) ;
      check_int "n_populate" params.n_populate ;
      check_int "key_size" params.key_size ;
      check_int "value_size" params.value_size ;
      check_int "seed" params.seed ;
      match Hex.to_bytes (`Hex (get "root_hash")) with
      | Some bytes -> bytes
      | None -> Stdlib.failwith "invalid prepared root_hash hex")

let empty_result ~backend ~root_hash ~populate_time ~commit_time =
  {
    backend;
    root_hash;
    populate_time;
    commit_time;
    checkout_time = 0.;
    read_time = 0.;
    update_time = 0.;
    insert_time = 0.;
    n_root_hashes = 0;
    root_hash_time = 0.;
    n_commits = 0;
    commit_loop_time = 0.;
    n_checkouts = 0;
    checkout_loop_time = 0.;
  }

(** The interface a benchmark backend must implement. *)
module type BACKEND = sig
  val name : string

  (** [run params workload] executes the whole scenario against a fresh
      on-disk store (created under [params.base_dir]) and returns the
      collected measurements. *)
  val run : params -> workload -> result Lwt.t
end

(** Whether a root hash should be taken right after the (0-based) operation
    index [k], i.e. every [hash_every] operations. *)
let commit_interval_ops params =
  if params.commit_per_block then
    params.hash_every * max 1 params.commit_every_block
  else params.hash_every

let hash_now params k =
  let every = commit_interval_ops params in
  every > 0 && (k + 1) mod every = 0

let rate count seconds =
  if seconds > 0. then float_of_int count /. seconds else 0.

(** Total number of operations executed in the timed phase. *)
let total_ops w = w.n_reads + w.n_updates + w.n_inserts

(** Time spent on read/write operations alone (excluding hashing). *)
let op_time r = r.read_time +. r.update_time +. r.insert_time

(** Raw operation throughput, i.e. ignoring per-block finalization. *)
let raw_ops_per_s w r = rate (total_ops w) (op_time r)

(** Time spent finalizing blocks: root hashing and/or committing. *)
let finalize_time r = r.root_hash_time +. r.commit_loop_time

(** Number of block finalizations (root hashes and/or commits). *)
let n_finalizations r = r.n_root_hashes + r.n_commits

(** Total per-block overhead: checkout + finalize (hash/commit). *)
let block_overhead_time r = finalize_time r +. r.checkout_loop_time

(** Effective operation throughput once all per-block overhead (checkout and
    root hash / commit) is folded in. This is the sustainable rate: ops divided
    by the time to check out, apply them, and finalize the state each block. *)
let effective_ops_per_s w r =
  rate (total_ops w) (op_time r +. block_overhead_time r)

(** Average time (seconds) of a single block finalization. *)
let avg_finalize_time r =
  let n = n_finalizations r in
  if n > 0 then finalize_time r /. float_of_int n else 0.

(** Average time (seconds) of a single per-block checkout. *)
let avg_checkout_time r =
  if r.n_checkouts > 0 then r.checkout_loop_time /. float_of_int r.n_checkouts
  else 0.

(** Pretty-print a count of operations-per-second in a human-friendly unit. *)
let pp_rate ppf r =
  if r >= 1_000_000. then Format.fprintf ppf "%.2f M ops/s" (r /. 1_000_000.)
  else if r >= 1_000. then Format.fprintf ppf "%.2f k ops/s" (r /. 1_000.)
  else Format.fprintf ppf "%.0f ops/s" r

let print_workload w =
  Format.printf
    "@[<v>Workload:@,\
    \  populate keys : %d@,\
    \  timed ops     : %d@,\
    \    reads   : %d (%.1f%%)@,\
    \    updates : %d (%.1f%%)@,\
    \    inserts : %d (%.1f%%)@,\
    \  total keys    : %d@]@."
    w.n_populate
    (Array.length w.ops)
    w.n_reads
    (100. *. float_of_int w.n_reads /. float_of_int (Array.length w.ops))
    w.n_updates
    (100. *. float_of_int w.n_updates /. float_of_int (Array.length w.ops))
    w.n_inserts
    (100. *. float_of_int w.n_inserts /. float_of_int (Array.length w.ops))
    w.total_keys

let print_result w r =
  let write_time = r.update_time +. r.insert_time in
  let n_writes = w.n_updates + w.n_inserts in
  let finalize_label =
    if r.n_commits > 0 then "commits    " else "root hashes"
  in
  Format.printf
    "@[<v>== %s ==@,\
    \  root hash        : %s@,\
    \  populate (%d)     : %.3f s (%a)@,\
    \  commit            : %.3f s@,\
    \  checkout          : %.3f s@,\
    \  reads   (%d)      : %.3f s (%a)@,\
    \  updates (%d)      : %.3f s (%a)@,\
    \  inserts (%d)      : %.3f s (%a)@,\
    \  writes  (%d)      : %.3f s (%a)@,\
    \  checkouts   (%d)  : %.3f s total (%.3f ms avg)@,\
    \  %s (%d)  : %.3f s total (%.3f ms avg)@]@."
    r.backend
    (Hex.show (Hex.of_bytes r.root_hash))
    w.n_populate
    r.populate_time
    pp_rate
    (rate w.n_populate r.populate_time)
    r.commit_time
    r.checkout_time
    w.n_reads
    r.read_time
    pp_rate
    (rate w.n_reads r.read_time)
    w.n_updates
    r.update_time
    pp_rate
    (rate w.n_updates r.update_time)
    w.n_inserts
    r.insert_time
    pp_rate
    (rate w.n_inserts r.insert_time)
    n_writes
    write_time
    pp_rate
    (rate n_writes write_time)
    r.n_checkouts
    r.checkout_loop_time
    (1000. *. avg_checkout_time r)
    finalize_label
    (n_finalizations r)
    (finalize_time r)
    (1000. *. avg_finalize_time r)
