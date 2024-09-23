(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart Optimistic Rollups: Etherlink Sequencer + DAL
   Requirement:  make -f etherlink.mk build
                 npm install eth-cli
                 # Install cast or foundry (see: https://book.getfoundry.sh/getting-started/installation)
                 curl -L https://foundry.paradigm.xyz | bash
                 foundryup
                 make -f etherlink.mk octez-dsn-node
                 ./scripts/install_dal_trusted_setup.sh
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file dal_sequencer.ml
*)

open Helpers
open Setup
open Rpc.Syntax

let register_test =
  register_test_for_kernels
    ~__FILE__
    ~enable_dal:true
    ~threshold_encryption:false

let count_event ?(get_count_from_event = fun _event -> 1) sequencer event
    counter =
  Evm_node.wait_for sequencer event (fun json ->
      counter := !counter + get_count_from_event json ;
      (* We return None here to keep the loop running *)
      None)

let count_blueprint_sent_on_inbox sequencer counter =
  count_event sequencer "blueprint_injection_on_inbox.v0" counter

(* This test is similar to {Evm_sequencer.test_publish_blueprints} but it also checks
   that all 5 blueprints sent from the sequencer were published on the
   DAL (and none on the inbox). *)
let test_publish_blueprints_on_dal ~dal_slot =
  register_test
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "data"]
    ~title:
      (sf "Sequencer publishes the blueprints on DAL slot index %d" dal_slot)
    ~dal_slots:(Some [dal_slot])
  (* We want this test in the CI so we put no extra tags when DAL
     is active to avoid having the [ci_disabled] or [slow] tag. *)
  @@
  fun {sequencer; proxy; client; sc_rollup_node; enable_dal; _} _protocol ->
  let number_of_blueprints = 5 in

  let number_of_blueprints_sent_to_inbox = ref 0 in
  let number_of_blueprints_sent_to_dal = ref 0 in
  let number_of_signals = ref 0 in

  let inbox_counter_p =
    count_blueprint_sent_on_inbox sequencer number_of_blueprints_sent_to_inbox
  in

  let dal_counter_p =
    count_event
      sequencer
      "blueprint_injection_on_DAL.v0"
      number_of_blueprints_sent_to_dal
  in

  let signal_counter_p =
    count_event
      ~get_count_from_event:(fun event ->
        JSON.(event |-> "signals" |> as_list |> List.length))
      sequencer
      "signal_publisher_signal_signed.v0"
      number_of_signals
  in

  let* _ =
    repeat number_of_blueprints (fun () ->
        let*@ _ = produce_block sequencer in
        unit)
  in

  (* Wait more to avoid flakiness, in particular with DAL *)
  let timeout = if enable_dal then 50. else 5. in
  let* () =
    Evm_node.wait_for_blueprint_injected ~timeout sequencer number_of_blueprints
  in

  (* At this point, the evm node should call the batcher endpoint to publish
     all the blueprints. Stopping the node is then not a problem. *)
  let* () =
    bake_until_sync ~__LOC__ ~sc_rollup_node ~client ~sequencer ~proxy ()
  in

  let* () =
    (* bake 2 block when DAL is enabled so evm_node sees it as
       finalized in `rollup_node_follower` *)
    if enable_dal then
      repeat 2 (fun () ->
          let* _lvl = next_rollup_node_level ~sc_rollup_node ~client in
          unit)
    else unit
  in

  (* We have unfortunately noticed that the test can be flaky. Sometimes,
     the following RPC is done before the proxy being initialised, even though
     we wait for it. The source of flakiness is unknown but happens very rarely,
     we put a small sleep to make the least flaky possible. *)
  let* () = Lwt_unix.sleep 2. in
  let* () = check_head_consistency ~left:sequencer ~right:proxy () in
  let expected_nb_of_bp_on_dal, expected_nb_of_bp_on_inbox =
    if enable_dal then (number_of_blueprints, 0) else (0, number_of_blueprints)
  in
  let expected_nb_of_signals =
    1
    (* We sent few blueprints and they are empty. They all fit in a single DAL slot. *)
  in
  Check.(expected_nb_of_bp_on_dal = !number_of_blueprints_sent_to_dal)
    ~__LOC__
    Check.int
    ~error_msg:
      "Wrong number of blueprints published on the DAL; Expected %L, got %R." ;
  Check.(expected_nb_of_signals = !number_of_signals)
    ~__LOC__
    Check.int
    ~error_msg:"Wrong number of signals signed; Expected %L, got %R." ;
  Check.(expected_nb_of_bp_on_inbox = !number_of_blueprints_sent_to_inbox)
    ~__LOC__
    Check.int
    ~error_msg:
      "Wrong number of blueprints published on the inbox; Expected %L, got %R." ;
  Lwt.cancel dal_counter_p ;
  Lwt.cancel inbox_counter_p ;
  Lwt.cancel signal_counter_p ;
  unit

