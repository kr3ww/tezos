(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type addresses = {addresses : string option array; mutable count : int}

let gen_addresses nb_of_keys addresses client =
  let* addrs = Client.stresstest_gen_keys nb_of_keys client in
  List.iteri
    (fun i addr ->
      addresses.addresses.(addresses.count + i) <-
        Some addr.Account.public_key_hash)
    addrs ;
  addresses.count <- addresses.count + nb_of_keys ;
  return (List.map (fun a -> a.Account.public_key_hash) addrs)

let select_addresses ?(chance_of_reuse = 10) nb_of_addresses addresses client =
  let max_reused_addresses_number = nb_of_addresses * chance_of_reuse / 100 in
  let reused_addresses_number = Random.int max_reused_addresses_number in
  let new_addresses_number = nb_of_addresses - reused_addresses_number in
  let new_addresses_number =
    if
      new_addresses_number + addresses.count >= Array.length addresses.addresses
    then 0
    else new_addresses_number
  in
  let* new_addresses = gen_addresses new_addresses_number addresses client in
  let final_addresses = ref new_addresses in
  for _i = 0 to reused_addresses_number do
    final_addresses :=
      Option.get addresses.addresses.(Random.int addresses.count)
      :: !final_addresses
  done ;
  return !final_addresses

let pp_address_set ppf addresses =
  Format.fprintf
    ppf
    "{ %a }"
    (Format.pp_print_list
       ~pp_sep:(fun ppf () -> Format.fprintf ppf "; ")
       (fun ppf addr -> Format.fprintf ppf "\"%s\"" addr))
    addresses

let pp_address_set_ligo ppf addresses =
  Format.fprintf
    ppf
    "Set.literal [ %a ]"
    (Format.pp_print_list
       ~pp_sep:(fun ppf () -> Format.fprintf ppf "; ")
       (fun ppf (addr : Account.key) ->
         Format.fprintf ppf "(\"%s\": address)" addr.public_key_hash))
    addresses

let prepare_contract () =
  let compiled_contract = Temp.file "fa2_contract.tz" in
  let* () =
    Process.run
      "ligo"
      [
        "compile";
        "contract";
        "fa2_contract.mligo";
        "--syntax";
        "cameligo";
        "-o";
        compiled_contract;
      ]
  in
  let* () =
    Process.run
      "sed"
      [
        "-i";
        "s/CONTRACT unit ; IF_NONE { PUSH nat 0 } { DROP ; PUSH nat 10 \
         }/INDEX_ADDRESS/g";
        compiled_contract;
      ]
  in
  return compiled_contract

let originate_contract client ~(admin : Account.key) =
  let* prg = prepare_contract () in
  let metadata =
    "0x68747470733a2f2f6372696d736f6e2d726561722d7370696465722d3332342e6d7970696e6174612e636c6f75642f697066732f6261666b72656963696f376e36786f6d6f67666e323766746a6f6479766272326e716d647472726b6f776f6a6169617965656d357767626c377469"
  in
  let init_storage =
    Format.asprintf
      "init_storage_gen(%a)(%s)"
      pp_address_set_ligo
      [admin]
      metadata
  in
  let* storage =
    Process.run_and_read_stdout
      "ligo"
      ["compile"; "storage"; "fa2_contract.mligo"; init_storage]
  in
  Client.originate_contract
    ~alias:"index_address"
    ~amount:Tez.zero
    ~src:admin.alias
    ~prg
    ~init:storage
    ~burn_cap:(Tez.of_int 10)
    client

let mint_new_tokens (admin : Account.key) contract (addresses : string list)
    batch_size client =
  (* TODO: Split tokens in sublists if it cannot fit in an operation. *)
  let prepare_batch addresses =
    let arg = Format.asprintf "%a" pp_address_set addresses in
    `O
      [
        ("destination", `String contract);
        ("amount", `String "0");
        ("entrypoint", `String "mint_addresses_page");
        ("arg", `String arg);
        (* ("gas-limit", `String "10000000"); *)
      ]
  in
  let prepare_batches batch_size addresses =
    let rev_batches, rem_addresses_rev, _ =
      List.fold_left
        (fun (rev_batches, rev_addresses, rev_addresses_length) address ->
          if rev_addresses_length + 1 >= batch_size then (
            Log.info "Batch of size %d" (rev_addresses_length + 1) ;
            ( prepare_batch (List.rev (address :: rev_addresses)) :: rev_batches,
              [],
              0 ))
          else (rev_batches, address :: rev_addresses, rev_addresses_length + 1))
        ([], [], 0)
        addresses
    in
    if rem_addresses_rev <> [] then
      List.rev (prepare_batch rem_addresses_rev :: rev_batches)
    else List.rev rev_batches
  in
  let batches = prepare_batches batch_size addresses in
  let batch = `A batches |> JSON.encode_u in
  let*! () =
    Client.multiple_transfers
      ~wait:"none"
      ~giver:admin.public_key_hash
      ~json_batch:batch
      ~burn_cap:(Tez.of_int 100)
      client
  in
  let* () = Client.bake_for_and_wait client in
  unit

let rec mint ~levels ~tokens_per_level ~batch_size admin contract addresses
    client =
  if levels <= 0 then unit
  else
    let* tokens = select_addresses tokens_per_level addresses client in
    let* () =
      mint_new_tokens admin contract tokens batch_size client
      (* and* () = Client.bake_for_and_wait client  *)
    in
    mint
      ~levels:(levels - 1)
      ~tokens_per_level
      ~batch_size
      admin
      contract
      addresses
      client

let scenario protocol =
  (* let testnet = testnet () in *)
  if protocol <> Protocol.Alpha then failwith "Obviously unsupported" ;
  let* _node, client = Client.init_with_protocol `Client ~protocol () in
  let levels = Cli.get_int ~default:10 "levels" in
  let tokens_per_level = Cli.get_int ~default:100 "tokens_per_level" in
  let batch_size = Cli.get_int ~default:400 "batch_size" in
  let addresses =
    {
      addresses = Array.init (levels * tokens_per_level * 2) (fun _ -> None);
      count = 0;
    }
  in
  let admin = Account.Bootstrap.keys.(3) in
  let* contract = originate_contract client ~admin in
  let* balance_before_mint =
    Client.get_balance_for ~account:admin.public_key_hash client
  in
  let* _ = Client.bake_for_and_wait client in
  let* _ = Client.bake_for_and_wait client in
  let* () =
    mint ~levels ~tokens_per_level ~batch_size admin contract addresses client
  in
  let* balance_after_mint =
    Client.get_balance_for ~account:admin.public_key_hash client
  in
  let cost = Tez.(balance_before_mint - balance_after_mint) in
  Log.info
    "Cost of minting %d tokens: %stez"
    (levels * tokens_per_level)
    (Tez.to_string cost) ;
  unit

let register ~protocols =
  Protocol.register_test
    ~__FILE__
    ~title:"Test FA2 with index_address"
    ~tags:["fa2"; Tag.ci_disabled; Tag.memory_hungry]
    scenario
    protocols
