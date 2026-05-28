(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Empirical on-disk size measurement of the smart-rollup WASM PVM durable
    storage for two address-registry layouts.

    This is NOT a formula/prediction: it writes the real durable-storage values
    through the real durable-storage write path (Durable.write_value_exn /
    chunked_byte_vector / Tezos_tree_encoding), into a REAL on-disk Irmin
    context (Tezos_context_disk.Context, the production branching-32 variant),
    commits, flushes/closes the store, then measures the on-disk directory size.

    Layouts compared:
      - FLAT  (naive)    : one durable value per address at
                           /address_registry/<hex(addr)>, value = zarith index.
      - BUCKETED (optim) : N/16-ish buckets at /reg/b/<id>, each value =
                           sorted concatenation of 26-byte (addr ++ idx_u32_le)
                           records.
      - EMPTY (baseline) : empty durable, to isolate Irmin's fixed overhead.

    Invocation:
      dune exec src/lib_scoru_wasm/test/bench_address_registry_disk.exe
      dune exec src/lib_scoru_wasm/test/bench_address_registry_disk.exe -- 100000
      BENCH_1M=1 dune exec \
        src/lib_scoru_wasm/test/bench_address_registry_disk.exe -- 1000000
*)

module Context = Tezos_context_disk.Context
module Tree_encoding = Tezos_tree_encoding
open Tezos_scoru_wasm
open Lwt.Syntax

let return = Lwt.return

let return_unit = Lwt.return_unit

(* ------------------------------------------------------------------ *)
(* On-disk Irmin tree backend for Tezos_tree_encoding                  *)
(* ------------------------------------------------------------------ *)

type Tree_encoding.tree_instance += Tree of Context.tree

module Tree : Tree_encoding.TREE with type tree = Context.tree = struct
  type tree = Context.tree

  include Context.Tree

  let select = function
    | Tree t -> t
    | _ -> raise Tree_encoding.Incorrect_tree_type

  let wrap t = Tree t
end

module Tree_encoding_runner = Tree_encoding.Runner.Make (Tree)

(* ------------------------------------------------------------------ *)
(* Address generation                                                  *)
(* ------------------------------------------------------------------ *)

module H = Tezos_crypto.Blake2B.Make_minimal_with_data (struct
  let name = "bench_addr"

  let title = "bench_addr"

  let size = Some 32
end)

(* Canonical Tezos address byte width is 22 (1 address-tag byte + 1
   key-hash-tag byte + 20-byte ed25519 hash for an implicit tz1), mirroring
   the kernel's [AddressHash::BYTE_SIZE] / [bucket_records::ADDR_SIZE]. The
   record below is therefore 26 bytes (22 addr + 4 LE index), byte-identical
   to the kernel's bucket record, so the on-disk footprint measured here is
   the footprint the real integrated [index_address] produces. *)

(* addr_i: the SAME canonical 22-byte encoding the kernel test harness produces
   for index [i], i.e. AddressHash::Implicit(Ed25519(blake2b(i le)[..20])).
   to_bytes_vec for an implicit tz1 is [0x00; 0x00; <20-byte hash>]:
   - 0x00 = TAG_IMPLICIT
   - 0x00 = ed25519 key-hash tag (PublicKeyHash bin_write prefix)
   - 20 bytes = blake2b(i as int64 LE)[..20]
   This makes the records here byte-identical to the kernel's bucket records,
   so the equivalence check (Rust side) and the on-disk measurement (here)
   describe the same layout. *)
let addr_of_index i =
  let buf = Bytes.create 8 in
  Bytes.set_int64_le buf 0 (Int64.of_int i) ;
  let h = H.to_bytes (H.hash_bytes [buf]) in
  let pkh20 = Bytes.sub_string h 0 20 in
  "\x00\x00" ^ pkh20

let hex_of_string s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s ;
  Buffer.contents buf

(* ------------------------------------------------------------------ *)
(* Directory size (du -sb equivalent: sum of file sizes in bytes)      *)
(* ------------------------------------------------------------------ *)

let rec dir_size_bytes path =
  let st = Unix.lstat path in
  match st.Unix.st_kind with
  | Unix.S_REG -> Int64.of_int st.Unix.st_size
  | Unix.S_DIR ->
      let entries = Sys.readdir path in
      Array.fold_left
        (fun acc e -> Int64.add acc (dir_size_bytes (Filename.concat path e)))
        0L
        entries
  | _ -> 0L