(* We aim to send data big enough to trigger splitting in multiple
   chunks, or multiple slots. Chunks size depends on the size of
   messages in the inbox, which is for now of 4096 bytes. We build
   transactions that are far bigger so that we can be sure they will
   be added to a blueprint that will be chunked. *)
let build_transaction_with_large_data
    ?(source_private_key = Eth_account.bootstrap_accounts.(0).private_key)
    ?(to_public_key = Eth_account.bootstrap_accounts.(0).address) sequencer =
  let data = String.make 100_000 '0' in
  Eth_cli.transaction_send
    ~source_private_key
    ~to_public_key
    ~value:Wei.zero
    ~data
    ~endpoint:(Evm_node.endpoint sequencer)

let test_chunked_blueprints_on_dal =
  register_test
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "chunks"]
    ~title:
      "Sequencer publishes entire blueprints of more than one chunk to the DAL"
  @@ fun {sequencer; sc_rollup_node; client; proxy; _} _protocol ->
  let number_of_blueprints_sent_to_inbox = ref 0 in

  let inbox_counter_p =
    count_blueprint_sent_on_inbox sequencer number_of_blueprints_sent_to_inbox
  in

  let* _tx_hash =
    send_transaction_to_sequencer
      (build_transaction_with_large_data sequencer)
      sequencer
  and* _level, nb_chunks =
    Evm_node.wait_for_blueprint_injected_on_dal sequencer
  in
  Check.(
    (nb_chunks >= 2)
      int
      ~error_msg:
        "The number of chunks injected should be at least %R but it is %L") ;
  (* bake until the sequencer and the rollup are in sync, to assess the input
     has been read correctly. *)
  let* () =
    bake_until_sync ~__LOC__ ~sc_rollup_node ~client ~sequencer ~proxy ()
  in
  Check.(
    (!number_of_blueprints_sent_to_inbox = 0)
      int
      ~error_msg:
        "No blueprint should've been sent through the inbox, otherwise it \
         means that the data has been sent via the catchup mechanism") ;
  Lwt.cancel inbox_counter_p ;
  unit

let test_more_than_one_slot_per_l1_level =
  register_test
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "chunks"]
    ~title:
      "Sequencer publishes entire blueprints on more than one slot to the DAL"
  @@ fun {sequencer; sc_rollup_node; client; proxy; _} _protocol ->
  let number_of_blueprints_sent_to_inbox = ref 0 in
  let inbox_counter_p =
    count_blueprint_sent_on_inbox sequencer number_of_blueprints_sent_to_inbox
  in
  let sends =
    List.init 3 (fun i () ->
        build_transaction_with_large_data
          ~source_private_key:Eth_account.bootstrap_accounts.(i).private_key
          sequencer
          ())
  in
  let* n, _txs = send_transactions_to_sequencer ~sends sequencer in
  Check.((n = 3) int) ~error_msg:"Expected three transactions in the block" ;
  let* () =
    bake_until_sync ~__LOC__ ~sc_rollup_node ~client ~sequencer ~proxy ()
  and* _smart_rollup_address, signals =
    Evm_node.wait_for_signal_signed sequencer
  in
  (* We check that there was a level at which at least 2 slots were
     published. We do so by turning the list of signals into a map of
     levels (ML) associating to each level a set of the signaled slot
     (SSL) indices published at this level. *)
  let module SSL = Set.Make (Int) in
  let module ML = Map.Make (Int) in
  let m =
    List.fold_left
      (fun acc (slot_index, published_level) ->
        ML.update
          published_level
          (Option.fold
             ~none:(Some (SSL.singleton slot_index))
             ~some:(fun slots -> Some (SSL.add slot_index slots)))
          acc)
      ML.empty
      signals
  in
  let more_than_one_slot =
    ML.exists (fun _ signaled_slots -> SSL.cardinal signaled_slots >= 2) m
  in
  Check.(
    is_true
      more_than_one_slot
      ~error_msg:
        "Only one DAL slot has been used for each L1 level, expected at least \
         two.") ;
  Check.(
    (!number_of_blueprints_sent_to_inbox = 0)
      int
      ~error_msg:
        "No blueprint should've been sent through the inbox, otherwise it \
         means that the data has been sent via the catchup mechanism") ;
  Lwt.cancel inbox_counter_p ;
  unit

