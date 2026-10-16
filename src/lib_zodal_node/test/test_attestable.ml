(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — attestable dimensions (proximity test)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      [Attestable.attestable_dimensions] runs the ZODA proximity test
                 (design §3) over the held lines: a dimension clears iff the
                 slot-global cross-check holds and every accountable line is held
                 and folds correctly against the proof vectors. The two
                 dimensions are independent; a missing or tampered line, or
                 mismatched proof vectors, must keep the dimension from clearing
                 (the planted-fault checks that presence alone could not catch). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Attestable_event = Tezos_zodal_node_services.Types.Attestable_event

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let number_of_rows = Cryptobox.number_of_rows t

let number_of_columns = Cryptobox.number_of_columns t

let all_rows = Stdlib.List.init number_of_rows Fun.id

let all_cols = Stdlib.List.init number_of_columns Fun.id

(* Encode a slot, returning the prover handle, the on-chain publication bundle and the proof
   vectors — everything the proximity test consumes. [seed] picks the slot. *)
let encode_slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  let slot = Cryptobox.Internal_for_tests.generate_slot t ~state in
  match Cryptobox.encode t slot with
  | Ok (encoding, pc, pv) -> (encoding, pc, pv)
  | Error _ -> assert false

let encoding, pc, pv = encode_slot ()

let extract ~kind ~index =
  match Cryptobox.extract_line encoding ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

let slot_id : Store.slot_id = {published_level = 7l; slot_index = 1}

(* A fixed delegate for the trap checks (HLP step 11). *)
let pkh =
  Tezos_crypto.Signature.Public_key_hash.of_b58check_exn
    "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk"

(* Run an [Lwt + result] body against a fresh temporary store directory, then
   clean it up. *)
let with_temp_store f =
  let root_dir = Filename.temp_file "zodal_attestable" "" in
  Sys.remove root_dir ;
  Fun.protect
    ~finally:(fun () ->
      try Lwt_main.run (Lwt_utils_unix.remove_dir root_dir) with _ -> ())
    (fun () -> Lwt_main.run (f root_dir))

let ok = function
  | Ok x -> x
  | Error err -> Alcotest.failf "%a" Error_monad.pp_print_trace err

(* Save the lines [0 .. count - 1] of [kind] of the slot into [store]. *)
let rec save_lines store ~kind ~count =
  let open Lwt_result_syntax in
  if count <= 0 then return_unit
  else
    let* () = Store.save store slot_id (extract ~kind ~index:(count - 1)) in
    save_lines store ~kind ~count:(count - 1)

let check_dimensions ?(proof_vectors = pv) msg store ~row_indices ~col_indices
    ~expected_row ~expected_col =
  let open Lwt_result_syntax in
  let* dimensions =
    Attestable.Internal_for_tests.attestable_dimensions
      store
      t
      pc
      proof_vectors
      slot_id
      ~row_indices
      ~col_indices
  in
  let Attestable_event.{row; col} = dimensions in
  Alcotest.(check bool) (msg ^ " — row") expected_row row ;
  Alcotest.(check bool) (msg ^ " — col") expected_col col ;
  return_unit

(* An empty store can vouch for neither dimension (every accountable line is
   missing). *)
let test_empty () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      check_dimensions
        "empty store"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* All rows but no column ⇒ the dimensions are independent: row clears, column
   does not. *)
let test_all_rows_only () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      check_dimensions
        "all rows, no columns"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:true
        ~expected_col:false)
  |> ok

let test_all_columns_only () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "all columns, no rows"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:true)
  |> ok

(* The whole square ⇒ both dimensions clear: the happy-path {row; col} = {true;
   true} the e2e checks. *)
let test_all_lines () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "all rows and columns"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:true
        ~expected_col:true)
  |> ok

(* One row short ⇒ the row dimension does not clear: the proximity test requires
   the {e full} set of a dimension's accountable lines. *)
let test_one_row_missing () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () =
        save_lines store ~kind:Cryptobox.Row ~count:(number_of_rows - 1)
      in
      check_dimensions
        "one row short"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* Planted fault: every line is held, but one stored row has a tampered cell.
   Presence alone would clear the row dimension; the proximity fold must catch
   it (this is what the presence stub could not). *)
let test_tampered_line_rejected () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      (* Overwrite row 0 with a tampered copy (flip a byte of its cells). *)
      let line = extract ~kind:Cryptobox.Row ~index:0 in
      let cells, path = Cryptobox.Internal_for_tests.line_parts line in
      let bad = Bytes.copy cells in
      Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
      let tampered =
        Cryptobox.Internal_for_tests.make_line
          Cryptobox.Row
          ~index:0
          ~cells:bad
          ~path
      in
      let* () = Store.save store slot_id tampered in
      check_dimensions
        "tampered row line"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:true)
  |> ok

