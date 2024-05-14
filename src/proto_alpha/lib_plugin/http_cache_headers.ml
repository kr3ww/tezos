open Protocol
open Alpha_context

(** [get_round_end_time ctx curr_header pred_header] gets the time at which
    the current round ends which is the time at which the next round starts. Useful
    to get an estimate of when the next block should arrive.
*)
let get_round_end_time (ctx : Tezos_protocol_environment.Context.t)
    ~(curr_header : Tezos_base.Block_header.shell_header)
    ~(pred_header : Tezos_base.Block_header.shell_header) =
  let open Lwt_result_syntax in
  let*! next_round_timestamp =
    let* ctx, _, _ =
      prepare
        ctx
        ~level:curr_header.level
        ~predecessor_timestamp:pred_header.timestamp
        ~timestamp:curr_header.timestamp
    in
    let parameteric = Constants.parametric ctx in
    let Constants.Parametric.{minimal_block_delay; delay_increment_per_round; _}
        =
      parameteric
    in
    let*? durations =
      Round.Durations.create
        ~first_round_duration:minimal_block_delay
        ~delay_increment_per_round
    in
    let*? round = Fitness.round_from_raw curr_header.fitness in
    let d = Round.round_duration durations round in
    return @@ Time.Protocol.add curr_header.timestamp (Period.to_seconds d)
  in
  match next_round_timestamp with
  | Ok time -> Lwt.return_some (Time.System.of_protocol_exn time)
  | Error _ -> Lwt.return_none
