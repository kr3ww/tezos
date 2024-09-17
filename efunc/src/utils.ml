(*open Types*)

module Let = struct
  let (let>) = Lwt.bind
  let (let|>) p f = Lwt.map f p
  let (let>?) p f = Lwt.bind p (function Error e -> Lwt.return_error e | Ok x -> f x)
  let (let|>?) p f = Lwt.map (Result.map f) p
  let rok = Lwt.return_ok
  let rerr = Lwt.return_error
end
(*open Let*)

(*
let post_aux ?headers ?id base meth service params =
  Lwt.map (function
      | Error EzReq_lwt_S.UnknownError {code; msg}
        when code = -1 && msg = Some "Lwt.Resolution_loop.Canceled" ->
        raise Lwt.Canceled
      | Error EzReq_lwt_S.UnknownError {code; msg} -> Error {code; message=Option.value ~default:"" msg; data=None}
      | Error EzReq_lwt_S.KnownError {code; error} -> Error {code; message=Printexc.to_string error; data=None}
      | Ok (Error e) -> Error e
      | Ok Ok x -> Ok x)
    (EzReq_lwt.post0 ?headers ~input:(Option.value ~default:0 id, {meth; params}) base service)

let post (type o) ?headers ?id ?base (meth : o meth) : (o, error) result Lwt.t =
  match base, Config.c.Config.node with
  | None, None -> rerr {code=0; message="no node set"; data=None}
  | Some base, _ | _, Some base ->
    match meth with
    | Client_version -> post_aux ?headers ?id base "web3_clientVersion" Services.client_version ()
    | Sha3 b -> post_aux ?headers ?id base "web3_sha3" Services.sha3 b
    | Version -> post_aux ?headers ?id base "net_version" Services.version ()
    | Listening -> post_aux ?headers ?id base "net_listening" Services.listening ()
    | Peer_count -> post_aux ?headers ?id base "net_peerCount" Services.peer_count ()
    | Protocol -> post_aux ?headers ?id base "eth_protocolVersion" Services.protocol ()
    | Syncing -> post_aux ?headers ?id base "eth_syncing" Services.syncing ()
    | Coinbase -> post_aux ?headers ?id base "eth_coinbase" Services.coinbase ()
    | Mining -> post_aux ?headers ?id base "eth_mining" Services.mining ()
    | Hashrate -> post_aux ?headers ?id base "eth_hashrate" Services.hashrate ()
    | Gas_price -> post_aux ?headers ?id base "eth_gasPrice" Services.gas_price ()
    | Max_priority_fee -> post_aux ?headers ?id base "eth_maxPriorityFeePerGas" Services.max_priority_fee ()
    | Chain_id -> post_aux ?headers ?id base "eth_chainId" Services.chain_id ()
    | Accounts -> post_aux ?headers ?id base "eth_accounts" Services.accounts ()
    | Level -> post_aux ?headers ?id base "eth_blockNumber" Services.level ()
    | Balance (addr, block) -> post_aux ?headers ?id base "eth_getBalance" Services.balance (addr, block)
    | Storage (addr, index, block) -> post_aux ?headers ?id base "eth_getStorageAt" Services.storage (addr, index, block)
    | Transaction_count t ->
      let name = match t with
        | `address _ -> "eth_getTransactionCount"
        | `hash _ -> "eth_getBlockTransactionCountByHash"
        | _ -> "eth_getBlockTransactionCountByNumber" in
      post_aux ?headers ?id base name Services.transaction_count t
    | Uncle_count t ->
      let name = match t with
        | `hash _ -> "eth_getUncleCountByBlockHash"
        | _ -> "eth_getUncleCountByBlockNumber" in
      post_aux ?headers ?id base name Services.uncle_count t
    | Code (addr, lv) -> post_aux ?headers ?id base "eth_getCode" Services.code (addr, lv)
    | Sign (addr, b) -> post_aux ?headers ?id base "eth_sign" Services.sign (addr, b)
    | Sign_transaction tr -> post_aux ?headers ?id base "eth_signTransaction" Services.sign_transaction tr
    | Send_transaction tr -> post_aux ?headers ?id base "eth_sendTransaction" Services.send_transaction tr
    | Send_raw_transaction b -> post_aux ?headers ?id base "eth_sendRawTransaction" Services.send_raw_transaction b
    | Call (tr, src, gas, lv) -> post_aux ?headers ?id base "eth_call" Services.call ((tr, (src, gas)), lv)
    | Create_access_list (tr, src, gas, lv) -> post_aux ?headers ?id base "eth_createAccessList" Services.create_access_list ((tr, (src, gas)), lv)
    | Estimate_gas (tr, src, lv) -> post_aux ?headers ?id base "eth_estimateGas" Services.estimate_gas ((tr, src), lv)
    | GetBlockReceipts bl -> post_aux ?headers ?id base "eth_getBlockReceipts" Services.get_block_receipts bl
    | Block bl ->
      let name = match bl with
        | `hash _ -> "eth_getBlockByHash"
        | _ -> "eth_getBlockByNumber" in
      post_aux ?headers ?id base name Services.block (bl, false)
    | Block_exp bl ->
      let name = match bl with
        | `hash _ -> "eth_getBlockByHash"
        | _ -> "eth_getBlockByNumber" in
      post_aux ?headers ?id base name Services.block_exp (bl, true)
    | Transaction t ->
      let name = match t with
        | `hash _ -> "eth_getTransactionByHash"
        | `block _ -> "eth_getTransactionByBlockHashAndIndex"
        | _ -> "eth_getTransactionByBlockNumberAndIndex" in
      post_aux ?headers ?id base name Services.transaction t
    | Receipt b -> post_aux ?headers ?id base "eth_getTransactionReceipt" Services.transaction_receipt b
    | Uncle u ->
      let name = match u with
        | `block _ -> "eth_getUncleByBlockHashAndIndex"
        | _ -> "eth_getUncleByNumberAndIndex" in
      post_aux ?headers ?id base name Services.uncle u
    | Compilers -> post_aux ?headers ?id base "eth_getCompilers" Services.compilers ()
    | Compile (kind, code) ->
      let name = match kind with
        | `solidity -> "eth_compileSolidity"
        | `lll -> "eth_compileLLL"
        | `serpent -> "eth_compileSerpent" in
      post_aux ?headers ?id base name Services.compile code
    | Add_filter k ->
      let name = match k with
        | `filter _ -> "eth_newFilter"
        | `block -> "eth_newBlockFilter"
        | `transaction -> "eth_newPendingTransactionFilter" in
      post_aux ?headers ?id base name Services.new_filter k
    | Remove_filter i -> post_aux ?headers ?id base "eth_uninstallFilter" Services.uninstall_filter i
    | Get_filter k ->
      let name = match k with
        | `changes _ -> "eth_getFilterChanges"
        | `all _ -> "eth_getFilterLogs" in
      post_aux ?headers ?id base name Services.get_filter k
    | Logs f -> post_aux ?headers ?id base "eth_getLogs" Services.logs f
    | Work -> post_aux ?headers ?id base "eth_getWork" Services.get_work ()
    | Submit_work (nonce, pow, mix) ->
      post_aux ?headers ?id base "eth_submitWork" Services.submit_work (nonce, pow, mix)
    | Submit_hashrate (hr, cl) ->
      post_aux ?headers ?id base "eth_submitHashrate" Services.submit_hashrate (hr, cl)

let set_node ?headers s =
  Config.c.Config.node <- Some (EzAPI.BASE s);
  let|>? c = post ?headers Chain_id in
  Config.c.Config.chain_id <- Some c

let encode ti =
  let ti_data = match ti.ti_data with
    | Some (O {name; types; values}) -> Some (Evm.encode ~name types values)
    | Some (B b) -> Some b
    | None -> None in
  { ti with ti_data }

let prepare ?headers ?base ~src ti =
  let>? ti =
    if ti.ti_max_priority_fee <> Z.minus_one then rok ti
    else
      let|>? ti_max_priority_fee = post ?headers ?base Max_priority_fee in
      { ti with ti_max_priority_fee } in
  let>? ti = match ti.ti_chain_id, base, Config.c.Config.chain_id with
    | ti_chain_id, _, _ when ti_chain_id <> -1 -> rok ti
    | _, Some base, _ ->
      let|>? ti_chain_id = post ?headers ~base Chain_id in
      { ti with ti_chain_id }
    | _, _, Some ti_chain_id -> rok { ti with ti_chain_id }
    | _ ->
      let|>? ti_chain_id = post ?headers ?base Chain_id in
      { ti with ti_chain_id } in
  let>? ti =
    if ti.ti_max_fee <> Z.minus_one then rok ti
    else
      let|>? bl = post ?headers ?base @@ Block `latest in
      let ti_max_fee = Z.(add ti.ti_max_priority_fee (mul (of_int 2) bl.base_fee)) in
      { ti with ti_max_fee } in
  let>? ti =
    if ti.ti_nonce <> -1 then rok ti
    else
      let|>? ti_nonce = post ?headers ?base @@ Transaction_count (`address (src, `latest)) in
      { ti with ti_nonce } in
  let ti = encode ti in
  if ti.ti_gas_limit <> -1 then rok ti
  else
    let|>? ti_gas_limit = post ?headers ?base @@ Estimate_gas (ti, Some src, `latest) in
    { ti with ti_gas_limit }

let sign ~sk ti =
  let ti_signature = Some (Crypto.sign sk (Rope.to_string (Forge.transaction ti))) in
  { ti with ti_signature }

let send ?headers ?base ~sk ti =
  let src = Crypto.to_address @@ Crypto.to_pk sk in
  let>? ti = prepare ?base ~src ti in
  let ti = sign ~sk ti in
  let b = Evm.of_rope @@ Forge.transaction ti in
  post ?headers ?base (Send_raw_transaction b)

let call ?headers ?base ?(level=`latest) ?src ?gas ?typ ti =
  let ti = encode ti in
  let|>? b = post ?headers ?base (Call (ti, src, gas, level)) in
  match typ with
  | None -> `bytes b
  | Some t -> Evm.decode t b

let logs ?headers ?base filter = post ?headers ?base (Logs filter)

let event_filter e =
  let types = List.map fst e.e_types in
  let topic_types = List.filter_map (fun (t, indexed) -> if indexed then Some t else None) e.e_types in
  let topics, data_types = List.partition_map (fun ((t, indexed), v) ->
      if not indexed then Either.Right t
      else match v with
        | Some v -> Either.Left (Or (List.map (fun v -> Evm.(of_rope @@ encode_value t v)) v))
        | _ -> Either.Left (T None)) (List.combine e.e_types e.e_values) in
  let topics, topic_types =
    if e.e_anonymous then topics, topic_types
    else T (Some (Evm.event_id ~name:e.e_name types)) :: topics, `fbytes 32 :: topic_types in
  topics, topic_types, data_types

let merge_topics l =
  let merge_topic t1 t2 = match (t1, t2) with
    | T (Some t1), T (Some t2) when t1 <> t2 -> Or [ t1; t2 ]
    | T (Some t1), T (Some _) -> T (Some t1)
    | T (Some t), Or l | Or l, T (Some t) when not (List.mem t l) -> Or (t :: l)
    | T (Some _), Or l | Or l, T (Some _) -> Or l
    | Or l1, Or l2 -> Or (List.fold_left (fun acc x -> if List.mem x l1 then acc else x::acc) l1 l2)
    | _ -> T None in
  let rec aux acc l =
    try
      let l2 = List.map List.hd l in
      match l2 with
      | [] -> assert false
      | h :: tl ->
        let h = List.fold_left merge_topic h tl in
        aux (h :: acc) (List.map List.tl l)
    with _ -> List.rev acc in
  aux [] l

let events ?headers ?base ?from ?to_ ?addresses ?filter:f e =
  let topics, topic_types, data_types = event_filter e in
  let|>? l = match f with
    | None -> logs ?base (filter ?from ?to_ ?addresses topics)
    | Some f ->
      let|>? l = post ?headers ?base (Get_filter f) in
      List.filter_map (function `log l -> Some l | _ -> None) l in
  List.map (fun l ->
      let l_data = Evm.decode (`tuple data_types) l.l_data in
      let l_topics = List.map2 (fun t v -> Evm.decode t v) topic_types l.l_topics in
      { l with l_data; l_topics }) l

(* let multiple_events ?headers ?base ?from ?to_ ?addresses ?filter:f l = *)
(*   let l2 = List.map event_filter l in *)
(*   let topics = merge_topics @@ List.map (fun (t, _, _) -> t) l2 in *)
(*   let all_anonymous, none_anonymous = List.fold_left (fun (acc_all, acc_none) e -> *)
(*     acc_all && e.e_anonymous, (match acc_none, e.e_anonymous *)
(*     acc_none && (not e.e_anonymous)) (true, true) l in *)
(*   let|>? l = match f with *)
(*     | None -> logs ?base (filter ?from ?to_ ?addresses topics) *)
(*     | Some f -> *)
(*       let|>? l = post ?headers ?base (Get_filter f) in *)
(*       List.filter_map (function `log l -> Some l | _ -> None) l in *)
(*   List.map (fun l -> *)
(*     if none_anonymous then *)
(*       let l_data = Evm.decode (`tuple data_types) l.l_data in *)
(*       let l_topics = List.map2 (fun t v -> Evm.decode t v) topic_types l.l_topics in *)
(*       { l with l_data; l_topics }) l *)

let balance ?headers ?base ?(level=`latest) addr =
  post ?headers ?base @@ Balance (addr, level)

let storage ?headers ?base ?(level=`latest) ?typ ~slot addr =
  let|>? b = post ?headers ?base @@ Storage (addr, Z.of_int slot, level) in
  match typ with
  | None -> `bytes b
  | Some t -> Evm.decode ~storage:true t b
*)
