(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let team = Tag.layer1

open Account

(*
- compute expected output as early and possible, save it, and check later that it is the same
- RPCs with endpoint *)

let get_current_level client =
  let* current_level =
    Client.RPC.call client @@ RPC.get_chain_block_helper_current_level ()
  in
  Log.info
    ~color:Log.Color.FG.blue
    "Current level = %d and cycle = %d."
    current_level.level
    current_level.cycle ;
  return current_level

type proto_constants = {
  blocks_per_cycle : int;
  consensus_rights_delay : int;
  global_limit_of_staking_over_baking : int;
  edge_of_staking_over_delegation : int;
  limit_of_delegation_over_baking : int;
  delegate_parameters_activation_delay : int;
  unstake_finalization_delay : int;
}

let get_constants client =
  let* json =
    Client.RPC.call client @@ RPC.get_chain_block_context_constants ()
  in
  let open JSON in
  Lwt.return
  @@ {
       blocks_per_cycle = json |-> "blocks_per_cycle" |> as_int;
       consensus_rights_delay = json |-> "consensus_rights_delay" |> as_int;
       global_limit_of_staking_over_baking =
         json |-> "global_limit_of_staking_over_baking" |> as_int;
       edge_of_staking_over_delegation =
         json |-> "edge_of_staking_over_delegation" |> as_int;
       limit_of_delegation_over_baking =
         json |-> "limit_of_delegation_over_baking" |> as_int;
       delegate_parameters_activation_delay =
         json |-> "delegate_parameters_activation_delay" |> as_int;
       unstake_finalization_delay =
         json |-> "unstake_finalization_delay" |> as_int;
     }

type baking_power_contributions = {
  own_delegated : int;
  delegators_contributions : (string * int) list;
  former_delegators_unstake_requests : int;
  overstaked : int;
  total_delegated_including_overdelegated : int;
  total_delegated_after_limits : int;
  overdelegated : int;
}

(* Only keep the first 10 characters of hashes to print. *)
let shorten s = try String.sub s 0 10 with Invalid_argument _ -> s

let pp_key_short fmt {alias; public_key_hash; public_key = _; secret_key = _} =
  Format.fprintf fmt "%s(%s)" alias (shorten public_key_hash)

let pp_account fmt (alias, pkh) =
  Format.fprintf fmt "%s(%s)" alias (shorten pkh)

let pp_known_addresses fmt known_addresses =
  Format.fprintf
    fmt
    "[@,@[<v2>  %a@]@,]"
    (Format.pp_print_list
       ~pp_sep:(fun fmt () -> Format.fprintf fmt ";@,")
       (fun fmt (alias, pkh) -> Format.fprintf fmt "(%s, %s)" alias pkh))
    known_addresses

let pp_pkh ?known_addresses fmt pkh =
  match known_addresses with
  | None -> Format.pp_print_string fmt (shorten pkh)
  | Some known_addresses -> (
      match
        List.find_map
          (fun (alias, pkh') ->
            if String.equal pkh pkh' then Some alias else None)
          known_addresses
      with
      | None ->
          Log.warn
            "pkh = %s is not in known_addresses: %a"
            pkh
            pp_known_addresses
            known_addresses ;
          Format.pp_print_string fmt (shorten pkh)
      | Some alias -> pp_account fmt (alias, pkh))

let pp_delegators_contributions ?known_addresses fmt delegators_contributions =
  Format.fprintf
    fmt
    "{@,@[<hv 2>  %a@]@,}"
    (Format.pp_print_list
       ~pp_sep:(fun fmt () -> Format.fprintf fmt ",@,")
       (fun fmt (pkh, amount) ->
         Format.fprintf fmt {|"%a": %#d|} (pp_pkh ?known_addresses) pkh amount))
    delegators_contributions

let pp_contributions ?known_addresses fmt
    {
      own_delegated;
      delegators_contributions;
      former_delegators_unstake_requests;
      overstaked;
      total_delegated_including_overdelegated;
      total_delegated_after_limits;
      overdelegated;
    } =
  Format.fprintf
    fmt
    "{@[<hv 2>  own_delegated = %#d,@,\
     former_delegators_unstake_requests = %#d,@,\
     overstaked = %#d,@,\
     total_delegated_including_overdelegated = %#d,@,\
     total_delegated_after_limits = %#d,@,\
     overdelegated = %#d,@,\
     delegators_contributions = %a@]@,\
     }"
    own_delegated
    former_delegators_unstake_requests
    overstaked
    total_delegated_including_overdelegated
    total_delegated_after_limits
    overdelegated
    (pp_delegators_contributions ?known_addresses)
    delegators_contributions

let check_invariants
    {
      own_delegated;
      delegators_contributions;
      former_delegators_unstake_requests;
      overstaked;
      total_delegated_including_overdelegated;
      total_delegated_after_limits;
      overdelegated;
    } =
  let external_delegated =
    List.fold_left
      (fun acc (_pkh, amount) -> acc + amount)
      0
      delegators_contributions
  in
  Check.(
    (total_delegated_including_overdelegated
    = own_delegated + external_delegated + former_delegators_unstake_requests
      + overstaked)
      int
      ~error_msg:"Invariant 1 broken: %L <> %R") ;
  Check.(
    (total_delegated_including_overdelegated
    = total_delegated_after_limits + overdelegated)
      int
      ~error_msg:"Invariant 2 broken: %L <> %R")

type unstake_request_info = {amount : int; delegated_to : string}

let pp_unstake_request_info fmt {amount; delegated_to} =
  Format.fprintf fmt "%#d delegated to %s" amount (shorten delegated_to)

let unstake_request_infos ~account ~block client =
  let _alias, pkh = account in
  let* unstake_requests =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_unstake_requests ~block pkh
  in
  let open JSON in
  let finalizable_infos =
    List.map
      (fun request ->
        {
          amount = request |-> "amount" |> as_int;
          delegated_to = request |-> "delegate" |> as_string;
        })
      (unstake_requests |-> "finalizable" |> as_list)
  in
  let all_infos =
    match
      unstake_requests |-> "unfinalizable" |-> "delegate" |> as_string_opt
    with
    | None -> finalizable_infos
    | Some delegated_to ->
        let amount =
          List.fold_left
            (fun acc request -> acc + (request |-> "amount" |> as_int))
            0
            (unstake_requests |-> "unfinalizable" |-> "requests" |> as_list)
        in
        {amount; delegated_to} :: finalizable_infos
  in
  if not (List.is_empty all_infos) then
    Log.info
      "@[<v2>Unstaked requests for %a:@,%a@,@[<hv2>JSON: %s@]@]"
      pp_account
      account
      (Format.pp_print_list pp_unstake_request_info)
      all_infos
      (encode unstake_requests) ;
  return all_infos

let account_contribution ~delegate ~min_delegated_level client account =
  let _alias, pkh = account in
  if String.equal pkh delegate.public_key_hash then return `Delegate_itself
  else
    let* account_info =
      Client.RPC.call client
      @@ RPC.get_chain_block_context_contract
           ~block:min_delegated_level
           ~id:pkh
           ()
    in
    Log.info "account_info = %s" (JSON.encode account_info) ;
    let current_delegate =
      JSON.(account_info |-> "delegate" |> as_string_opt)
    in
    let is_delegator =
      match current_delegate with
      | Some current_delegate
        when String.equal current_delegate delegate.public_key_hash ->
          true
      | Some _ | None -> false
    in
    if is_delegator then (
      let* full_balance =
        Client.RPC.call client
        @@ RPC.get_chain_block_context_contract_full_balance
             ~block:min_delegated_level
             pkh
      in
      let full_balance = Tez.to_mutez full_balance in
      let* staked_balance =
        Client.RPC.call client
        @@ RPC.get_chain_block_context_contract_staked_balance
             ~block:min_delegated_level
             pkh
      in
      let* unstake_request_infos =
        unstake_request_infos ~account ~block:min_delegated_level client
      in
      let unstaked_for_other_delegates =
        List.fold_left
          (fun acc {amount; delegated_to} ->
            if not (String.equal delegated_to delegate.public_key_hash) then
              acc + amount
            else acc)
          0
          unstake_request_infos
      in
      if unstaked_for_other_delegates <> 0 then
        Log.warn
          "unstaked_for_other_delegates = %#d"
          unstaked_for_other_delegates ;
      let delegated =
        full_balance - staked_balance - unstaked_for_other_delegates
      in
      return (`Current_delegator (account, delegated)))
    else
      (* Not currently a delegator *)
      let* unstake_request_infos =
        unstake_request_infos ~account ~block:min_delegated_level client
      in
      let unstaked_for_this_delegate =
        List.fold_left
          (fun acc {amount; delegated_to} ->
            if String.equal delegated_to delegate.public_key_hash then
              acc + amount
            else acc)
          0
          unstake_request_infos
      in
      if Int.equal unstaked_for_this_delegate 0 then return `Unrelated
      else return (`Former_delegator unstaked_for_this_delegate)

let delegator_contribution ~delegator_pkh ~delegate ~min_delegated_level client
    =
  let* full_balance =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_full_balance
         ~block:min_delegated_level
         delegator_pkh
  in
  let full_balance = Tez.to_mutez full_balance in
  let* staked_balance =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_staked_balance
         ~block:min_delegated_level
         delegator_pkh
  in
  let delegated = full_balance - staked_balance in
  let* unstake_requests =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_unstake_requests
         ~block:min_delegated_level
         delegator_pkh
  in
  Log.info
    "delegator %s: full_balance=%d, staked=%d, delegated=%d"
    delegator_pkh
    full_balance
    staked_balance
    delegated ;
  if not (JSON.is_null unstake_requests) then
    Log.warn
      "non-empty unstake requests not supported: %s"
      (JSON.encode unstake_requests) ;
  let* delegate_json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_delegate
         ~block:min_delegated_level
         ~id:delegator_pkh
         ()
  in
  Check.(
    (delegate.public_key_hash = JSON.as_string delegate_json)
      string
      ~error_msg:"Expected delegate = %L but got %R") ;
  return (delegator_pkh, delegated)

let compute_baking_power_contributions ~constants ~delegate
    ~delegate_info_at_sampling ~min_delegated_level
    ~delegate_info_at_min_delegated_level ~known_addresses client =
  let open JSON in
  let own_staked = delegate_info_at_sampling |-> "own_staked" |> as_int in
  let external_staked =
    delegate_info_at_sampling |-> "external_staked" |> as_int
  in
  let baker_limit_millionth =
    delegate_info_at_sampling |-> "active_staking_parameters"
    |-> "limit_of_staking_over_baking_millionth" |> as_int
  in
  let max_allowed_external_staked =
    Q.(
      to_int
      @@ min
           (baker_limit_millionth // 1_000_000)
           (of_int constants.global_limit_of_staking_over_baking)
         * of_int own_staked)
  in
  let allowed_external_staked =
    min external_staked max_allowed_external_staked
  in
  let overstaked = external_staked - allowed_external_staked in
  let min_delegated_in_current_cycle =
    delegate_info_at_sampling |-> "min_delegated_in_current_cycle" |-> "amount"
    |> as_int
  in
  let total_delegated_including_overdelegated =
    min_delegated_in_current_cycle + overstaked
  in
  let total_delegated_after_limits =
    min
      total_delegated_including_overdelegated
      (own_staked * constants.limit_of_delegation_over_baking)
  in
  let overdelegated =
    total_delegated_including_overdelegated - total_delegated_after_limits
  in
  let* external_contributions =
    Lwt_list.map_p
      (account_contribution ~delegate ~min_delegated_level client)
      known_addresses
  in
  let delegators_contributions, former_delegators_unstake_requests =
    List.fold_left
      (fun (delegators_contributions, former_unstaked) -> function
        | `Delegate_itself | `Unrelated ->
            (delegators_contributions, former_unstaked)
        | `Current_delegator ((_alias, pkh), delegated) ->
            ((pkh, delegated) :: delegators_contributions, former_unstaked)
        | `Former_delegator unstaked_amount ->
            (delegators_contributions, former_unstaked + unstaked_amount))
      ([], 0)
      (List.rev external_contributions)
  in
  (* let delegators = *)
  (*   delegate_info_at_min_delegated_level |-> "delegators" |> as_list *)
  (*   |> List.map JSON.as_string *)
  (* in *)
  (* let* delegators_contributions = *)
  (*   Lwt_list.map_p *)
  (*     (fun delegator_pkh -> *)
  (*       delegator_contribution *)
  (*         ~delegator_pkh *)
  (*         ~delegate *)
  (*         ~min_delegated_level *)
  (*         client) *)
  (*     delegators *)
  (* in *)
  return
    {
      own_delegated =
        delegate_info_at_min_delegated_level |-> "own_delegated" |> as_int;
      delegators_contributions;
      former_delegators_unstake_requests;
      overstaked;
      total_delegated_including_overdelegated;
      total_delegated_after_limits;
      overdelegated;
    }

let get_selected_stake_distribution ~delegate ~for_cycle client =
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_raw_json
         ~path:["cycle"; string_of_int for_cycle; "selected_stake_distribution"]
         ()
  in
  let open JSON in
  return
    (List.find_map
       (fun obj ->
         if String.equal (obj |-> "baker" |> as_string) delegate.public_key_hash
         then (
           Log.info
             "../context/raw/json/cycle/%d/selected_stake_distribution \
              contains %s"
             for_cycle
             (JSON.encode obj) ;
           let active_stake = obj |-> "active_stake" in
           Some
             ( active_stake |-> "frozen" |> as_int,
               active_stake |-> "delegated" |> as_int ))
         else None)
       (as_list json))

let check_baking_power_computed_from_contributions ~constants ~delegate
    ~for_cycle ~level_of_sampling ~delegate_info_at_sampling
    baking_power_contributions client =
  let weighted_delegated =
    baking_power_contributions.total_delegated_after_limits
    / constants.edge_of_staking_over_delegation
  in
  let total_staked =
    JSON.(delegate_info_at_sampling |-> "total_staked" |> as_int)
  in
  let total_staked_after_limits =
    total_staked - baking_power_contributions.overstaked
  in
  let computed_baking_power = total_staked_after_limits + weighted_delegated in
  Log.info "computed_baking_power = %#d" computed_baking_power ;
  let* actual_baking_power =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate_baking_power
         ~block:(string_of_int level_of_sampling)
         delegate.public_key_hash
  in
  Check.(
    (computed_baking_power = Tez.to_mutez actual_baking_power)
      int
      ~error_msg:
        "Computed baking power from contributions is %L but RPC returns %R") ;
  (* let for_cycle_first_level = (for_cycle * constants.blocks_per_cycle) + 1 in *)
  (* let* raw_json = *)
  (*   Client.RPC.call client *)
  (*   @@ RPC.get_chain_block_context_raw_json *)
  (*        ~path:["staking_balance"; delegate.public_key_hash] *)
  (*        ~block:(string_of_int for_cycle_first_level) *)
  (*        () *)
  (* in *)
  (* Log.info *)
  (*   ~color:Log.Color.FG.gray *)
  (*   "Delegate %s: staking balance = %s" *)
  (*   delegate.alias *)
  (*   (JSON.encode raw_json) ; *)
  let* active_stake =
    get_selected_stake_distribution ~delegate ~for_cycle client
  in
  (match active_stake with
  | None ->
      Test.fail
        "Delegate %a has no active stake for cycle %d"
        pp_key_short
        delegate
        for_cycle
  | Some (frozen, delegated) ->
      Check.(
        (frozen = total_staked_after_limits)
          int
          ~error_msg:"Got active_stake.frozen = %L; expected %R") ;
      Check.(
        (delegated = weighted_delegated)
          int
          ~error_msg:"Got active_stake.delegated = %L; expected %R")) ;
  unit

let check_baking_power_contributions ~known_addresses ~constants ~for_cycle
    ~delegate client =
  let* _ = get_current_level client in
  let level_of_sampling =
    if for_cycle <= constants.consensus_rights_delay then
      (* Rights for cycles 0 to constants.consensus_rights_delay are
         initialized at protocol migration *)
      1
    else
      (* Last level of cycle for_cycle - constants.consensus_rights_delay - 1 *)
      (for_cycle - constants.consensus_rights_delay)
      * constants.blocks_per_cycle
  in
  let* delegate_info_at_sampling =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate
         ~block:(string_of_int level_of_sampling)
         delegate.public_key_hash
  in
  Log.info
    ~color:Log.Color.FG.gray
    "delegate_info_at_sampling = %s"
    (JSON.encode delegate_info_at_sampling) ;
  let min_delegated_level =
    JSON.(
      delegate_info_at_sampling |-> "min_delegated_in_current_cycle" |-> "level"
      |-> "level" |> as_int |> string_of_int)
  in
  let* delegate_info_at_min_delegated_level =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_delegate
         ~block:min_delegated_level
         delegate.public_key_hash
  in
  let* baking_power_contributions =
    compute_baking_power_contributions
      ~constants
      ~delegate
      ~delegate_info_at_sampling
      ~min_delegated_level
      ~delegate_info_at_min_delegated_level
      ~known_addresses
      client
  in
  Log.info
    "baking_power_contributions = %a"
    (pp_contributions ~known_addresses)
    baking_power_contributions ;
  check_invariants baking_power_contributions ;
  let* () =
    check_baking_power_computed_from_contributions
      ~constants
      ~delegate
      ~for_cycle
      ~level_of_sampling
      ~delegate_info_at_sampling
      baking_power_contributions
      client
  in
  unit

type delegate = {
  key : Account.key;
  delegators : Account.key list;
  former_delegators : Account.key list;
}

type model = {delegates : delegate list}

(* let* (`OpHash oph) = *)
(*   let payload = Operation.Manager.transfer ~dest:Constant.bootstrap2 () in *)
(*   let source = Constant.bootstrap1 in *)
(*   let* counter = Operation.Manager.get_next_counter ~source client in *)
(*   let batch = *)
(*     Operation.Manager.make_batch *)
(*       ~source *)
(*       ~counter *)
(*       (List.init n_transactions (fun _ -> payload)) *)
(*   in *)
(*   Operation.Manager.inject batch client *)
(* in *)

let set_delegate_and_stake ~source ~delegate ~amount_to_stake ?counter client =
  let open Operation.Manager in
  let* counter =
    match counter with
    | Some c -> return c
    | None -> Operation.Manager.get_next_counter ~source client
  in
  let ops = [reveal source; delegation ~delegate ()] in
  let ops =
    if Tez.(amount_to_stake > zero) then ops @ [stake ~source amount_to_stake]
    else ops
  in
  inject ~force:true (make_batch ~source ~counter ~fee:0 ops) client

let init_delegators ~(delegate : Account.key) ~funder delegators client =
  let* delegators =
    Lwt_list.map_s
      (fun (alias, amount_to_stake, amount_to_delegate) ->
        let* account = Client.gen_and_show_keys ~alias client in
        Log.info
          ~color:Log.Color.FG.green
          "Initializing %s (%s) that delegates to %s with staked=%a and \
           delegated=%a."
          alias
          account.public_key_hash
          delegate.alias
          Tez.pp
          amount_to_stake
          Tez.pp
          amount_to_delegate ;
        return (account, amount_to_stake, amount_to_delegate))
      delegators
  in
  let receivers =
    List.map
      (fun ((account : Account.key), amount_to_stake, amount_to_delegate) ->
        (account.alias, Tez.(amount_to_stake + amount_to_delegate)))
      delegators
  in
  let* () =
    Protocol_migration.Local_helpers.multiple_transfers
      ~baker:funder.public_key_hash
      ~giver:funder.public_key_hash
      ~receivers
      client
    (*TODO: any baker, unless rounds are shorter*)
  in
  let* () = Client.bake_for_and_wait client in
  let* () =
    Lwt_list.iter_s
      (fun (source, amount_to_stake, _amount_to_delegate) ->
        let* (`OpHash _) =
          set_delegate_and_stake ~source ~delegate ~amount_to_stake client
        in
        unit)
      delegators
  in
  let* () =
    Client.bake_for_and_wait
      ~minimal_fees:0
      ~minimal_nanotez_per_byte:0
      ~minimal_nanotez_per_gas_unit:0
      client
  in
  unit

let test_wip =
  Protocol.register_test ~__FILE__ ~title:"wip" ~tags:[team; "wip"]
  @@ fun protocol ->
  let* parameter_file =
    let base = Either.Right (protocol, None) in
    Protocol.write_parameter_file
      ~base
      [
        (* Shorter cycles for faster tests *)
        (["blocks_per_cycle"], `Int 4);
        (["nonce_revelation_threshold"], `Int 2);
        (["delegate_parameters_activation_delay"], `Int 1);
      ]
  in
  let* _node, client =
    Client.init_with_protocol ~protocol ~parameter_file `Client ()
  in
  let* constants = get_constants client in
  let delegate = Constant.bootstrap1 in
  let funder = Constant.bootstrap5 in
  let* () =
    Client.set_delegate_parameters
      ~delegate:delegate.alias
      ~limit:"5"
      ~edge:"0.5"
      client
  in
  let init_delegators_cycle =
    constants.delegate_parameters_activation_delay + 1
  in
  let* () =
    Client.bake_until_cycle ~target_cycle:init_delegators_cycle client
  in

  let* () =
    init_delegators
      ~delegate
      ~funder
      [
        ("staker1", Tez.of_int 1000, Tez.of_int 1000);
        ("staker2", Tez.of_int 2_222_222, Tez.one_mutez);
        ("staker3", Tez.one_mutez, Tez.one_mutez);
        ("delegator1", Tez.zero, Tez.of_int 1_234_567);
        ("delegator2", Tez.zero, Tez.of_int 1000);
        ("delegator3", Tez.zero, Tez.one_mutez);
        ("delegator4", Tez.zero, Tez.of_mutez_int 2);
        ("former_delegator", Tez.of_int 1000, Tez.of_int 1000);
      ]
      client
  in

  (* let* head = Client.RPC.call client @@ RPC.get_chain_block () in *)
  (* Log.info "%s" (JSON.encode head) ; *)
  let* () = Client.withdraw_delegate ~src:"former_delegator" client in
  let* () = Client.bake_for_and_wait client in

  let* known_addresses = Client.list_known_addresses client in
  Log.info "known_addresses = %a" pp_known_addresses known_addresses ;

  (* let* () = log_staking_balance ~delegate client in *)
  (* let* () = *)
  (*   repeat *)
  (*     ((2 * constants.blocks_per_cycle) - 1) *)
  (*     (fun () -> *)
  (*       let* _ = get_current_level client in *)
  (*       Client.bake_for client) *)
  (* in *)
  let sampling_cycle = init_delegators_cycle + 1 in
  let for_cycle = sampling_cycle + constants.consensus_rights_delay + 1 in
  let* () = Client.bake_until_cycle ~target_cycle:(sampling_cycle + 1) client in
  let* () =
    check_baking_power_contributions
      ~known_addresses
      ~constants
      ~for_cycle
      ~delegate
      client
  in

  Log.info
    ~color:Log.Color.FG.yellow
    "calling get_chain_delegators_contribution" ;
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_delegators_contribution
         for_cycle
         delegate.public_key_hash
         ()
  in
  Log.info
    ~color:Log.Color.FG.green
    "get_chain_delegators_contribution -> %s"
    (JSON.encode json) ;

  let sampling_cycle2 =
    max
      (init_delegators_cycle + constants.unstake_finalization_delay + 1)
      (sampling_cycle + 1)
  in
  let for_cycle2 = sampling_cycle2 + constants.consensus_rights_delay + 1 in
  let* () =
    Client.bake_until_cycle ~target_cycle:(sampling_cycle2 + 1) client
  in
  let* () =
    check_baking_power_contributions
      ~known_addresses
      ~constants
      ~for_cycle:for_cycle2
      ~delegate
      client
  in

  Log.info
    ~color:Log.Color.FG.yellow
    "calling get_chain_delegators_contribution" ;
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_delegators_contribution
         for_cycle2
         delegate.public_key_hash
         ()
  in
  Log.info
    ~color:Log.Color.FG.green
    "get_chain_delegators_contribution -> %s"
    (JSON.encode json) ;

  Log.info
    ~color:Log.Color.FG.yellow
    "calling get_chain_delegators_contribution" ;
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_delegators_contribution 3 delegate.public_key_hash ()
  in
  Log.info
    ~color:Log.Color.FG.green
    "get_chain_delegators_contribution -> %s"
    (JSON.encode json) ;

  unit

let register ~protocols = test_wip protocols