(* Mismatched proof vectors (from another slot) fail the slot-global cross-check,
   so neither dimension clears even with every line held. *)
let test_wrong_proof_vectors_rejected () =
  let _enc, _pc, pv_other = encode_slot ~seed:2 () in
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        ~proof_vectors:pv_other
        "foreign proof vectors"
        store
        ~row_indices:all_rows
        ~col_indices:all_cols
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* An empty accountable set vouches for neither dimension (a delegate assigned no
   line cannot vouch), even with the whole square held. *)
let test_empty_assignment_vacuous () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let* () = save_lines store ~kind:Cryptobox.Col ~count:number_of_columns in
      check_dimensions
        "empty assignment"
        store
        ~row_indices:[]
        ~col_indices:[]
        ~expected_row:false
        ~expected_col:false)
  |> ok

(* Option (a): [collect_verified] accumulates the proximity-verified line indices
   across calls and [dimension_vouched] is a pure subset test over them. As a
   slot's lines arrive incrementally the verified set grows monotonically (each
   newly-present line folded once), re-running is idempotent (already-verified
   indices skipped), and the dimension clears only once every accountable line is
   in the set. This is what lets the daemon fold each line at most once instead of
   re-folding every held line on every arrival. *)
let test_incremental_accumulation () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let candidates = [0; 1; 2] in
      let collect verified =
        Attestable.collect_verified
          store
          t
          pc
          pv
          slot_id
          ~kind:Cryptobox.Row
          ~candidates
          ~verified
      in
      let mem = Attestable.Index_set.mem in
      let card = Attestable.Index_set.cardinal in
      let vouched verified indices =
        Attestable.dimension_vouched ~verified ~indices
      in
      (* Empty store: nothing verified, the dimension cannot clear. *)
      let* v0 = collect Attestable.Index_set.empty in
      Alcotest.(check int) "nothing verified yet" 0 (card v0) ;
      Alcotest.(check bool) "not vouched (empty)" false (vouched v0 candidates) ;
      (* Row 0 arrives. *)
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:0)
      in
      let* v1 = collect v0 in
      Alcotest.(check bool) "row 0 now verified" true (mem 0 v1) ;
      Alcotest.(check int) "exactly one verified" 1 (card v1) ;
      Alcotest.(check bool)
        "partial set does not clear the full dimension"
        false
        (vouched v1 candidates) ;
      Alcotest.(check bool)
        "but clears a singleton it covers"
        true
        (vouched v1 [0]) ;
      (* Rows 1 and 2 arrive. *)
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:1)
      in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:2)
      in
      let* v2 = collect v1 in
      Alcotest.(check int) "all three verified" 3 (card v2) ;
      Alcotest.(check bool)
        "dimension clears once complete"
        true
        (vouched v2 candidates) ;
      (* Idempotent: re-running over the same candidates adds nothing. *)
      let* v3 = collect v2 in
      Alcotest.(check bool)
        "re-run is idempotent"
        true
        (Attestable.Index_set.equal v2 v3) ;
      Alcotest.(check bool) "empty assignment vacuous" false (vouched v2 []) ;
      return_unit)
  |> ok

(* A stored line that fails the proximity fold is not added to the verified set
   (so its dimension never clears), while an honest sibling is. *)
let test_incremental_skips_non_folding () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:0)
      in
      (* Store a tampered row 1 (flip a byte of its cells). *)
      let line = extract ~kind:Cryptobox.Row ~index:1 in
      let cells, path = Cryptobox.Internal_for_tests.line_parts line in
      let bad = Bytes.copy cells in
      Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
      let tampered =
        Cryptobox.Internal_for_tests.make_line
          Cryptobox.Row
          ~index:1
          ~cells:bad
          ~path
      in
      let* () = Store.save store slot_id tampered in
      let* verified =
        Attestable.collect_verified
          store
          t
          pc
          pv
          slot_id
          ~kind:Cryptobox.Row
          ~candidates:[0; 1]
          ~verified:Attestable.Index_set.empty
      in
      Alcotest.(check bool)
        "honest line verified"
        true
        (Attestable.Index_set.mem 0 verified) ;
      Alcotest.(check bool)
        "non-folding line not verified"
        false
        (Attestable.Index_set.mem 1 verified) ;
      Alcotest.(check bool)
        "dimension does not clear with a non-folding line"
        false
        (Attestable.dimension_vouched ~verified ~indices:[0; 1]) ;
      return_unit)
  |> ok

