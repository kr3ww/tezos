open Lwt_result_syntax

(** Using the protocols sampler to compute a list of round 0 rights  *)
let compute_rights_chunk ~sampler_state ~levels ~seed =
  let generate ~seed ~level ~slot =
    Random.owner ~sampler_state ~seed ~level ~slot
  in
  List.map_es (fun level -> generate ~seed ~level ~slot:0) levels

type rights = (string * int64 * int) list

let compute_rights ~chunk_size ~iterations ~bakers_stake : rights tzresult Lwt.t
    =
  let sampler_state =
    let open Tezos_protocol_022_PsRiotum.Protocol in
    Sampler.create bakers_stake
  in

  let*? cycle_eras =
    (* flemmagic *)
    Obj.magic
    @@
    let open Tezos_protocol_022_PsRiotum.Protocol in
    Level_repr.Internal_for_tests.make_cycle_eras
      ~blocks_per_cycle:(Int32.of_int chunk_size)
      ~blocks_per_commitment:14l
  in
  let seeds =
    let open Tezos_protocol_022_PsRiotum.Protocol in
    Seed_repr.initial_seeds iterations
  in
  let levels ~iteration ~chunk_size =
    List.init_e ~when_negative_length:[] chunk_size (fun i ->
        let open Tezos_protocol_022_PsRiotum.Protocol in
        Level_repr.Internal_for_tests.level_from_int32
          ~cycle_eras
          (Int32.of_int (i + (iteration + chunk_size)))
        |> Tezos_protocol_022_PsRiotum.Environment.wrap_tzresult)
  in

  let summary ~rights ~previous =
    List.map
      (fun (baker, stake, init_count) ->
        ( baker,
          stake,
          List.fold_left
            (fun cpt b -> if baker = b then cpt + 1 else cpt)
            init_count
            rights ))
      previous
  in
  let rec loop i acc =
    if i >= iterations then return acc
    else
      let seed =
        match List.nth seeds i with Some s -> s | None -> assert false
      in
      let*? levels = levels ~iteration:i ~chunk_size in
      let* rights = compute_rights_chunk ~sampler_state ~levels ~seed in
      let acc = summary ~rights ~previous:acc in
      loop (i + 1) acc
  in
  loop 0 (List.map (fun (a, b) -> (a, b, 0)) bakers_stake)

let to_csv (data : rights) : Csv.t =
  List.map
    (fun (baker, stake, blocks_count) ->
      [baker; Int64.to_string stake; string_of_int blocks_count])
    data

let of_csv data : rights =
  List.mapi
    (fun lno line ->
      match line with
      | [baker; stake; blocks_count] ->
          (baker, Int64.of_string stake, int_of_string blocks_count)
      | _ -> Format.kasprintf Stdlib.failwith "malformed line %d" lno)
    data

let dump_data ~chunk_size ~iterations (data : rights) =
  let filename =
    "rights_" ^ string_of_int chunk_size ^ "_" ^ string_of_int iterations
  in
  let output = Csv.to_channel (open_out filename) in
  Csv.output_all output (to_csv data)

let load_data ~chunks_size ~iterations =
  let filename =
    "rights_" ^ string_of_int chunks_size ^ "_" ^ string_of_int iterations
  in
  let input = open_in filename in
  of_csv @@ Csv.load_in input
