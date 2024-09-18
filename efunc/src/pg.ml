(*
open Eth


[@@@pg {db="ethereum_indexer"; upgrade}]

let to_ s = Hex.to_string (`Hex s)
let of_ s = let `Hex s = Hex.of_string s in s

type block = {
  b_id: int64; [@serial] [@primary]
  b_hash: string;  [@type "bytea"] [@conv of_, to_]
  b_miner: string option; [@type "bytea"] [@conv of_, to_]
  b_number: int32;
  b_time: int64;
  b_parent: int64;
  b_bloom: string option; [@type "bytea"] [@conv of_, to_]
  b_main: bool;
} [@@pg {name="blocks"; indexes=[b_hash]}]

type tx = {
  tx_hash: string; [@type "bytea"] [@conv of_, to_]
  tx_block: int64;
} [@@pg {name="txs"; indexes=[tx_hash; tx_block]}]

let wrap0 dbh f = try f (); rok dbh with exn -> rerr @@ `pg exn
let wrap1 f = try rok @@ f () with exn -> rerr @@ `pg exn

let t00 = Unix.gettimeofday ()
let t0 = ref t00
let count_tx = ref 0

let set kind dbh b =
  let hash = Chain.util.Crawl.hash b in
  wrap0 dbh @@ fun () ->
  match kind with
  | `unset -> [%pgsql dbh "update blocks set main=false where hash=${to_ hash}"]
  | `set -> [%pgsql dbh "update blocks set main=true where hash=${to_ hash}"]
  | `register ->
    let level = Chain.util.Crawl.level b in
    let parent = Chain.util.Crawl.predecessor b in
    let t1 = Unix.gettimeofday () in
    let dt = t1 -. !t0 in
    let dt0 = t1 -. t00 in
    t0 := t1;
    Format.printf "block %d %s %s %.2f | %d %.2f@." level hash CalendarLib.(Printer.Calendar.to_string @@ Calendar.from_unixfloat @@ Int64.to_float b.timestamp) dt !count_tx dt0;
    let prev_id = match [%pgsql dbh "select id from blocks where hash = ${to_ parent}"] with
      | [ id ] -> id
      | _ -> -1L in
    PGOCaml.transact dbh @@ fun dbh ->
    let miner = Option.map to_ (b.miner :> string option) in
    let bloom = Option.map to_ (b.logs_bloom :> string option) in
    match [%pgsql dbh
        "insert into blocks(hash, miner, number, time, parent, bloom, main) \
         values(${to_ hash}, $?miner, ${Int32.of_int level}, \
         ${b.timestamp}, $prev_id, $?bloom, true) \
         returning id"] with
    | [] -> ()
    | bl_id :: _ ->
      List.iter (fun (tx : b) ->
        let hash = to_ (tx :> string) in
        incr count_tx;
        [%pgsql dbh "insert into txs(hash, block) values($hash, $bl_id)"]
      ) b.transactions

let mk ?(transactions=[]) ?(parent_hash=b "") bl = {
  number=Int32.to_int bl#number; hash=Some (b (of_ bl#hash)); parent_hash;
  nonce=None; sha3_uncles=b "";
  logs_bloom= Option.map b bl#bloom; transactions_root=b ""; state_root=b"";
  receipts_root=b ""; miner=Option.map (fun s -> a (of_ s)) bl#miner;
  difficulty=Z.zero; total_difficulty=None;
  extra_data=b ""; size=0; gas_limit=0; gas_used=0; timestamp=bl#time;
  transactions; uncles=[]; base_fee=Z.zero;
}

let get dbh hash =
  wrap1 @@ fun () ->
  match [%pgsql.object dbh "select * from blocks where hash = ${to_ hash} limit 1"] with
  | [] -> `unknown
  | bl :: _ ->
    let transactions = List.map (fun s -> b (of_ s)) [%pgsql dbh "select hash from txs where block = ${bl#id}"] in
    let parent_hash = match [%pgsql dbh "select hash from blocks where id = ${bl#parent}"] with
      | hash :: _ -> b (of_ hash)
      | _ -> b "" in
    let b = mk ~transactions ~parent_hash bl in
    if bl#main then `main b else `alt b

let head dbh =
  wrap1 @@ fun () ->
  match [%pgsql.object dbh "select * from blocks order by number desc limit 1"] with
  | [] -> None
  | bl :: _ ->
    let parent_hash = match [%pgsql dbh "select hash from blocks where id = ${bl#parent}"] with
      | hash :: _ -> b (of_ hash)
      | _ -> b "" in
    Some (mk ~parent_hash bl)

let db () = { Crawl.set; get; head; acc=PGOCaml.connect () }
*)