(************************************************)

let _craft_tx_with_efunc =
  let open Efunc in
  let open Eth in
  let utils_encode ti =
    let ti_data =
      match ti.ti_data with
      | Some (O {name; types; values}) -> Some (Evm.encode ~name types values)
      | Some (B b) -> Some b
      | None -> None
    in
    {ti with ti_data}
  in
  let utils_sign ~sk ti =
    let ti_signature =
      Some (Crypto.sign sk (Rope.to_string (Forge.transaction ti)))
    in
    {ti with ti_signature}
  in
  let prepare_and_forge_tx ?(chain_id = -1) ?(nonce = -1) ?(gas_limit = -1)
      ?(max_priority_fee = Z.minus_one) ?(max_fee = Z.minus_one)
      ?(value = Z.zero) ?data ?(access_list = []) ?signature ?max_blob_fee
      ?(blob_versioned_hashes = []) ?(blobs = []) ~sk ~ti_to () =
    let open Eth in
    let ti =
      {
        ti_max_priority_fee = max_priority_fee;
        ti_max_fee = max_fee;
        ti_value = value;
        ti_data = data;
        ti_chain_id = chain_id;
        ti_nonce = nonce;
        ti_gas_limit = gas_limit;
        ti_access_list = access_list;
        ti_signature = signature;
        ti_to;
        ti_max_fee_per_blob_gas = max_blob_fee;
        ti_blob_versioned_hashes = blob_versioned_hashes;
        ti_blobs = blobs;
      }
    in
    let tb = utils_encode ti in
    let ts = utils_sign ~sk tb in
    let forged = Forge.transaction ts in
    let hex = Evm.of_rope forged in
    let tx_hash =
      forged |> Rope.to_string |> Crypto.keccak |> Hex.of_string |> Hex.show
    in
    (ts, hex, tx_hash)
  in
  fun ~account:(nonce, _account, _efunc_addr, efunc_sk)
      ~base_fee_per_gas
      ~to_public_key:(_address, eth_address)
      ~value
      () ->
    let curr_nonce = !nonce in
    incr nonce ;
    let _signed_op, signed_op_bytes, _op_hash =
      prepare_and_forge_tx
        ~sk:efunc_sk
        ~chain_id:1337
        ~nonce:curr_nonce
        ~ti_to:(Some eth_address)
        ~value
        ~gas_limit:100_000
        ~max_fee:(Z.of_int base_fee_per_gas)
        ~max_priority_fee:(Z.of_int (base_fee_per_gas + 1))
        ()
    in
    Lwt.return
    @@ Rpc.Request.eth_sendRawTransaction ~raw_tx:(signed_op_bytes :> string)

let _craft_tx_with_cast ?(nonce = 0) ~to_public_key:(address, _eth_address)
    ~base_fee_per_gas ~account:(account, _efunc_addr, _efunc_sk) () =
  let _data = String.make 100_000 '0' in
  let* raw_tx =
    Cast.craft_tx
      ~source_private_key:account.Eth_account.private_key
      ~chain_id:1337
      ~nonce
      ~gas:100_000
      ~address
      ~gas_price:base_fee_per_gas
      ~value:Wei.one
      ()
  in
  Lwt.return @@ Rpc.Request.eth_sendRawTransaction ~raw_tx

