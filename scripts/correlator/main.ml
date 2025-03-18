open Misc

let rec recursively_diff ~count current_commit f =
  if count <= 0 then
    unit
  else
    (* Get the hash of the previous merge commit.
       We don't really have to get the hash, we could just accumulate ^,
       but it feels dirty to do that hundreds of times. *)
    let* previous_commit =
      let* lines =
        Run.command_lines "git" [ "rev-parse"; current_commit ^ "^" ]
      in
      match lines with
        | [ line ] -> Ok line
        | [] -> fail "unexpected empty output from git rev-parse"
        | _ :: _ :: _ -> fail "unexpected multi-line output from git rev-parse"
    in
    echo "%s" previous_commit;
    (* Ask Git for the list of files that were modified. *)
    let* modified_files =
      Run.command_lines "git" [ "diff"; "--name-only"; previous_commit; current_commit ]
    in
    f modified_files;
    recursively_diff ~count: (count - 1) previous_commit f

type correlation_table = int String_map.t String_map.t

let compute_correlation_table ~(count): (correlation_table, _) result =
  let table = ref String_map.empty in
  let* () =
    recursively_diff ~count "HEAD" @@ fun files ->
    let dirs = String_set.of_list (List.map Filename.dirname files) in
    Fun.flip String_set.iter dirs @@ fun dir1 ->
    let old_dir1_map = String_map.find_opt dir1 !table |> default String_map.empty in
    let new_dir1_map =
      String_set.fold
        (fun dir2 acc ->
           let old_count = String_map.find_opt dir2 acc |> default 0 in
           String_map.add dir2 (old_count + 1) acc)
        dirs old_dir1_map
    in
    table := String_map.add dir1 new_dir1_map !table
  in
  Ok !table

let save_correlation_table filename table =
  try
    let ch = open_out filename in
    Fun.protect ~finally: (fun () -> close_out ch) @@ fun () ->
    Marshal.to_channel ch (table: correlation_table) [];
    unit
  with Sys_error msg ->
    fail "failed to save to %s: %s" filename msg

let load_correlation_table filename =
  try
    let ch = open_in filename in
    Fun.protect ~finally: (fun () -> close_in ch) @@ fun () ->
    Ok (Marshal.from_channel ch: correlation_table)
  with Sys_error msg ->
    fail "failed to load from %s: %s" filename msg

let next_div_index = ref 0

let rec output_dir_heatmap_to_channel ~mr_count ~git_dirs (table: correlation_table) dir ch =
  let dir_s =
    match dir with
      | [] -> "."
      | head :: tail -> List.fold_left Filename.concat head tail
  in
  if String_set.mem dir_s git_dirs then
    let out x = Printf.ksprintf (output_string ch) x in
    let row = String_map.find_opt dir_s table |> default String_map.empty in
    let count = String_map.find_opt dir_s row |> default 0 |> max 0 in
    let extract_heat heat max_extracted_heat =
      let remaining_heat, used_heat =
        if heat < max_extracted_heat then
          0, heat
        else
          let remaining_heat = heat - max_extracted_heat in
          remaining_heat, max_extracted_heat
      in
      remaining_heat, max 0 @@ min 255 @@ used_heat * 255 / max_extracted_heat
    in
    let heat = count * 10000 / mr_count in
    let heat, r = extract_heat heat 10 in
    let heat, g = extract_heat heat 300 in
    let _, b = extract_heat heat 2000 in
    let bg_color = Printf.sprintf "#%02x%02x%02x" r g b in
    let color = if r + g + b > 400 then "black" else "white" in
    let div_index = !next_div_index in
    incr next_div_index;
    out "<div style=\"background-color: %s; color: %s\" onclick=\"toggle(%d)\">"
      bg_color color div_index;
    out "<span class=\"count\">%d</span> %s\n" count dir_s;
    out "<div id=\"%d\" class=\"details\">" div_index;
    (
      let row =
        Fun.flip String_map.filter row @@ fun _ sub_count ->
        sub_count > count / 20
      in
      let row = String_map.bindings row |> List.sort (fun (_, a) (_, b) -> Int.compare b a) in
      Fun.flip List.iter row @@ fun (other_dir, correlation) ->
      if other_dir <> dir_s then (
        out "<div>\n";
        out "<span class=\"count\">%d</span> %s\n" correlation other_dir;
        out "</div>\n";
      );
    );
    out "</div>\n";
    out "</div>\n";
    let dir_contents = Sys.readdir dir_s in
    Array.sort String.compare dir_contents;
    Fun.flip Array.iter dir_contents @@ fun dir_item ->
    let dir_item_s = dir_s // dir_item in
    if try Sys.is_directory dir_item_s with Sys_error _ -> false then
      output_dir_heatmap_to_channel ~mr_count ~git_dirs table (dir @ [ dir_item ]) ch