(* du -sb gives apparent size; we also report it for cross-check. *)
let du_sb path =
  let ic =
    Unix.open_process_in
      (Printf.sprintf "du -sb %s 2>/dev/null" (Filename.quote path))
  in
  let line = try input_line ic with End_of_file -> "" in
  ignore (Unix.close_process_in ic) ;
  match String.split_on_char '\t' line with
  | n :: _ -> ( try Int64.of_string (String.trim n) with _ -> -1L)
  | [] -> -1L

(* ------------------------------------------------------------------ *)
(* Build the durable for each layout and write/commit to disk          *)
(* ------------------------------------------------------------------ *)

(* Return a fresh non-existent path; let Irmin create its own store layout. *)
let fresh_dir prefix =
  let base = Filename.get_temp_dir_name () in
  Filename.concat
    base
    (Printf.sprintf "%s_%d_%f" prefix (Unix.getpid ()) (Unix.gettimeofday ()))

let mtime = Time.Protocol.epoch

(* Build the durable via a fresh on-disk tree seeded with the "@"/keep_me
   marker exactly like make_durable (wasm_utils_functor.ml) does, so the
   wrapped_tree is non-empty and Durable.of_storage_exn succeeds. *)
let seed_durable ctxt =
  let tree = Context.Tree.empty ctxt in
  let* tree =
    Tree_encoding_runner.encode
      (Tree_encoding.value ["durable"; "@"; "keep_me"] Data_encoding.bool)
      true
      tree
  in
  let+ wrapped =
    Tree_encoding_runner.decode
      Tree_encoding.(scope ["durable"] wrapped_tree)
      tree
  in
  let storage = Tezos_webassembly_interpreter.Durable_storage.of_tree wrapped in
  Durable.of_storage_exn storage

(* Write the durable back into a fresh on-disk tree, scoped under ["durable"]. *)
let encode_durable_to_tree ctxt durable =
  let storage = Durable.to_storage durable in
  let tree =
    Tezos_webassembly_interpreter.Durable_storage.to_tree_exn storage
  in
  let empty = Context.Tree.empty ctxt in
  Tree_encoding_runner.encode
    Tree_encoding.(scope ["durable"] wrapped_tree)
    tree
    empty

(* ------------------------------------------------------------------ *)
(* Layout builders                                                     *)
(* ------------------------------------------------------------------ *)

(* FLAT: /address_registry/<hex(addr)> -> zarith(index) *)
let build_flat ctxt n =
  let* durable = seed_durable ctxt in
  let rec loop i durable =
    if i >= n then return durable
    else
      let addr = addr_of_index i in
      let key =
        Durable.key_of_string_exn
          (Printf.sprintf "/address_registry/%s" (hex_of_string addr))
      in
      let value =
        Data_encoding.Binary.to_string_exn Data_encoding.n (Z.of_int i)
      in
      let* durable = Durable.write_value_exn durable key 0L value in
      loop (i + 1) durable
  in
  loop 0 durable

(* BUCKETED: bucket_id = top ceil(log2 B) bits of blake2b(addr).
   B = 2^ceil(log2(N/16)). Each bucket value = sorted concat of 26-byte
   (addr ++ idx_u32_le) records. *)
let ceil_log2 x =
  (* smallest k such that 2^k >= x, for x >= 1 *)
  let rec go k acc = if acc >= x then k else go (k + 1) (acc * 2) in
  if x <= 1 then 0 else go 0 1

(* PoC design assumption: B is HARDCODED to 2^22 = 4_194_304, matching the
   kernel's [address_registry::BUCKET_BITS = 22]. Sized for an L1 + use-case
   registry of N ≈ 56_000_000 accounts (~13.35 records/bucket on average, ~5σ
   tail ≈ 32 records). We keep the [ceil_log2] helper above for documentation
   but no longer derive B from N, so the OCaml on-disk number reflects the
   SAME B the kernel uses. *)
let bucket_bits = 22

let bucket_count _n =
  ignore ceil_log2 ;
  (bucket_bits, 1 lsl bucket_bits)

(* top [bits] bits of blake2b(addr), as an int bucket id *)
let bucket_id_of_addr addr bits =
  if bits = 0 then 0
  else
    let h = H.to_bytes (H.hash_bytes [Bytes.of_string addr]) in
    (* take top [bits] bits from the big-endian hash *)
    let rec take acc got idx =
      if got >= bits then acc
      else
        let byte = Char.code (Bytes.get h idx) in
        let rec bit acc got b =
          if got >= bits || b < 0 then (acc, got)
          else
            let v = (byte lsr b) land 1 in
            bit ((acc lsl 1) lor v) (got + 1) (b - 1)
        in
        let acc, got = bit acc got 7 in
        take acc got (idx + 1)
    in
    take 0 0 0

