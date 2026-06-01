(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Per-level rights fetcher.

    We deliberately do NOT pre-fetch whole cycles: the [?cycle=N] form of
    [attestation_rights] / [baking_rights] computes rights for all
    [blocks_per_cycle] (~14 400) levels at once and public endpoints return
    503/504 for the load.  Instead, we fetch per-level on demand, the first
    time we observe a block or operation at that level.

    Concurrent requests for the same level share a single HTTP fetch via
    the [in_flight] table.  Cache hits are O(1) in-process lookups.

    Sources are tried in order; the first one that returns a parseable
    response wins.  If all sources fail for a level, the lookup returns
    [None] and the dependent persistence step is skipped — a future
    observation at the same level retriggers the fetch. *)

(* === Types === *)

type entry = {
  level : int32;
  delegate : Signature.Public_key_hash.t;
  first_slot : int;
  attestation_power : int;
}

type baking_entry = {
  bk_level : int32;
  bk_round : int32;
  bk_delegate : Signature.Public_key_hash.t;
}

module Level_table = Stdlib.Hashtbl.Make (struct
  type t = int32

  let equal = Int32.equal

  let hash = Hashtbl.hash
end)

module Round_table = Stdlib.Hashtbl.Make (struct
  type t = int32 * int32

  let equal (a, b) (c, d) = Int32.equal a c && Int32.equal b d

  let hash = Hashtbl.hash
end)

(* A precomputed slot range owned by a single delegate at a given level.
   [lo] inclusive, [hi] exclusive, expressed in the global consensus-slot
   space ([0, consensus_committee_size)). *)
type endorser_range = {
  lo : int;
  hi : int;
  delegate : Signature.Public_key_hash.t;
}

type t = {
  pool : Db.t;
  sources : string list;
  headers : Header_store.t;
  mutable blocks_per_cycle : int32 option;
  proposers : Signature.Public_key_hash.t Round_table.t;
  endorsers : endorser_range list Level_table.t;
  (* Levels we have already fetched (success OR failure); used to skip
     re-fetching too aggressively. *)
  fetched_levels : unit Level_table.t;
  (* In-flight fetches: subsequent callers for the same level wait on the
     same promise instead of issuing a parallel HTTP request. *)
  in_flight : unit Lwt.t Level_table.t;
  (* Cycles we've already persisted to the [cycles] table. *)
  persisted_cycles : unit Level_table.t;
}

let create ~pool ~sources ~headers =
  {
    pool;
    sources;
    headers;
    blocks_per_cycle = None;
    proposers = Round_table.create 1024;
    endorsers = Level_table.create 1024;
    fetched_levels = Level_table.create 1024;
    in_flight = Level_table.create 16;
    persisted_cycles = Level_table.create 128;
  }

(* === Sync lookups (used by router after [ensure_level]) === *)

let proposer t ~level ~round = Round_table.find_opt t.proposers (level, round)

let iter_proposers_in_range t ~lo ~hi f =
  Round_table.iter
    (fun (level, round) baker ->
      if Int32.compare level lo >= 0 && Int32.compare level hi <= 0 then
        f ~level ~round ~baker)
    t.proposers

let endorser t ~level ~slot =
  match Level_table.find_opt t.endorsers level with
  | None -> None
  | Some ranges ->
      List.find_map
        (fun {lo; hi; delegate} ->
          if slot >= lo && slot < hi then Some delegate else None)
        ranges

(* === HTTP helpers === *)

let log fmt = Format.kasprintf (fun s -> Format.printf "[rights] %s@." s) fmt

let http_timeout_seconds = 15.

let with_timeout p =
  Lwt.pick
    [
      p;
      (let open Lwt_syntax in
       let* () = Lwt_unix.sleep http_timeout_seconds in
       Lwt.return_error `Timeout);
    ]

let try_fetch_json ~path sources =
  let open Lwt_syntax in
  let rec attempt = function
    | [] -> Lwt.return_none
    | base :: rest -> (
        let uri = Uri.of_string (base ^ path) in
        let fetch () =
          Lwt.catch
            (fun () ->
              let* resp, body = Cohttp_lwt_unix.Client.get uri in
              let status = Cohttp.Response.status resp in
              let* body_str = Cohttp_lwt.Body.to_string body in
              if Cohttp.Code.is_success (Cohttp.Code.code_of_status status) then
                match Data_encoding.Json.from_string body_str with
                | Ok json -> Lwt.return_ok json
                | Error _ -> Lwt.return_error (`Parse base)
              else
                Lwt.return_error
                  (`Http (Cohttp.Code.code_of_status status, base)))
            (fun exn -> Lwt.return_error (`Exn (base, exn)))
        in
        let* r = with_timeout (fetch ()) in
        match r with
        | Ok j -> Lwt.return_some j
        | Error `Timeout ->
            log "timeout from %s, trying next" base ;
            attempt rest
        | Error (`Http (code, b)) ->
            log "HTTP %d from %s, trying next" code b ;
            attempt rest
        | Error (`Parse b) ->
            log "JSON parse error from %s, trying next" b ;
            attempt rest
        | Error (`Exn (b, exn)) ->
            log "fetch %s failed: %s" b (Printexc.to_string exn) ;
            attempt rest)
  in
  attempt sources