let output_heatmap ~mr_count (table: correlation_table) filename =
  (* We are only interested in directories in which there are Git-tracked files.
     So ask Git for the list. *)
  let* git_files = Run.command_lines "git" [ "ls-files" ] in
  let git_dirs = List.map Filename.dirname git_files |> String_set.of_list in
  (* Start computing and outputting the heatmap. *)
  try
    let ch = open_out filename in
    Fun.protect ~finally: (fun () -> close_out ch) @@ fun () ->
    let css = {|
.count {
  width: 5em;
  text-align: right;
  display: inline-block;
}

.details {
  display: none;
  background-color: #222222;
  color: white;
  border: 2px solid white;
  margin-left: 1em;
  margin-right: 1em;
  margin-top: 1em;
}
|} in
    let script = {|
      function toggle(id) {
  var x = document.getElementById(id);
  if (x.style.display === "none") {
    x.style.display = "block";
  } else {
    x.style.display = "none";
  }
}
|} in
    output_string ch "<html><title>Heatmap</title><style>";
    output_string ch css;
    output_string ch "</style><script>";
    output_string ch script;
    output_string ch "</script><body>";
    output_dir_heatmap_to_channel ~mr_count ~git_dirs table [] ch;
    output_string ch "</body></html>";
    unit
  with Sys_error msg ->
    fail "failed to output %s: %s" filename msg

let main () =
  let count =
    Clap.default_int
      ~long: "count"
      ~short: 'c'
      ~placeholder: "COUNT"
      ~description: "How many merge commits to consider."
      10
  in
  let cache =
    Clap.optional_string
      ~long: "cache"
      ~short: 'C'
      ~placeholder: "PATH"
      ~description:
        "Store a cache of the correlation table in PATH if it does not \
         exist. If it does exist, read the correlation table from PATH \
         instead of querying Git."
      ()
  in
  let heatmap =
    Clap.optional_string
      ~long: "heatmap"
      ~short: 'h'
      ~placeholder: "PATH"
      ~description: "Output an HTML heatmap in PATH."
      ()
  in
  let dirs =
    Clap.list_string
      ~placeholder: "DIR"
      ~description: "Restrict the output on stdout to DIR."
      ()
  in
  let dirs = String_set.of_list dirs in
  Clap.close ();

  (* Compute correlation table. *)
  let* table =
    match cache with
      | None ->
          compute_correlation_table ~count
      | Some cache ->
          if Sys.file_exists cache then (
            echo "Loading correlation table from cache: %s" cache;
            load_correlation_table cache
          )
          else
            let* table = compute_correlation_table ~count in
            let* () = save_correlation_table cache table in
            Ok table
  in
  (* Output requested [dirs]. *)
  (
    Fun.flip String_map.iter table @@ fun dir modified_with_dirs ->
    if String_set.mem dir dirs then (
      echo "---- %s" dir;
      let modified_with_dirs =
        let compare_counts (_, a) (_, b) = Int.compare b a in
        String_map.bindings modified_with_dirs
        |> List.sort compare_counts
      in
      Fun.flip List.iter modified_with_dirs @@ fun (dir, count) ->
      echo "%8d %s" count dir
    )
  );
  (* Output heatmap if requested. *)
  iter_r Option.iter heatmap (output_heatmap ~mr_count: count table)

(* Entrypoint: call [main] and handle errors. *)
let () =
  match main () with
  | Ok () -> ()
  | Error {code = `failed; message} -> (
      match message with
      | [] -> Printf.eprintf "Error (no error message)\n"
      | head :: tail ->
          Printf.eprintf "Error: %s\n" head ;
          List.iter (Printf.eprintf "=> %s\n") tail ;
          exit 1)