(* Concurrency regression. The daemon accumulates each evaluation's
   [collect_verified] result into a shared per-slot verified set. Because
   [collect_verified] suspends in [Store.find], and the gossip [app_out_callback]
   and [track_layer1] are concurrent [Lwt.pick] fibers that can both evaluate the
   same slot, two evaluations can read the same snapshot, fold different lines,
   and write back interleaved. The daemon must merge by UNION, not overwrite —
   else the later writeback drops the other fiber's freshly-verified index (lost
   fold work, and a transient retraction of a [true] verdict). This models that
   interleaving (each fiber snapshots, yields via [Lwt.pause], then folds and
   union-merges) and asserts no index is lost. With an overwrite merge, one index
   would be dropped. *)
let test_concurrent_accumulation_no_lost_update () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:0)
      in
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:1)
      in
      (* The shared per-slot verified set, as the daemon's [attest_verif] holds
         it. *)
      let verified = ref Attestable.Index_set.empty in
      (* One evaluation of [index]: snapshot the shared set, yield so the sibling
         fiber runs (modelling the [Store.find] suspension), fold its candidate,
         then merge back by union (the fix under test). *)
      let eval index =
        let snapshot = !verified in
        let*! () = Lwt.pause () in
        let* result =
          Attestable.collect_verified
            store
            t
            pc
            pv
            slot_id
            ~kind:Cryptobox.Row
            ~candidates:[index]
            ~verified:snapshot
        in
        verified := Attestable.Index_set.union !verified result ;
        return_unit
      in
      (* Start both before awaiting either: both snapshot the empty set, then both
         resume from [Lwt.pause] and write back. *)
      let p0 = eval 0 and p1 = eval 1 in
      let* () = p0 in
      let* () = p1 in
      Alcotest.(check bool)
        "index 0 survived the interleave"
        true
        (Attestable.Index_set.mem 0 !verified) ;
      Alcotest.(check bool)
        "index 1 survived the interleave"
        true
        (Attestable.Index_set.mem 1 !verified) ;
      Alcotest.(check int)
        "no lost update (union, not overwrite)"
        2
        (Attestable.Index_set.cardinal !verified) ;
      return_unit)
  |> ok