let build_bucketed ctxt n =
  let bits, b = bucket_count n in
  (* assign dense indices 0..n-1, group records by bucket *)
  let buckets = Array.make b [] in
  for i = 0 to n - 1 do
    let addr = addr_of_index i in
    let id = bucket_id_of_addr addr bits in
    buckets.(id) <- (addr, i) :: buckets.(id)
  done ;
  let* durable = seed_durable ctxt in
  let rec loop id durable =
    if id >= b then return durable
    else
      match buckets.(id) with
      | [] -> loop (id + 1) durable
      | records ->
          (* sort by addr (canonical) *)
          let sorted =
            List.sort (fun (a, _) (a', _) -> String.compare a a') records
          in
          (* 26-byte records: 22-byte canonical address + 4-byte LE index,
             matching the kernel's RECORD_SIZE. *)
          let buf = Buffer.create (List.length sorted * 26) in
          List.iter
            (fun (addr, idx) ->
              Buffer.add_string buf addr ;
              let u32 = Bytes.create 4 in
              Bytes.set_int32_le u32 0 (Int32.of_int idx) ;
              Buffer.add_bytes buf u32)
            sorted ;
          let value = Buffer.contents buf in
          let key = Durable.key_of_string_exn (Printf.sprintf "/reg/b/%d" id) in
          let* durable = Durable.write_value_exn durable key 0L value in
          loop (id + 1) durable
  in
  let* d = loop 0 durable in
  return (d, bits, b)

(* ------------------------------------------------------------------ *)
(* Measure one layout: fresh dir, fresh index, write, commit, close, du *)
(* ------------------------------------------------------------------ *)

let measure ~label ~dir build =
  let* index = Context.init dir in
  let ctxt = Context.empty index in
  let* durable = build ctxt in
  let* tree = encode_durable_to_tree ctxt durable in
  let* ctxt = Context.add_tree ctxt ["pvm"; "durable"] tree in
  let* (_ : Context_hash.t) = Context.commit ~time:mtime ~message:label ctxt in
  let* () = Context.close index in
  let walk = dir_size_bytes dir in
  let du = du_sb dir in
  return (walk, du)

let mib b = Int64.to_float b /. (1024. *. 1024.)

let run n =
  Printf.printf "=== N = %d ===\n%!" n ;
  let _, b = bucket_count n in
  (* baseline *)
  let dir_base = fresh_dir "bench_reg_baseline" in
  let* base_walk, base_du =
    measure ~label:"baseline" ~dir:dir_base (fun ctxt -> seed_durable ctxt)
  in
  let dir_flat = fresh_dir "bench_reg_flat" in
  let* flat_walk, flat_du =
    measure ~label:"flat" ~dir:dir_flat (fun ctxt -> build_flat ctxt n)
  in
  let dir_buck = fresh_dir "bench_reg_bucketed" in
  let* buck_walk, buck_du =
    measure ~label:"bucketed" ~dir:dir_buck (fun ctxt ->
        let* d, _, _ = build_bucketed ctxt n in
        return d)
  in
  let net_flat = Int64.sub flat_walk base_walk in
  let net_buck = Int64.sub buck_walk base_walk in
  let ratio =
    if Int64.compare net_buck 0L > 0 then
      Int64.to_float net_flat /. Int64.to_float net_buck
    else nan
  in
  Printf.printf "buckets B = %d (records per bucket ~ %d)\n%!" b (n / max 1 b) ;
  Printf.printf
    "baseline : walk=%Ld B (%.3f MiB)  du=%Ld B\n%!"
    base_walk
    (mib base_walk)
    base_du ;
  Printf.printf
    "flat     : walk=%Ld B (%.3f MiB)  du=%Ld B  (net %Ld B / %.3f MiB)\n%!"
    flat_walk
    (mib flat_walk)
    flat_du
    net_flat
    (mib net_flat) ;
  Printf.printf
    "bucketed : walk=%Ld B (%.3f MiB)  du=%Ld B  (net %Ld B / %.3f MiB)\n%!"
    buck_walk
    (mib buck_walk)
    buck_du
    net_buck
    (mib net_buck) ;
  Printf.printf
    "NET on-disk ratio (flat-base)/(bucketed-base) = %.2fx\n%!"
    ratio ;
  Printf.printf
    "RAW du ratio flat/bucketed = %.2fx\n\n%!"
    (Int64.to_float flat_du /. Int64.to_float buck_du) ;
  return_unit

let () =
  let n =
    match Sys.argv with
    | [|_; s|] -> ( try int_of_string s with _ -> 100_000)
    | _ -> 100_000
  in
  Lwt_main.run
    (let* () = run n in
     match Sys.getenv_opt "BENCH_1M" with
     | Some _ when n <> 1_000_000 -> run 1_000_000
     | _ -> return_unit)
