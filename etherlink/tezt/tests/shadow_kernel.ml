(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Bin_evm_node / observer shadow kernel
    Invocation:   dune exec etherlink/tezt/tests/main.exe -- \
                    --file shadow_kernel.ml
    Subject:      An observer started with [--shadow-kernel] also applies each
                  blueprint with the shadow kernel, on the same pre-state, and
                  reports in a CSV file (and in its metrics) the blocks on
                  which the shadow kernel diverges from the kernel of the node.
*)

open Test_helpers

let report_header = "level,tx_index,tx_hash,kind,reference,candidate"

let read_report report_file =
  String.split_on_char '\n' (read_file report_file)
  |> List.filter (fun line -> line <> "")

(* Reads a metric of [evm_node], [None] if it is not (yet) exported. *)
let metric evm_node name =
  let* body =
    Runnable.run
    @@ Curl.get_raw
         ~name:("curl#" ^ Evm_node.name evm_node)
         (Evm_node.endpoint evm_node ^ "/metrics")
  in
  let re = rex (sf "^%s ([0-9.]+)$" (Re.Str.quote name)) in
  List.find_map
    (fun line -> line =~* re |> Option.map float_of_string)
    (String.split_on_char '\n' body)
  |> return

(* Waits until the observer has compared [level] with the shadow kernel (or
   skipped it, which the tests prevent by producing few blocks). *)
let wait_for_shadow_comparison observer ~level =
  let name = "octez_evm_node_shadow_compared_level" in
  let rec loop attempts =
    let* compared = metric observer name in
    match compared with
    | Some compared when compared >= float_of_int level -> unit
    | _ when attempts = 0 ->
        Test.fail "the shadow kernel did not compare the level %d in time" level
    | _ ->
        let* () = Lwt_unix.sleep 0.5 in
        loop (attempts - 1)
  in
  loop 240

(* The blocks are empty: what is compared is the block itself (and, if it
   differs, the receipts of its transactions, of which there are none here). *)
let produce_blocks {sandbox; observer} ~nb_blocks =
  let open Rpc.Syntax in
  let* () =
    Lwt_list.iter_s
      (fun level ->
        let*@ (_ : int) = Rpc.produce_block sandbox in
        Evm_node.wait_for_blueprint_applied observer level)
      (List.init nb_blocks (fun i -> i + 1))
  in
  wait_for_shadow_comparison observer ~level:nb_blocks

let shadow_arguments ?(compare_state_root = false) ~shadow_kernel ~report_file
    () =
  [
    "--shadow-kernel";
    Uses.path shadow_kernel;
    "--shadow-report-file";
    report_file;
  ]
  @ if compare_state_root then ["--shadow-compare-state-root"] else []

let register_shadow_test ~title ~tags ?compare_state_root ~sequencer_kernel
    ~shadow_kernel body =
  (* Temporary files can only be created while the test runs. *)
  let report_file = lazy (Temp.file "shadow_report.csv") in
  register_sandbox_with_observer
    ~__FILE__
    ~kernel:sequencer_kernel
    ~title
    ~tags:("shadow" :: "observer" :: tags)
    ~extra_uses:[shadow_kernel]
    ~observer_extra_arguments:(fun () ->
      shadow_arguments
        ?compare_state_root
        ~shadow_kernel
        ~report_file:(Lazy.force report_file)
        ())
  @@ fun setup -> body setup (Lazy.force report_file)

(* A row of the report. *)
type row = {level : int; kind : string}

(* Rows of the report, the header excluded. *)
let report_rows report_file =
  match read_report report_file with
  | header :: rows when header = report_header ->
      List.map
        (fun row ->
          match String.split_on_char ',' row with
          | [level; _tx_index; _tx_hash; kind; _reference; _candidate] ->
              {level = int_of_string level; kind}
          | _ -> Test.fail "Unexpected row in the report: %s" row)
        rows
  | rows ->
      Test.fail
        "The report should start with its header, got %s"
        (String.concat "\n" rows)

(* Levels having at least one row of kind [kind] (any kind by default) in the
   report. *)
let reported_levels ?kind rows =
  List.filter_map
    (fun row ->
      if Option.fold ~none:true ~some:(String.equal row.kind) kind then
        Some row.level
      else None)
    rows
  |> List.sort_uniq compare

(* The genesis block, applied when the observer starts, is compared as the
   blocks produced afterwards are. *)
let levels ~nb_blocks = List.init (nb_blocks + 1) Fun.id

let check_reported_levels ?kind ~expected rows =
  Check.(
    (reported_levels ?kind rows = expected)
      (list int)
      ~error_msg:
        (sf
           "Expected %s for the levels %%R, got the levels %%L"
           (Option.value ~default:"a report" kind)))

