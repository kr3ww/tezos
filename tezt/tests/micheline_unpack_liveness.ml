(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Node / Michelson UNPACK / Micheline decode
   Invocation:   dune exec tezt/tests/main.exe -- --file micheline_unpack_liveness.ml
   Subject:      A node must not be stopped by an operation whose Michelson
                 builds and UNPACKs a deeply-nested Micheline value (the
                 L2-1767 stack-overflow shape). Within one operation's gas cap
                 such a call builds a ~32 MB value that decodes ~16.7M levels
                 deep — enough to overflow the native stack. This checks that:
                   (A) the run_operation RPC does not crash the node even when
                       asked to run such a call with an over-cap gas limit; and
                   (B) a force-injected call *at the full per-operation gas cap*
                       (which crashes an unpatched node during baking) is,
                       with the fix, included in a block but fails (not applied)
                       while the chain keeps advancing.
*)

let team = Tag.layer1

(* A tiny contract that, from a [nat] parameter [k], builds a byte sequence by
   doubling [0x0500] [k] times and UNPACKs it. The resulting bytes decode as a
   ~2^k-deep chain of single-argument primitives — the deeply-nested Micheline
   value from L2-1767. The value is built at runtime, so the contract and the
   calling operation stay tiny (the 32 KB operation-size limit is irrelevant). *)
let poison_script =
  {|parameter nat;
storage unit;
code { CAR ; INT ;
       PUSH bytes 0x0500 ; SWAP ; PUSH bool True ;
       LOOP { DIG 1 ; DUP ; CONCAT ; DUG 1 ; PUSH int -1 ; ADD ; DUP ; GT } ;
       DROP ; PUSH bytes 0x0000 ; SWAP ; CONCAT ; PUSH bytes 0x05 ; CONCAT ;
       UNPACK nat ; DROP ;
       UNIT ; NIL operation ; PAIR }|}

(* Michelson [nat] argument [k] as a Micheline JSON value. *)
let nat_arg k : JSON.u = `O [("int", `String (string_of_int k))]

let get_op_status op =
  JSON.(op |-> "metadata" |-> "operation_result" |-> "status" |> as_string)

let originate_poison client =
  let prg = Temp.file "poison.tz" in
  write_file prg ~contents:poison_script ;
  Client.originate_contract
    ~alias:"poison"
    ~amount:Tez.zero
    ~src:Constant.bootstrap1.alias
    ~prg
    ~init:"Unit"
    ~burn_cap:Tez.one
    client

let test_unpack_liveness =
  Protocol.register_test
    ~__FILE__
    ~title:"Micheline UNPACK deep value does not stop the node"
    ~tags:
      [team; "michelson"; "micheline"; "unpack"; "liveness"; "run_operation"]
  @@ fun protocol ->
  let* node, client = Client.init_with_protocol `Client ~protocol () in
  let* contract = originate_poison client in
  let* () = Client.bake_for_and_wait client in

  (* Part A: the run_operation RPC, asked to run the poison call with an
     over-cap gas limit, must return a response and leave the node alive. *)
  Log.info "Part A: run_operation with an over-cap gas limit." ;
  let* run_input =
    let payload = Operation.Manager.call ~dest:contract ~arg:(nat_arg 24) () in
    let op =
      Operation.Manager.make
        ~source:Constant.bootstrap1
        ~gas_limit:1_000_000_000
        payload
    in
    let* operation = Operation.Manager.operation [op] client in
    Operation.make_run_operation_input operation client
  in
  let* response =
    Node.RPC.call_raw
      node
      (RPC.post_chain_block_helpers_scripts_run_operation (Data run_input))
  in
  Log.info "run_operation returned HTTP %d (node did not crash)." response.code ;
  let* level_after_rpc = Node.get_level node in
  Log.info
    "Node still responsive after run_operation (level %d)."
    level_after_rpc ;

  (* Part B: a force-injected poison call is included in a block but fails,
     and the chain keeps advancing.

     The call is given the *full* per-operation gas cap (1_040_000) and
     [k = 24]. Within that budget the contract builds a ~32 MB packed value and
     UNPACKs it: WITHOUT the depth guard the decoder recurses ~16.7M levels and
     overflows the native stack while applying the operation — i.e. this exact
     operation crashes an unpatched node during baking/validation (verified: at
     the gas cap, k=24 => "Fatal error: Stack overflow"). WITH the guard the
     decode is rejected at 50_000, the operation fails cleanly (Gas_exhaustion
     on the post-rejection [unpack_failed] penalty), the block stays valid, and
     the chain advances. So this test crashes pre-fix and passes post-fix. *)
  Log.info "Part B: force-inject a full-gas poison call and bake." ;
  let* level_before = Node.get_level node in
  let* (`OpHash oph) =
    let payload = Operation.Manager.call ~dest:contract ~arg:(nat_arg 24) () in
    (* Full per-operation gas cap so the build + deserialization reach the deep
       decode, and a generous fee so the baker's fee filter includes it. *)
    let op =
      Operation.Manager.make
        ~source:Constant.bootstrap1
        ~fee:1_000_000
        ~gas_limit:1_040_000
        payload
    in
    Operation.Manager.inject ~force:true [op] client
  in
  let* () = Client.bake_for_and_wait client in
  let* block = Client.RPC.call client @@ RPC.get_chain_block () in
  let managers = JSON.(block |-> "operations" |=> 3 |> as_list) in
  (match
     List.find_opt
       (fun o -> String.equal JSON.(o |-> "hash" |> as_string) oph)
       managers
   with
  | None ->
      Test.fail "The poison operation %s was not included in the block." oph
  | Some o ->
      let status = get_op_status JSON.(o |-> "contents" |=> 0) in
      Log.info "Poison operation included with status %S." status ;
      if String.equal status "applied" then
        Test.fail
          "Expected the poison operation to fail (be included but not \
           applied), but it was applied.") ;
  let* level_after = Node.get_level node in
  Check.(
    (level_after > level_before)
      int
      ~error_msg:
        "Expected the chain to keep advancing (node alive): level before = %R, \
         after = %L.") ;
  unit

let register ~protocols = test_unpack_liveness protocols
