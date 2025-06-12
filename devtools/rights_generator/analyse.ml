let normalize_data data ~total_blocks =
  let sum =
    List.fold_left
      (fun sum (_baker, stake, _blocks) -> Int64.add sum stake)
      0L
      data
  in
  List.map
    (fun (baker, stake, blocks) ->
      ( baker,
        Q.(inv (of_int64 stake / of_int64 sum)),
        Q.(inv (blocks // total_blocks)) ))
    data

let crunch_data ~chunks_size ~iterations data =
  let total_blocks = chunks_size * iterations in
  let data = normalize_data data ~total_blocks in
  let deviation =
    List.map
      (fun (baker, stake_period, actual_period) ->
        let deviation = Q.(stake_period - actual_period) in

        (baker, stake_period, deviation))
      data
  in
  ( deviation,
    Q.(
      List.fold_left Q.add Q.zero (List.map (fun (_, _, a) -> a) deviation)
      / (of_int @@ List.length deviation)),
    Q.(
      List.fold_left
        Q.add
        Q.zero
        (List.map (fun (_, _, a) -> Q.abs a) deviation)
      / (of_int @@ List.length deviation)) )

let pp_q ppf q =
  let f = Q.to_float q in
  Format.fprintf ppf "%.1f" f

let print_crunched ~chunks_size ~iterations :
    (string * Q.t * Q.t) trace * Q.t * Q.t -> unit = function
  | crunched, mean, abs_mean ->
      Format.printf
        "mean of deviations: %a@. mean of abs deviation %a@. @[<v 2>%a@]"
        pp_q
        mean
        pp_q
        abs_mean
        (Format.pp_print_list (fun ppf (baker, stake, deviation) ->
             Format.fprintf ppf "@[%s\t%a\t%a@]" baker pp_q stake pp_q deviation))
        crunched ;
      Plot.plot_curve ~chunks_size ~iterations crunched