(* === JSON traversal helpers === *)

let field key = function
  | `O kvs -> List.assoc_opt ~equal:String.equal key kvs
  | _ -> None

let as_int = function
  | `Float f -> Some (int_of_float f)
  | `String s -> int_of_string_opt s
  | _ -> None

let as_int32 j = Option.map Int32.of_int (as_int j)

let as_string = function `String s -> Some s | _ -> None

let as_list = function `A xs -> Some xs | _ -> None

(* === Constants === *)

let fetch_blocks_per_cycle sources =
  let open Lwt_syntax in
  let path = "/chains/main/blocks/head/context/constants" in
  let* j = try_fetch_json ~path sources in
  match j with
  | None -> Lwt.return_none
  | Some j -> Lwt.return (Option.bind (field "blocks_per_cycle" j) as_int32)

(* === Per-level attestation rights ===

   GET /chains/main/blocks/head/helpers/attestation_rights?level=L
   returns a single-element list:
       [ { "level": L, "delegates": [ ... ] } ]

   (Public endpoints reliably handle this form; the per-cycle variant times
   out on shadownet/mainnet because it computes rights for ~14 400 levels.) *)
let parse_entries (json : Data_encoding.json) : entry list =
  let entries_at_level (level_obj : Data_encoding.json) : entry list =
    let level = Option.bind (field "level" level_obj) as_int32 in
    let delegates =
      Option.bind (field "delegates" level_obj) as_list
      |> Option.value ~default:[]
    in
    match level with
    | None -> []
    | Some level ->
        List.filter_map
          (fun d ->
            let pkh_str = Option.bind (field "delegate" d) as_string in
            let first_slot = Option.bind (field "first_slot" d) as_int in
            let power =
              (* Field name has shifted across protocols:
                 - "endorsing_power" pre-Ithaca
                 - "attestation_power" Ithaca .. Quebec
                 - "attesting_power" recent protocols (shadownet's PsRiotum,
                   PtSeouLo onwards). *)
              let first_some = function Some _ as v -> v | None -> None in
              List.find_map
                (fun key -> Option.bind (field key d) as_int |> first_some)
                ["attesting_power"; "attestation_power"; "endorsing_power"]
            in
            match (pkh_str, first_slot, power) with
            | Some pkh_str, Some first_slot, Some attestation_power -> (
                match Signature.Public_key_hash.of_b58check_opt pkh_str with
                | Some delegate ->
                    Some {level; delegate; first_slot; attestation_power}
                | None -> None)
            | _ -> None)
          delegates
  in
  match as_list json with
  | Some lvls -> List.concat_map entries_at_level lvls
  | None -> []

let fetch_attestation_rights_for_level ~level sources =
  let open Lwt_syntax in
  let path =
    Format.asprintf
      "/chains/main/blocks/head/helpers/attestation_rights?level=%ld"
      level
  in
  let* j = try_fetch_json ~path sources in
  match j with None -> Lwt.return [] | Some j -> Lwt.return (parse_entries j)

(* === Per-level baking rights ===

   GET /chains/main/blocks/head/helpers/baking_rights?level=L&max_round=K
   returns a flat list of [{ level, delegate, round, ... }].  We always
   fetch [max_round = 7] because round 0 covers steady-state blocks and 7
   covers reorgs / network-disruption rounds without needing additional
   fetches. *)
let parse_baking (json : Data_encoding.json) : baking_entry list =
  match as_list json with
  | None -> []
  | Some entries ->
      List.filter_map
        (fun e ->
          let level = Option.bind (field "level" e) as_int32 in
          let round = Option.bind (field "round" e) as_int32 in
          let pkh_str = Option.bind (field "delegate" e) as_string in
          match (level, round, pkh_str) with
          | Some bk_level, Some bk_round, Some pkh_str -> (
              match Signature.Public_key_hash.of_b58check_opt pkh_str with
              | Some bk_delegate -> Some {bk_level; bk_round; bk_delegate}
              | None -> None)
          | _ -> None)
        entries

let fetch_baking_rights_for_level ~level sources =
  let open Lwt_syntax in
  let path =
    Format.asprintf
      "/chains/main/blocks/head/helpers/baking_rights?level=%ld&max_round=7"
      level
  in
  let* j = try_fetch_json ~path sources in
  match j with None -> Lwt.return [] | Some j -> Lwt.return (parse_baking j)

(* === Cache + persistence === *)

(* On shadownet/mainnet etc., [first_slot] in the attestation_rights RPC is
   the delegate's RANK (0-indexed), not a global slot.  The actual range of
   global slots owned by rank R is [cum_power_before_R, cum_power_through_R).
   We precompute those ranges here so [endorser] is an O(log n) (List.find)
   per lookup. *)
let cache_endorsers t entries =
  let by_level = Level_table.create 8 in
  List.iter
    (fun {level; delegate; first_slot; attestation_power} ->
      let acc = try Level_table.find by_level level with Not_found -> [] in
      Level_table.replace
        by_level
        level
        ((first_slot, attestation_power, delegate) :: acc))
    entries ;
  Level_table.iter
    (fun level unsorted ->
      let sorted =
        List.sort (fun (r1, _, _) (r2, _, _) -> Int.compare r1 r2) unsorted
      in
      let _, ranges_rev =
        List.fold_left
          (fun (cum, acc) (_rank, power, delegate) ->
            let lo = cum in
            let hi = cum + power in
            (hi, {lo; hi; delegate} :: acc))
          (0, [])
          sorted
      in
      Level_table.replace t.endorsers level (List.rev ranges_rev))
    by_level

let cache_proposers t (entries : baking_entry list) =
  List.iter
    (fun {bk_level; bk_round; bk_delegate} ->
      Round_table.replace t.proposers (bk_level, bk_round) bk_delegate)
    entries

let persist_entries pool entries =
  let open Lwt_syntax in
  Lwt_list.iter_s
    (fun {level; delegate; first_slot; attestation_power} ->
      let* _ = Db.insert_delegate pool delegate in
      let* _ =
        Db.insert_endorsing_right
          pool
          ~level
          ~delegate_pkh:delegate
          ~first_slot
          ~endorsing_power:attestation_power
      in
      Lwt.return_unit)
    entries

let persist_baking pool entries =
  let open Lwt_syntax in
  Lwt_list.iter_s
    (fun {bk_delegate; _} ->
      let* _ = Db.insert_delegate pool bk_delegate in
      Lwt.return_unit)
    entries

let maybe_persist_cycle t ~level =
  let open Lwt_syntax in
  match t.blocks_per_cycle with
  | None -> Lwt.return_unit
  | Some bpc ->
      let cycle = Int32.div level bpc in
      if Level_table.mem t.persisted_cycles cycle then Lwt.return_unit
      else (
        Level_table.add t.persisted_cycles cycle () ;
        let start_level = Int32.mul cycle bpc in
        let* _ = Db.insert_cycle t.pool ~cycle ~start_level ~size:bpc in
        Lwt.return_unit)

(* === Per-level on-demand fetch with deduplication === *)

let do_fetch_and_cache t ~level =
  let open Lwt_syntax in
  log "fetching rights for level %ld" level ;
  let* attestation_entries =
    fetch_attestation_rights_for_level ~level t.sources
  in
  let* baking_entries = fetch_baking_rights_for_level ~level t.sources in
  let* () = maybe_persist_cycle t ~level in
  let* () = persist_entries t.pool attestation_entries in
  let* () = persist_baking t.pool baking_entries in
  cache_endorsers t attestation_entries ;
  cache_proposers t baking_entries ;
  if attestation_entries = [] && baking_entries = [] then
    (* HTTP fetch failed or returned no data — leave the level out of
       [fetched_levels] so the next observation at this level retries. *)
    log "no rights returned for level %ld (will retry)" level
  else (
    Level_table.add t.fetched_levels level () ;
    log
      "level %ld: cached %d endorsers + %d proposers"
      level
      (List.length attestation_entries)
      (List.length baking_entries)) ;
  Lwt.return_unit

(* Returns a promise that resolves once rights for [level] are in cache (or
   the fetch failed).  Coalesces concurrent callers via [in_flight].

   On HTTP failure we deliberately do NOT mark the level as fetched, so the
   next observation at the same level retries.  The in_flight dedup collapses
   concurrent retries to one HTTP request per level, so a flood of inbound
   operations at a level whose rights are unreachable produces at most one
   outbound HTTP call at a time. *)
let ensure_level t ~level =
  if Level_table.mem t.fetched_levels level then Lwt.return_unit
  else
    match Level_table.find_opt t.in_flight level with
    | Some p -> p
    | None ->
        let open Lwt_syntax in
        let promise, resolver = Lwt.wait () in
        Level_table.replace t.in_flight level promise ;
        Lwt.async (fun () ->
            let* () =
              Lwt.catch
                (fun () -> do_fetch_and_cache t ~level)
                (fun exn ->
                  log
                    "fetch for level %ld raised: %s"
                    level
                    (Printexc.to_string exn) ;
                  Lwt.return_unit)
            in
            Level_table.remove t.in_flight level ;
            Lwt.wakeup_later resolver () ;
            Lwt.return_unit) ;
        promise

(* === Bootstrap ===

   At startup we only fetch [blocks_per_cycle]: it's a small, fast call and
   we need the value to compute cycle ids from levels.  Per-level rights
   are fetched lazily by [ensure_level] as the router observes blocks. *)
let bootstrap t =
  let open Lwt_syntax in
  let* bpc = fetch_blocks_per_cycle t.sources in
  (match bpc with
  | Some n ->
      t.blocks_per_cycle <- Some n ;
      log "blocks_per_cycle = %ld" n
  | None ->
      log
        "could not fetch /context/constants — cycles row will be empty until a \
         later fetch succeeds") ;
  Lwt.return_unit