(* The metrics count the blocks having at least one row in the report. *)
let check_diverged_blocks observer rows =
  let* diverged_blocks =
    let* value = metric observer "octez_evm_node_shadow_diverged_blocks" in
    return (Option.value ~default:nan value)
  in
  Check.(
    (diverged_blocks = float_of_int (List.length (reported_levels rows)))
      float
      ~error_msg:"Expected %R diverged blocks in the metrics, got %L") ;
  unit

let nb_blocks = 3

let test_same_kernel_does_not_diverge () =
  register_shadow_test
    ~title:"Shadow kernel: the same kernel never diverges"
    ~tags:["same_kernel"]
    ~sequencer_kernel:Kernel.Latest
    ~shadow_kernel:(Kernel.to_uses Kernel.Latest)
  @@ fun setup report_file ->
  let* () = produce_blocks setup ~nb_blocks in
  Check.(
    (read_report report_file = [report_header])
      (list string)
      ~error_msg:"The report should only contain its header, got %L") ;
  check_diverged_blocks setup.observer []

(* The sink kernel does nothing, hence produces no block: the shadow
   execution fails on each blueprint, which is reported, whereas the node
   applies the blueprints as usual. *)
let test_shadow_kernel_without_block () =
  register_shadow_test
    ~title:"Shadow kernel: a kernel producing no block is reported"
    ~tags:["failure"]
    ~sequencer_kernel:Kernel.Latest
    ~shadow_kernel:Constant.WASM.sink
  @@ fun setup report_file ->
  let* () = produce_blocks setup ~nb_blocks in
  let rows = report_rows report_file in
  check_reported_levels
    ~kind:"candidate_failure"
    ~expected:(levels ~nb_blocks)
    rows ;
  Check.(
    (List.length rows = nb_blocks + 1)
      int
      ~error_msg:"Expected a single row per block (%R rows), got %L rows") ;
  check_diverged_blocks setup.observer rows

(* The previewnet kernel is older than the latest one: executing the same
   blueprints, the latest one also produces a block of the Michelson runtime,
   and computes another state root for the EVM block. The latter is ignored
   unless asked for. *)
let test_different_kernels_diverge ~compare_state_root =
  register_shadow_test
    ~title:
      (sf
         "Shadow kernel: different kernel versions are reported (state root %s)"
         (if compare_state_root then "compared" else "ignored"))
    ~tags:
      [
        "different_kernels";
        (if compare_state_root then "state_root" else "no_state_root");
      ]
    ~compare_state_root
    ~sequencer_kernel:Kernel.Previewnet
    ~shadow_kernel:(Kernel.to_uses Kernel.Latest)
  @@ fun setup report_file ->
  let* () = produce_blocks setup ~nb_blocks in
  let rows = report_rows report_file in
  check_reported_levels
    ~kind:"tezos_block_missing_in_reference"
    ~expected:(levels ~nb_blocks)
    rows ;
  check_reported_levels
    ~kind:"block_state_root"
    ~expected:(if compare_state_root then levels ~nb_blocks else [])
    rows ;
  (* The state root explains the difference of the block hashes, and the
     shadow kernel did produce blocks. *)
  check_reported_levels ~kind:"block_hash" ~expected:[] rows ;
  check_reported_levels ~kind:"candidate_failure" ~expected:[] rows ;
  check_diverged_blocks setup.observer rows

(* With the preconfirmation stream, the observer assembles its blocks from the
   transactions it already executed instead of applying their blueprint: there
   is nothing to compare the shadow kernel with. *)
let test_shadow_kernel_refused_with_preconfirmations () =
  let shadow_kernel = Kernel.to_uses Kernel.Latest in
  register_shadow_test
    ~title:"Shadow kernel: refused with the preconfirmation stream"
    ~tags:["preconfirmation"]
    ~sequencer_kernel:Kernel.Latest
    ~shadow_kernel
  @@ fun {observer; _} report_file ->
  let* () = Evm_node.terminate observer in
  let* () =
    Evm_node.Config_file.update
      observer
      (Evm_node.patch_config_with_experimental_feature
         ~preconfirmation_stream_enabled:true
         ())
  in
  Process.check_error
    ~msg:(rex "cannot be used with the preconfirmation stream")
    (Evm_node.spawn_run
       ~extra_arguments:(shadow_arguments ~shadow_kernel ~report_file ())
       observer)

let () =
  test_same_kernel_does_not_diverge () ;
  test_shadow_kernel_without_block () ;
  test_different_kernels_diverge ~compare_state_root:false ;
  test_different_kernels_diverge ~compare_state_root:true ;
  test_shadow_kernel_refused_with_preconfirmations ()
