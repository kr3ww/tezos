let get_block_hash chain_store block_id =
  let open Lwt_syntax in
  let* block = Store.Chain.block_of_identifier chain_store block_id in
  match block with
  | Error _ -> Lwt.return_none
  | Ok block -> Lwt.return_some (Store.Block.hash block)

let get_round_end_time ~chain_alias ~block_alias node =
  let open Lwt_result_syntax in
  let chain_id = Chain_services.parse_chain chain_alias in
  let block_id = Block_services.parse_block block_alias in
  match (block_id, chain_id) with
  | Ok (`Head _), Ok chain_id -> (
      let store = Node.get_store node in
      let*! res =
        let*! chain_id = Chain_directory.get_chain_id store chain_id in
        let* chain_store = Store.get_chain_store store chain_id in
        let*! cur_block = Store.Chain.current_head chain_store in
        let* ctx = Store.Block.context chain_store cur_block in
        let curr_header = Store.Block.shell_header cur_block in
        let* pred_block = Store.Block.read_predecessor chain_store cur_block in
        let pred_header = Store.Block.shell_header pred_block in
        let*! proto_hash = Context_ops.get_protocol ctx in
        let plugin_opt = Protocol_plugin.find_http_cache_headers proto_hash in
        match plugin_opt with
        | Some (module Http_cache_headers) -> (
            let*! a =
              Http_cache_headers.get_round_end_time
                ~curr_header
                ~pred_header
                ctx
            in
            match a with
            | Some a -> return (Time.System.of_protocol_exn a)
            | None -> raise Not_found)
        | None -> raise Not_found
      in
      match res with Ok a -> return_some a | Error _ -> return_none)
  | _ -> return_none
