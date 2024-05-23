open Protocol

let constants_key = [Constants_repr.version; "constants"]

let durations : Round_repr.Durations.t option ref = ref None

let get_constants ctxt =
  let open Lwt_syntax in
  let* bytes_opt = Tezos_protocol_environment.Context.find ctxt constants_key in
  match bytes_opt with
  | Some bytes ->
      return
      @@ Data_encoding.Binary.of_bytes_opt
           Constants_parametric_repr.encoding
           bytes
  | None -> return_none

let get_durations ctx =
  let open Lwt_syntax in
  match !durations with
  | Some durations -> return_some durations
  | None -> (
      let* constants_opt = get_constants ctx in
      match constants_opt with
      | None -> return_none
      | Some {minimal_block_delay; delay_increment_per_round; _} ->
          let durations_opt =
            Result.to_option
              (Round_repr.Durations.create
                 ~first_round_duration:minimal_block_delay
                 ~delay_increment_per_round)
          in
          return durations_opt)

let get_round_end_time (ctx : Tezos_protocol_environment.Context.t)
    ~(curr_header : Tezos_base.Block_header.shell_header) =
  let open Lwt_result_syntax in
  let*! durations_opt = get_durations ctx in
  match durations_opt with
  | None -> Lwt.return_none
  | Some durations -> (
      let*! round_duration =
        let*? round = Fitness_repr.round_from_raw curr_header.fitness in
        return (Round_repr.Durations.round_duration durations round)
      in
      match round_duration with
      | Ok d ->
          let round_end_timestamp =
            Time.Protocol.add curr_header.timestamp (Period_repr.to_seconds d)
          in
          Lwt.return_some (Time.System.of_protocol_exn round_end_timestamp)
      | Error _ -> Lwt.return_none)
