module type PVM = Sc_rollup_PVM_sig.S

module Make (Pvm1 : PVM) (Pvm2 : PVM) : PVM = struct
  type state = {pvm1 : Pvm1.state; pvm2 : Pvm2.state; turn : bool}

  type context = Pvm1.context * Pvm2.context

  let pp state =
    let open Lwt_result_syntax in
    let*! pp_pvm1 = Pvm1.pp state.pvm1 in
    let*! pp_pvm2 = Pvm2.pp state.pvm2 in
    let print ppf () =
      Format.fprintf ppf "%a%a%b" pp_pvm1 () pp_pvm2 () state.turn
    in
    Lwt.return print

  type hash = Sc_rollup_repr.State_hash.t

  type proof =
    | Left of Pvm1.proof * Pvm2.hash
    | Right of Pvm1.hash * Pvm2.proof

  let proof_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"Left encoding"
          (Tag 0)
          (tup2 Pvm1.proof_encoding Sc_rollup_repr.State_hash.encoding)
          (function Left (proof, hash) -> Some (proof, hash) | _ -> None)
          (fun (proof, hash) -> Left (proof, hash));
        case
          ~title:"Right encoding"
          (Tag 1)
          (tup2 Sc_rollup_repr.State_hash.encoding Pvm2.proof_encoding)
          (function Right (hash, proof) -> Some (hash, proof) | _ -> None)
          (fun (hash, proof) -> Right (hash, proof));
      ]

  let combine_state_hashs hash_pvm1 hash_pvm2 turn =
    let bytes_pvm1 = Sc_rollup_repr.State_hash.to_bytes hash_pvm1 in
    let bytes_pvm2 = Sc_rollup_repr.State_hash.to_bytes hash_pvm2 in
    let bytes = Bytes.cat bytes_pvm1 bytes_pvm2 in
    let turn = Bytes.make 1 (Char.chr (if turn then 0 else 1)) in
    let ctxt_hash = Context_hash.of_bytes_exn (Bytes.cat turn bytes) in
    let state_hash =
      Sc_rollup_repr.State_hash.context_hash_to_state_hash ctxt_hash
    in
    state_hash

  let proof_start_state proof =
    match proof with
    | Left (proof, hash_pvm2) ->
        let hash_pvm1 = Pvm1.proof_start_state proof in
        combine_state_hashs hash_pvm1 hash_pvm2 true
    | Right (hash_pvm1, proof) ->
        let hash_pvm2 = Pvm2.proof_start_state proof in
        combine_state_hashs hash_pvm1 hash_pvm2 false

  let proof_stop_state proof =
    match proof with
    | Left (proof, hash_pvm2) ->
        let hash_pvm1 = Pvm1.proof_stop_state proof in
        combine_state_hashs hash_pvm1 hash_pvm2 true
    | Right (hash_pvm1, proof) ->
        let hash_pvm2 = Pvm2.proof_stop_state proof in
        combine_state_hashs hash_pvm1 hash_pvm2 false

  let state_hash state =
    let open Lwt_result_syntax in
    let*! hash_pvm1 = Pvm1.state_hash state.pvm1 in
    let*! hash_pvm2 = Pvm2.state_hash state.pvm2 in
    let state_hash = combine_state_hashs hash_pvm1 hash_pvm2 state.turn in
    Lwt.return state_hash

  let initial_state ~empty =
    let open Lwt_result_syntax in
    let*! pvm1 = Pvm1.initial_state ~empty:empty.pvm1 in
    let*! pvm2 = Pvm2.initial_state ~empty:empty.pvm2 in
    Lwt.return {pvm1; pvm2; turn = empty.turn}

  let install_boot_sector state boot_sector =
    let open Lwt_result_syntax in
    if state.turn then
      let*! state_pvm1 = Pvm1.install_boot_sector state.pvm1 boot_sector in
      Lwt.return {state with pvm1 = state_pvm1}
    else
      let*! state_pvm2 = Pvm2.install_boot_sector state.pvm2 boot_sector in
      Lwt.return {state with pvm2 = state_pvm2}

  let is_input_state ~is_reveal_enabled state =
    if state.turn then Pvm1.is_input_state ~is_reveal_enabled state.pvm1
    else Pvm2.is_input_state ~is_reveal_enabled state.pvm2

  let set_input input state =
    let open Lwt_result_syntax in
    if state.turn then
      let*! pvm1 = Pvm1.set_input input state.pvm1 in
      Lwt.return {state with pvm1}
    else
      let*! pvm2 = Pvm2.set_input input state.pvm2 in
      Lwt.return {state with pvm2}

  let eval state =
    let open Lwt_result_syntax in
    if state.turn then
      let*! pvm1 = Pvm1.eval state.pvm1 in
      Lwt.return {state with pvm1; turn = not state.turn}
    else
      let*! pvm2 = Pvm2.eval state.pvm2 in
      Lwt.return {state with pvm2; turn = not state.turn}

  let verify_proof ~is_reveal_enabled input_opt proof =
    match proof with
    | Left (pvm1, _pvm2_hash) ->
        Pvm1.verify_proof ~is_reveal_enabled input_opt pvm1
    | Right (_pvm1_hash, pvm2) ->
        Pvm2.verify_proof ~is_reveal_enabled input_opt pvm2

  let produce_proof (pvm1_context, pvm2_context) ~is_reveal_enabled input_opt
      state =
    let open Lwt_result_syntax in
    if state.turn then
      let* proof =
        Pvm1.produce_proof pvm1_context ~is_reveal_enabled input_opt state.pvm1
      in
      let*! hash_pvm2 = Pvm2.state_hash state.pvm2 in
      Lwt.return_ok (Left (proof, hash_pvm2))
    else
      let* proof =
        Pvm2.produce_proof pvm2_context ~is_reveal_enabled input_opt state.pvm2
      in
      let*! hash_pvm1 = Pvm1.state_hash state.pvm1 in
      Lwt.return_ok (Right (hash_pvm1, proof))

  type output_proof =
    | LeftOut of Pvm1.output_proof * Sc_rollup_repr.State_hash.t
    | RightOut of Sc_rollup_repr.State_hash.t * Pvm2.output_proof

  let output_proof_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"LeftOut encoding"
          (Tag 0)
          (tup2 Pvm1.output_proof_encoding Sc_rollup_repr.State_hash.encoding)
          (function
            | LeftOut (output_proof, pvm2_hash) -> Some (output_proof, pvm2_hash)
            | _ -> None)
          (fun (output_proof, pvm2_hash) -> LeftOut (output_proof, pvm2_hash));
        case
          ~title:"RightOut encoding"
          (Tag 1)
          (tup2 Sc_rollup_repr.State_hash.encoding Pvm2.output_proof_encoding)
          (function
            | RightOut (pvm1_hash, output_proof) ->
                Some (pvm1_hash, output_proof)
            | _ -> None)
          (fun (pvm1_hash, output_proof) -> RightOut (pvm1_hash, output_proof));
      ]

  let output_of_output_proof = function
    | LeftOut (output_proof, _) -> Pvm1.output_of_output_proof output_proof
    | RightOut (_, output_proof) -> Pvm2.output_of_output_proof output_proof

  let state_of_output_proof = function
    | LeftOut (output_proof, pvm2_hash) ->
        let pvm1_hash = Pvm1.state_of_output_proof output_proof in
        combine_state_hashs pvm1_hash pvm2_hash true
    | RightOut (pvm1_hash, output_proof) ->
        let pvm2_hash = Pvm2.state_of_output_proof output_proof in
        combine_state_hashs pvm1_hash pvm2_hash false

  let output_of_output_proof = function
    | LeftOut (output_proof, _) -> Pvm1.output_of_output_proof output_proof
    | RightOut (_, output_proof) -> Pvm2.output_of_output_proof output_proof

  let state_of_output_proof = function
    | LeftOut (output_proof, hash_pvm2) ->
        let hash_pvm1 = Pvm1.state_of_output_proof output_proof in
        combine_state_hashs hash_pvm1 hash_pvm2 true
    | RightOut (hash_pvm1, output_proof) ->
        let hash_pvm2 = Pvm2.state_of_output_proof output_proof in
        combine_state_hashs hash_pvm1 hash_pvm2 false

  let verify_output_proof = function
    | LeftOut (output_proof, _hash_pvm2) ->
        Pvm1.verify_output_proof output_proof
    | RightOut (_hash_pvm1, output_proof) ->
        Pvm2.verify_output_proof output_proof

  let produce_output_proof (context_pvm1, context_pvm2) state output =
    let open Lwt_result_syntax in
    if state.turn then
      let* output_proof =
        Pvm1.produce_output_proof context_pvm1 state.pvm1 output
      in
      let*! hash_pvm2 = Pvm2.state_hash state.pvm2 in
      Lwt.return_ok (LeftOut (output_proof, hash_pvm2))
    else
      let* output_proof =
        Pvm2.produce_output_proof context_pvm2 state.pvm2 output
      in
      let*! hash_pvm1 = Pvm1.state_hash state.pvm1 in
      Lwt.return_ok (RightOut (hash_pvm1, output_proof))

  let check_dissection ~default_number_of_sections ~start_chunk ~stop_chunk
      dissections =
    failwith ""

  let get_current_level state =
    if state.turn then Pvm1.get_current_level state.pvm1
    else Pvm2.get_current_level state.pvm2

  module Internal_for_tests = struct
    let insert_failure state =
      let open Lwt_result_syntax in
      if state.turn then
        let*! state_pvm1 = Pvm1.Internal_for_tests.insert_failure state.pvm1 in
        Lwt.return {state with pvm1 = state_pvm1}
      else
        let*! state_pvm2 = Pvm2.Internal_for_tests.insert_failure state.pvm2 in
        Lwt.return {state with pvm2 = state_pvm2}
  end
end
