open Sc_rollup_repr

module type PVM = sig
  include Sc_rollup_PVM_sig.S

  val parse_boot_sector : string -> string option

  val pp_boot_sector : Format.formatter -> string -> unit

  (* Required by L2 node: *)

  (** [get_tick state] gets the total tick counter for the given PVM state. *)
  val get_tick : state -> Sc_rollup_tick_repr.t Lwt.t

  (** PVM status *)
  type status = unit

  (** [get_status ~is_reveal_enabled state] gives you the current execution status for the PVM. *)
  val get_status :
    is_reveal_enabled:Sc_rollup_PVM_sig.is_reveal_enabled ->
    state ->
    status Lwt.t

  (** [get_outbox outbox_level state] returns the outbox in [state]
     for a given [outbox_level]. *)
  val get_outbox :
    Raw_level_repr.t -> state -> Sc_rollup_PVM_sig.output list Lwt.t
end

module Make (Context : Sc_rollup_PVM_sig.Generic_pvm_context_sig) = struct
  type state = Context.tree

  type context = Context.Tree.t

  let pp _state =
    let print ppf () = Format.fprintf ppf "Product state" in
    Lwt.return print

  type hash = Sc_rollup_repr.State_hash.t

  type proof = Context.proof

  let proof_encoding = Context.proof_encoding

  let proof_start_state proof = Context.proof_before proof

  let proof_stop_state proof = Context.proof_after proof

  let state_hash state =
    let context_hash = Context.Tree.hash state in
    Lwt.return @@ State_hash.context_hash_to_state_hash context_hash

  type status = unit

  let get_status ~is_reveal_enabled:_ _state = Lwt.return ()

  let get_outbox _level _state = Lwt.return []

  let tick_path = ["tick"]

  let tick_zero = Sc_rollup_tick_repr.of_z Z.zero

  let get_tick state =
    let open Lwt_syntax in
    let* bytes_opt = Context.Tree.find state tick_path in
    match bytes_opt with
    | None -> return tick_zero
    | Some b -> (
        let hex = Hex.of_bytes b in
        match Hex.to_string hex with
        | None -> return tick_zero
        | Some str ->
            let tick = Sc_rollup_tick_repr.of_z (Z.of_string str) in
            return tick)

  let initial_state ~empty =
    let open Lwt_syntax in
    let tick = Hex.(to_bytes (of_string (Z.to_string Z.zero))) in
    match tick with
    | None -> assert false
    | Some tick ->
        let* state = Context.Tree.add empty tick_path tick in
        return state

  let install_wasm_boot_sector state ~wasm_boot_sector ~config_left
      ~config_right =
    let open Lwt_option_syntax in
    let*? bytes = Hex.to_bytes (`Hex (wasm_boot_sector ^ config_left)) in
    let*! state = Context.Tree.add state ["boot_sector_left"] bytes in
    let*? bytes = Hex.to_bytes (`Hex (wasm_boot_sector ^ config_right)) in
    let*! state = Context.Tree.add state ["boot_sector_right"] bytes in
    return state

  let install_boot_sector state boot_sector =
    let open Lwt_syntax in
    match String.split_on_char '/' boot_sector with
    | [wasm_boot_sector; config_left; config_right] -> (
        let* state =
          install_wasm_boot_sector
            state
            ~wasm_boot_sector
            ~config_left
            ~config_right
        in
        match state with
        | None -> raise (Invalid_argument boot_sector)
        | Some state -> return state)
    | _ -> raise (Invalid_argument boot_sector)

  let is_input_state ~is_reveal_enabled:_ _state =
    Lwt.return Sc_rollup_PVM_sig.Initial

  let set_input _input state = Lwt.return state

  let eval state = Lwt.return state

  let verify_proof ~is_reveal_enabled:_ _input_given proof =
    let open Lwt_result_syntax in
    let*! result =
      Context.verify_proof proof (fun state ->
          Lwt.return (state, Sc_rollup_PVM_sig.Initial))
    in
    match result with
    | None -> failwith "Error"
    | Some (_state, request) -> return request

  let produce_proof context ~is_reveal_enabled:_ _input_given state =
    let open Lwt_result_syntax in
    let*! result =
      Context.produce_proof context state (fun state ->
          Lwt.return (state, Sc_rollup_PVM_sig.Initial))
    in
    match result with
    | None -> failwith "Error"
    | Some (proof, _request) -> return proof

  type output_proof = {
    output_proof : Context.proof;
    output_proof_output : Sc_rollup_PVM_sig.output;
  }

  let output_proof_encoding =
    let open Data_encoding in
    conv
      (fun {output_proof; output_proof_output} ->
        (output_proof, output_proof_output))
      (fun (output_proof, output_proof_output) ->
        {output_proof; output_proof_output})
      (obj2
         (req "output_proof" Context.proof_encoding)
         (req "output_proof_output" Sc_rollup_PVM_sig.output_encoding))

  let output_of_output_proof s = s.output_proof_output

  let state_of_output_proof s = proof_start_state s.output_proof

  let get_output _output = None

  let verify_output_proof p =
    let open Lwt_result_syntax in
    let transition state =
      Lwt.return (state, get_output p.output_proof_output)
    in
    let*! result = Context.verify_proof p.output_proof transition in
    match result with
    | Some (_state, Some message) ->
        return
          Sc_rollup_PVM_sig.
            {
              outbox_level = p.output_proof_output.outbox_level;
              message_index = p.output_proof_output.message_index;
              message;
            }
    | _ -> failwith "Output_proof_verification_failed"

  let produce_output_proof context state output =
    let open Lwt_result_syntax in
    let transition state = Lwt.return (state, get_output output) in
    let*! result = Context.produce_proof context state transition in
    match result with
    | Some (output_proof, Some message) ->
        return
          {
            output_proof;
            output_proof_output =
              {
                outbox_level = output.Sc_rollup_PVM_sig.outbox_level;
                message_index = output.Sc_rollup_PVM_sig.message_index;
                message;
              };
          }
    | _ -> failwith "Output proof production failed"

  (** Dissections c'est une liste de dissection chunk, un dissection chunk c'est un state_hash (option) et un tick, 
  j'imagine que le but c'est qu'on peut partir du start_chunk et rejouer tout ce qui se passe en arrivant au stop chunk et des qu'on
  a un chunk différents de ce que dit la dissection on genere la preuve pour montre qu'on a raison et on a fini *)
  let check_dissection ~default_number_of_sections:_ ~start_chunk ~stop_chunk
      _dissections =
    let open Sc_rollup_dissection_chunk_repr in
    let dist = Sc_rollup_tick_repr.distance start_chunk.tick stop_chunk.tick in
    let _section_maximum_size = Z.div dist (Z.of_int 2) in
    failwith ""

  let get_current_level _state = Lwt.return_some Raw_level_repr.root

  let parse_boot_sector str =
    match
      List.map
        (fun s ->
          match Hex.to_string @@ `Hex s with Some _ -> Some s | none -> none)
        (String.split_on_char '/' str)
    with
    | [Some wasm_boot_sector; Some config_pvm1; Some config_pvm2] ->
        let return_boot_sector =
          wasm_boot_sector ^ "/" ^ config_pvm1 ^ "/" ^ config_pvm2
        in
        Some return_boot_sector
    | _ -> None

  let pp_boot_sector ppf boot_sector = Format.fprintf ppf "%s" boot_sector

  module Internal_for_tests = struct
    let insert_failure state = Lwt.return state
  end
end

module Protocol_implementation = Make (struct
  module Tree = struct
    include Context.Tree

    type tree = Context.tree

    type t = Context.t

    type key = string list

    type value = bytes
  end

  type tree = Context.tree

  type proof = Context.Proof.tree Context.Proof.t

  let verify_proof p f =
    let open Lwt_option_syntax in
    let*? () = Result.to_option (Context_binary_proof.check_is_binary p) in
    Lwt.map Result.to_option (Context.verify_tree_proof p f)

  let produce_proof _context _state _f =
    (* Can't produce proof without full context*)
    Lwt.return_none

  let kinded_hash_to_state_hash = function
    | `Value hash | `Node hash -> State_hash.context_hash_to_state_hash hash

  let proof_before proof = kinded_hash_to_state_hash proof.Context.Proof.before

  let proof_after proof = kinded_hash_to_state_hash proof.Context.Proof.after

  let proof_encoding = Context.Proof_encoding.V2.Tree2.tree_proof_encoding
end)