(* The in-hand per-arrival path ([verify_arrived], the daemon's steady state): a
   just-arrived candidate line that folds correctly is added to the verified set;
   a non-candidate line, an already-verified one and a tampered candidate are all
   left out. Pure, no [Store] read — this is what lets the daemon accumulate a
   slot's verdict in O(1) per gossip line instead of re-scanning the candidate set
   against the store on every arrival. *)
let test_verify_arrived () =
  let candidates = Attestable.Index_set.of_list [0; 1; 2] in
  let row i = extract ~kind:Cryptobox.Row ~index:i in
  let verify ~verified line =
    Attestable.verify_arrived t pc pv ~candidates ~verified line
  in
  (* An honest candidate (row 0) folds in. *)
  let v0 = verify ~verified:Attestable.Index_set.empty (row 0) in
  Alcotest.(check bool)
    "candidate folded in"
    true
    (Attestable.Index_set.mem 0 v0) ;
  Alcotest.(check int) "exactly one added" 1 (Attestable.Index_set.cardinal v0) ;
  (* A non-candidate line (index 3 ∉ candidates) is ignored. *)
  let v1 = verify ~verified:v0 (row 3) in
  Alcotest.(check bool)
    "non-candidate ignored"
    true
    (Attestable.Index_set.equal v0 v1) ;
  (* Re-arrival of an already-verified line is a no-op. *)
  let v2 = verify ~verified:v0 (row 0) in
  Alcotest.(check bool)
    "already-verified unchanged"
    true
    (Attestable.Index_set.equal v0 v2) ;
  (* A tampered candidate (flip a byte of row 1's cells) fails the fold and is not
     added — presence alone would have admitted it. *)
  let line = row 1 in
  let cells, path = Cryptobox.Internal_for_tests.line_parts line in
  let bad = Bytes.copy cells in
  Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
  let tampered =
    Cryptobox.Internal_for_tests.make_line
      Cryptobox.Row
      ~index:1
      ~cells:bad
      ~path
  in
  let v3 = verify ~verified:v0 tampered in
  Alcotest.(check bool)
    "tampered candidate rejected"
    false
    (Attestable.Index_set.mem 1 v3) ;
  Alcotest.(check bool)
    "verified set unchanged by tampered line"
    true
    (Attestable.Index_set.equal v0 v3)

(* Traps (HLP step 11): the daemon downgrades an otherwise-vouched dimension when
   any of the delegate's held, folding lines is a trap for [pkh]
   ({!Attestable.dimension_has_trap}). With the full square held (every line
   folds), [traps_fraction = Q.one] marks every line a trap — so a non-empty
   dimension has one and the caller must abstain — while [Q.zero] marks none (no
   abstention, identical to the gate being off). An empty accountable set has no
   line to be a trap. *)
let test_dimension_has_trap () =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      let* () = save_lines store ~kind:Cryptobox.Row ~count:number_of_rows in
      let has_trap ~traps_fraction ~indices =
        Attestable.dimension_has_trap
          store
          slot_id
          ~kind:Cryptobox.Row
          ~indices
          ~pkh
          ~traps_fraction
      in
      let* every = has_trap ~traps_fraction:Q.one ~indices:all_rows in
      Alcotest.(check bool) "every line is a trap" true every ;
      let* none = has_trap ~traps_fraction:Q.zero ~indices:all_rows in
      Alcotest.(check bool) "no line is a trap" false none ;
      let* empty = has_trap ~traps_fraction:Q.one ~indices:[] in
      Alcotest.(check bool) "no accountable line, no trap" false empty ;
      return_unit)
  |> ok

(* Two dummy slots from different headers share no line: a line identical across
   slots (e.g. zero padding) gives every attester the same trap draw in every slot,
   so a baker trapped on it would keep abstaining (permanent trap). The slot size
   fills the 32x32 data square exactly (32*32*30/8 bytes); a smaller one leaves
   rows the cryptobox itself zero-pads, which repeat whatever the content (see
   dal-pq-notes/trap-preimage-slot-binding.md). *)
let test_dummy_slots_share_no_line () =
  let params = {params with slot_size = 3840} in
  let t =
    match Cryptobox.make params with
    | Ok t -> t
    | Error (`Fail s) -> Alcotest.failf "Cryptobox.make: %s" s
  in
  let lines header =
    let content =
      Daemon.Internal_for_tests.dummy_slot_content
        ~slot_size:params.slot_size
        header
    in
    Alcotest.(check int)
      "dummy slot fills the slot"
      params.slot_size
      (String.length content) ;
    Alcotest.(check string)
      "header kept as prefix"
      header
      (String.sub content 0 (String.length header)) ;
    match Cryptobox.encode t (Bytes.of_string content) with
    | Error _ -> Alcotest.fail "cannot encode the dummy slot"
    | Ok (encoding, _, _) ->
        let cells kind n =
          Stdlib.List.init n (fun index ->
              match Cryptobox.extract_line encoding ~kind ~index with
              | Ok line -> Cryptobox.line_cells line
              | Error _ -> Alcotest.fail "extract_line")
        in
        ( cells Cryptobox.Row number_of_rows,
          cells Cryptobox.Col number_of_columns )
  in
  let rows_a, cols_a = lines "10:0:peer" in
  let rows_b, cols_b = lines "14:0:peer" in
  let shared a b = Stdlib.List.exists2 Bytes.equal a b in
  Alcotest.(check bool)
    "no row repeats across slots"
    false
    (shared rows_a rows_b) ;
  Alcotest.(check bool)
    "no col repeats across slots"
    false
    (shared cols_a cols_b)

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node attestable dimensions"
    [
      ( "attestable_dimensions",
        [
          Alcotest.test_case "empty store" `Quick test_empty;
          Alcotest.test_case "all rows only" `Quick test_all_rows_only;
          Alcotest.test_case "all columns only" `Quick test_all_columns_only;
          Alcotest.test_case "all lines" `Quick test_all_lines;
          Alcotest.test_case "one row missing" `Quick test_one_row_missing;
          Alcotest.test_case
            "tampered line rejected"
            `Quick
            test_tampered_line_rejected;
          Alcotest.test_case
            "wrong proof vectors rejected"
            `Quick
            test_wrong_proof_vectors_rejected;
          Alcotest.test_case
            "empty assignment is vacuous-false"
            `Quick
            test_empty_assignment_vacuous;
          Alcotest.test_case
            "incremental accumulation across arrivals"
            `Quick
            test_incremental_accumulation;
          Alcotest.test_case
            "incremental skips a non-folding line"
            `Quick
            test_incremental_skips_non_folding;
          Alcotest.test_case
            "concurrent accumulation does not lose updates"
            `Quick
            test_concurrent_accumulation_no_lost_update;
          Alcotest.test_case
            "verify_arrived folds a single in-hand line"
            `Quick
            test_verify_arrived;
          Alcotest.test_case
            "traps make a dimension abstain"
            `Quick
            test_dimension_has_trap;
          Alcotest.test_case
            "dummy slots share no line across levels"
            `Quick
            test_dummy_slots_share_no_line;
        ] );
    ]
