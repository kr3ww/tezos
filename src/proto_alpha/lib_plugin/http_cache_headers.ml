open Protocol
open Alpha_context

let get_round_end_time (ctx : Tezos_protocol_environment.Context.t)
    ~(curr_header : Tezos_base.Block_header.shell_header)
    ~(pred_header : Tezos_base.Block_header.shell_header) =
  let open Lwt_syntax in
  let* prepare_ctx_result =
    prepare
      ctx
      ~level:curr_header.level
      ~predecessor_timestamp:pred_header.timestamp
      ~timestamp:curr_header.timestamp
  in
  let next_level_timestamp =
    let open Result_syntax in
    let* ctx, _, _ = prepare_ctx_result in
    let parameteric = Constants.parametric ctx in
    let Constants.Parametric.{minimal_block_delay; delay_increment_per_round; _}
        =
      parameteric
    in
    let* durations =
      Round.Durations.create
        ~first_round_duration:minimal_block_delay
        ~delay_increment_per_round
    in
    let* round = Fitness.round_from_raw curr_header.fitness in
    Round.timestamp_of_round
      durations
      ~predecessor_timestamp:curr_header.timestamp
      ~predecessor_round:round
      ~round:Round.zero
  in
  match next_level_timestamp with
  | Ok time -> Lwt.return_some time
  | Error _ -> Lwt.return_none
