(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Domain-space coverage probe — S0 baseline instrumentation.

    Each [ValidationMachine.apply_step] call emits the equivalence class
    of the post-step state (via [record]).  We accumulate distinct
    classes in a hashtable and, at program exit, write a summary to the
    path given by the [STAKING_DOMAIN_PROBE] environment variable (or
    stderr if unset).

    Equivalence-class dimensions — coarse enough that thousands of
    scenarios collapse to hundreds of buckets, fine enough that
    structurally distinct regimes (pre/post slash, forbidden, fully
    slashed, cycle phase) produce different classes:

      self_stake_bucket      = stk_self_stake / 10_000_000_000   (10 ktez)
      staked_frozen_bucket   = stk_staked_frozen / 100_000_000   (0.1 ktez)
      total_shares_bucket    = stk_total_shares  / 100_000_000   (0.1 k)
      forbidden              : bool
      pending_nonempty       : bool
      queue_nonempty         : bool
      fully_slashed          : sf = 0 && ts > 0
      cycle_phase            = stk_cycle / 4

    Opt-in: the probe is active only when the environment variable
    [STAKING_DOMAIN_PROBE] is set (any non-empty value).  This keeps the
    default test run zero-cost. *)

module M = StakingModel.Mutez
module S = StakingModel.Shares
module C = StakingModel.Cycle

type class_key = {
  self_bucket : int;
  staked_bucket : int;
  shares_bucket : int;
  forbidden : bool;
  pending_nonempty : bool;
  queue_nonempty : bool;
  fully_slashed : bool;
  cycle_phase : int;
  deactivated : bool; (* Finding 4f — 9th dimension *)
}

(** Stage A+C (2026-04-30): [cycle] is now an explicit argument (was
    [sigma.stk_cycle]). *)
let class_of (cycle : StakingModel.Cycle.t) (sigma : StakingModel.staking_state)
    : class_key =
  let sf_int = M.to_int sigma.stk_staked_frozen in
  let ts_int = S.to_int sigma.stk_total_shares in
  {
    self_bucket = M.to_int sigma.stk_self_stake / 10_000_000_000;
    staked_bucket = sf_int / 100_000_000;
    shares_bucket = ts_int / 100_000_000;
    forbidden = sigma.stk_forbidden;
    pending_nonempty = sigma.stk_pending <> [];
    queue_nonempty = sigma.stk_queue <> [];
    fully_slashed = sf_int = 0 && ts_int > 0;
    cycle_phase = C.to_int cycle / 4;
    deactivated = sigma.stk_deactivated;
  }

(** Active when [STAKING_DOMAIN_PROBE] env var is non-empty at module
    load time, OR when [force_enable ()] has been called (used by the
    Level B bake-off harness to measure coverage unconditionally). *)
let enabled =
  ref
    (match Sys.getenv_opt "STAKING_DOMAIN_PROBE" with
    | Some v when v <> "" -> true
    | _ -> false)

let force_enable () = enabled := true

(** Counter for distinct equivalence classes; tracks per-class hit count. *)
let counter : (class_key, int) Stdlib.Hashtbl.t = Stdlib.Hashtbl.create 1024

let record (cycle : StakingModel.Cycle.t) (sigma : StakingModel.staking_state) :
    unit =
  if !enabled then
    let k = class_of cycle sigma in
    let n = try Stdlib.Hashtbl.find counter k with Not_found -> 0 in
    Stdlib.Hashtbl.replace counter k (n + 1)

(** Expose the running distinct-class count for the Level B bake-off
    harness (reads the hashtable directly regardless of [enabled] so
    the bake-off can query it even when not writing to a file). *)
let distinct_classes () : int = Stdlib.Hashtbl.length counter

(** Summary: counts of distinct values on each dimension + total
    distinct joint classes + top-10 most-hit classes. *)
let summarise () : string =
  let n_classes = Stdlib.Hashtbl.length counter in
  let total_hits = Stdlib.Hashtbl.fold (fun _ n acc -> acc + n) counter 0 in
  let distinct_on f =
    let s = Stdlib.Hashtbl.create 16 in
    Stdlib.Hashtbl.iter (fun k _ -> Stdlib.Hashtbl.replace s (f k) ()) counter ;
    Stdlib.Hashtbl.length s
  in
  let self_buckets = distinct_on (fun k -> k.self_bucket) in
  let staked_buckets = distinct_on (fun k -> k.staked_bucket) in
  let shares_buckets = distinct_on (fun k -> k.shares_bucket) in
  let forbidden_vals = distinct_on (fun k -> k.forbidden) in
  let pending_vals = distinct_on (fun k -> k.pending_nonempty) in
  let queue_vals = distinct_on (fun k -> k.queue_nonempty) in
  let fully_slashed_vals = distinct_on (fun k -> k.fully_slashed) in
  let cycle_phases = distinct_on (fun k -> k.cycle_phase) in
  let deactivated_vals = distinct_on (fun k -> k.deactivated) in
  let top =
    Stdlib.Hashtbl.fold (fun k n acc -> (k, n) :: acc) counter []
    |> List.sort (fun (_, a) (_, b) -> compare b a)
    |> fun l ->
    let rec take n = function
      | [] -> []
      | _ when n = 0 -> []
      | x :: xs -> x :: take (n - 1) xs
    in
    take 10 l
  in
  let fmt_class (k, n) =
    Printf.sprintf
      "  [%6d hits]  self=%d·10B  staked=%d·0.1B  shares=%d·0.1B  \
       forbidden=%b  pending=%b  queue=%b  fully_slashed=%b  cycle//4=%d  \
       deact=%b"
      n
      k.self_bucket
      k.staked_bucket
      k.shares_bucket
      k.forbidden
      k.pending_nonempty
      k.queue_nonempty
      k.fully_slashed
      k.cycle_phase
      k.deactivated
  in
  Printf.sprintf
    "Domain-space coverage probe — summary\n\
     =====================================\n\
     Total states recorded: %d\n\
     Distinct equivalence classes: %d\n\n\
     Distinct values per dimension:\n\
    \  self_stake // 10B     : %d\n\
    \  staked_frozen // 0.1B : %d\n\
    \  total_shares // 0.1B  : %d\n\
    \  forbidden             : %d\n\
    \  pending_nonempty      : %d\n\
    \  queue_nonempty        : %d\n\
    \  fully_slashed         : %d\n\
    \  cycle_phase (cycle//4): %d\n\
    \  deactivated           : %d\n\n\
     Top 10 most-hit classes:\n\
     %s\n"
    total_hits
    n_classes
    self_buckets
    staked_buckets
    shares_buckets
    forbidden_vals
    pending_vals
    queue_vals
    fully_slashed_vals
    cycle_phases
    deactivated_vals
    (String.concat "\n" (List.map fmt_class top))

(** At-exit: write summary to file given by [STAKING_DOMAIN_PROBE] if it
    looks like a path (starts with / or ./), otherwise stderr. *)
let () =
  if !enabled then
    at_exit (fun () ->
        let out = summarise () in
        match Sys.getenv_opt "STAKING_DOMAIN_PROBE" with
        | Some path
          when String.length path > 0
               && (path.[0] = '/'
                  || String.length path >= 2
                     && path.[0] = '.'
                     && path.[1] = '/') ->
            let ch = open_out path in
            output_string ch out ;
            close_out ch
        | _ -> prerr_string out)