let bake_for ?(delegates = `All) ?count client =
  let keys =
    match delegates with
    | `All ->
        (* The argument ~keys:[] allows to bake with all available delegates. *)
        []
    | `For keys -> keys
  in
  Client.bake_for_and_wait client ~keys ?count

let test_bench_of_transfers =
  register_test
    ~time_between_blocks:Nothing
    ~tags:["evm"; "sequencer"; "chunks"]
    ~title:(Format.sprintf "Bench of transfers - Inject first")
  @@ fun {sequencer; sc_rollup_node; client; proxy; _} _protocol ->
  Format.eprintf "### HELLO@." ;

  let number_of_blueprints_sent_to_inbox = ref 0 in
  let inbox_counter_p =
    Evm_node.wait_for sequencer "blueprint_injection_on_inbox.v0" (fun _json ->
        Format.eprintf "@.@.@.FAIL: catch-up needed@.@.@." ;
        exit 0)
  in
  let receiver_account =
    let addr = "0x6a6b7F2e2f733289aee5485465F96f285033f237" in
    (addr, Efunc.Eth.a (String.sub addr 2 40))
  in
  let max = 8 (*64*) in

  let* b =
    Eth_cli.balance
      ~account:Eth_account.bootstrap_accounts.(0).address
      ~endpoint:(Evm_node.endpoint sequencer)
  in
  Format.eprintf "Initial balances is %s@." (Wei.to_string b) ;

  let _before0 = Unix.gettimeofday () in

  let half_balances =
    ref @@ Z.of_string "10000000000000000000000000000000000000"
  in

  let accounts = Array.to_list Eth_account.bootstrap_accounts in
  let initial_accounts =
    let open Efunc in
    List.map
      (fun account ->
        let sk = account.Eth_account.private_key in
        ( ref 0,
          account,
          Eth.a (String.sub account.Eth_account.address 2 40),
          Libsecp256k1.External.Key.read_sk_exn (Eth.Crypto.context ())
          @@ Hex.to_bigstring (`Hex (String.sub sk 2 (String.length sk - 2))) ))
      accounts
  in

  let accounts = ref initial_accounts in
  let sends = ref [] in
  let more_accounts = Eth_account.more_accounts in
  (*****)
  let cpt = ref 0 in
  let open Efunc in
  let* base_fee_per_gas = Rpc.get_gas_price sequencer in
  Format.eprintf "## base_fee_per_gas: %ld@." base_fee_per_gas ;
  let _base_fee_per_gas = 1000 * Int32.to_int base_fee_per_gas in

  let base_fee_per_gas = Z.(to_int (pow (of_int 2) 56)) in

  let round = ref 0 in
  while !cpt < Array.length more_accounts do
    incr round ;
    Format.eprintf
      "### Airdrop round %d, cpt:%d, extra accounts num: %d@."
      !round
      !cpt
      (Array.length more_accounts) ;
    half_balances := Z.div !half_balances (Z.of_int 2) ;
    let to_send = ref [] in
    try
      let new_accounts =
        List.mapi
          (fun i from ->
            let into = more_accounts.(!cpt + i) in
            let addr = String.sub into.Eth_account.address 2 40 in
            let into_addr = Eth.a addr in
            let sk = into.Eth_account.private_key in
            let op =
              _craft_tx_with_efunc
                ~value:!half_balances
                ~base_fee_per_gas
                ~account:from
                ~to_public_key:(addr, into_addr)
                ()
            in
            to_send := op :: !to_send ;
            ( ref 0,
              into,
              into_addr,
              Libsecp256k1.External.Key.read_sk_exn (Eth.Crypto.context ())
              @@ Hex.to_bigstring
                   (`Hex (String.sub sk 2 (String.length sk - 2))) ))
          !accounts
      in
      accounts := List.rev_append new_accounts !accounts ;
      cpt := !cpt + List.length new_accounts ;
      sends := !to_send :: !sends
      (*if !cpt / List.length initial_accounts > 128 then raise Exit*)
    with
    | Exit -> cpt := Array.length more_accounts + 1
    | Invalid_argument s ->
        Format.eprintf "# Invalid argument: %s@." s ;
        cpt := Array.length more_accounts + 1
  done ;

  (*****)
  Format.eprintf "### Try to have %d initial accounts@." (List.length !accounts) ;

  let* sends = Lwt_list.rev_map_s Lwt.all !sends in
  let* () =
    Lwt_list.iter_s
      (fun sends ->
        Format.eprintf "### Make %d TXS@." (List.length sends) ;
        let* _n = send_transactions_batch_to_sequencer ~sends sequencer in
        Lwt.return_unit)
      sends
  in

  let* () =
    bake_until_sync
      ~__LOC__
      ~sc_rollup_node
      ~client
      ~sequencer
      ~proxy
      ~timeout_in_blocks:6000
      ~timeout:6000.
      ()
  and* _smart_rollup_address, _signals =
    Evm_node.wait_for_signal_signed sequencer ~timeout:600.
  in

  let accounts = List.rev !accounts in

  (*
  let* () =
    Lwt_list.iter_s
      (fun (nonce, account, _addr, _sk) ->
        let* b =
          Eth_cli.balance
            ~account:account.Eth_account.address
            ~endpoint:(Evm_node.endpoint sequencer)
        in
        Format.eprintf "=== (nonce:%d) balance: %s@." !nonce (Wei.to_string b) ;
        Lwt.return_unit)
      accounts
  in
     *)
  let before = Unix.gettimeofday () in
  Format.eprintf
    "### HERE WE GO: initial + airdropped accounts: %d@."
    (List.length accounts) ;

  (*****)
  let rec foo (n : int) accounts accu =
    (* x 2 to avoid a "Max gas fee too low" error *)
    let* base_fee_per_gas = Rpc.get_gas_price sequencer in
    let _base_fee_per_gas = 1000 * Int32.to_int base_fee_per_gas in
    let base_fee_per_gas = Z.(to_int (pow (of_int 2) 56)) in

    if n >= max then Lwt.return (List.rev accu)
    else
      let* sends =
        accounts
        |> Lwt_list.map_s (fun account ->
               _craft_tx_with_efunc
                 ~value:Z.one
                 ~base_fee_per_gas
                 ~account
                 ~to_public_key:receiver_account
                 ())
      in
      foo (n + 1) accounts (sends :: accu)
  in

  (*****)
  let accounts =
    accounts
    |> List.mapi (fun i e -> if i < 2048 + (2048 / 3) then Some e else None)
    |> List.filter_map Fun.id
  in

  Format.eprintf "### %d accounts selected@." (List.length accounts) ;

  let* ll = foo 0 accounts [] in
  let crafted = Unix.gettimeofday () in

  let* () =
    Lwt_list.iter_s
      (fun sends ->
        Format.eprintf "### Make %d TXS@." (List.length sends) ;
        let* _n = send_transactions_batch_to_sequencer ~sends sequencer in
        Lwt.return_unit)
      ll
  in

  (*
  let* () =
    repeat 10 (fun () ->
        let* () = bake_for client in
        Lwt_unix.sleep 10.)
  in
*)
  let injected = Unix.gettimeofday () in
  let* () =
    bake_until_sync
      ~__LOC__
      ~sc_rollup_node
      ~client
      ~sequencer
      ~proxy
      ~timeout_in_blocks:6000
      ~timeout:6000.
      ()
  and* _smart_rollup_address, _signals =
    Evm_node.wait_for_signal_signed sequencer ~timeout:600.
  in

  let after = Unix.gettimeofday () in
  let delta = after -. before in
  let* b =
    Eth_cli.balance
      ~account:(fst receiver_account)
      ~endpoint:(Evm_node.endpoint sequencer)
  in
  Format.eprintf
    "### Balance %s (= amounts of TXs) (%f seconds), %f ops per second, \
     Craft:%f secs, Inject:%f secs, Bake until sync:%f secs@."
    (Wei.to_string b)
    delta
    ((Wei.of_wei_z b |> Z.to_float) /. delta)
    (crafted -. before)
    (injected -. crafted)
    (after -. injected) ;
  Format.eprintf
    "### %d blueprints sent via inbox@."
    !number_of_blueprints_sent_to_inbox ;
  Check.(
    (!number_of_blueprints_sent_to_inbox = 0)
      int
      ~error_msg:
        "No blueprint should've been sent through the inbox, otherwise it \
         means that the data has been sent via the catchup mechanism") ;
  Lwt.cancel inbox_counter_p ;
  unit

let protocols = Protocol.all

let () =
  test_publish_blueprints_on_dal protocols ~dal_slot:4 ;
  (* Also run the test for slot index 0 because it is a particular
     case in the RLP encoding used to send signals to the rollup. *)
  test_publish_blueprints_on_dal protocols ~dal_slot:0 ;
  test_chunked_blueprints_on_dal protocols ;
  test_more_than_one_slot_per_l1_level protocols ;
  test_bench_of_transfers protocols
