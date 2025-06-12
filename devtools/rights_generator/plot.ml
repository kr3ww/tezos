let the_plot = Gnuplot.create ~verbose:true ()

let plot_curve ~chunks_size ~iterations data =
  let open Gnuplot in
  let plot_output =
    Output.create
      (`Png
        ("rights_" ^ string_of_int chunks_size ^ "_" ^ string_of_int iterations
       ^ ".png"))
  in
  let () = set ~output:plot_output the_plot in
  let title =
    Format.asprintf
      "cycle length %d, number of cycles %d"
      chunks_size
      iterations
  in
  let data =
    List.rev_map
      (fun (_, stake, deviation) ->
        Q.(to_float @@ inv stake, to_float deviation))
      data
  in
  Gnuplot.plot ~logscale:("x", None) the_plot (Series.points_xy ~title data)
