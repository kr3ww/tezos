let color =
  Clap.flag
    ~set_long: "color"
    ~unset_long: "no-color"
    ~description: "Whether to use ANSI escape codes when logging to stdout."
    (
      match Sys.getenv_opt "TERM" with
        | Some "dumb" -> false
        | _ ->
            try Unix.(isatty stdout)
            with Unix.Unix_error _ -> false
    )

let verbose =
  Clap.flag
    ~set_short: 'v'
    ~set_long: "verbose"
    ~description:
      "If set, output debug messages to stdout, as well as extra \
       information for messages that have some."
    false

module File:
sig
  (** Append a string to the current log file.

      Usage: [append f]

      [f] shall return a string to write at the end of the current log file.
      A newline is added after this string as well.

      [f] is only called if there is a log file to write to.
      The strings to write should only be computed inside [f],
      to avoid unnecessary computations when there is no log file.
      Additionally, this module does not guarantee that two successive calls
      to [append] will actually write into the same file.
      So there should be a single call to [append] for a given message. *)
  val append: (unit -> string) -> unit
end =
struct

  let log_dir =
    Clap.optional_string
      ~long: "log-dir"
      ~placeholder: "PATH"
      ~description:
        "If specified, messages are logged to files in directory PATH. \
         For instance, if PATH is '/var/log/alertbot', \
         logs will be stored in files with names like \
         '/var/log/alertbot/2026-01-22T11:39:17Z.log'. \
         The date corresponds to the timestamp of the first message in the file."
      ()

  let positive_int =
    Clap.typ
      ~name: "positive int"
      ~dummy: 1
      ~parse: (
        fun s ->
          match int_of_string_opt s with
            | Some i when i <= 0 ->
                None
            | x ->
                x
      )
      ~show: string_of_int

  let max_log_file_size =
    Clap.optional positive_int
      ~long: "max-log-file-size"
      ~placeholder: "BYTES"
      ~description:
        "If specified, if logging a message would cause the current log file to \
         have a size greater than BYTES, a new log file is created instead. \
         Note that a log file may still be bigger than BYTES if the first message \
         is greater than BYTES."
      ()

  let max_log_file_count =
    Clap.optional positive_int
      ~long: "max-log-file-count"
      ~placeholder: "COUNT"
      ~description:
        "If specified, before opening a new log file, other files with the same PREFIX, \
         in the same directory and with extension '.log' are deleted \
         to ensure the total number of log files is at most COUNT. \
         Files which are older are removed first. \
         (A file is considered older if its name is smaller \
         according to lexicographical order.)"
      ()

  type current =
    {
      channel: out_channel;
      mutable size: int;
    }

  (* We do not close the file at exit, the OS does that for us.
     Using [at_exit] would risk another [at_exit] not being able to log some stuff.
     However we do
     However we are assuming that there is only one thread. *)
  let current_ref: current option ref = ref None

  let write current s =
    current.size <- current.size + String.length s + 1;
    try
      let channel = current.channel in
      output_string channel s;
      output_char channel '\n';
      flush channel
    with Sys_error error ->
      Printf.eprintf "failed to log to file: %s\n%!" error

  (* Modify [array] in place to move all items for which [f] returns [true]
     at the beginning of the array, and return the number of such items.
     The goal is to be more efficient than [Array.filter] (which does not exist anyway)
     by saving an allocation, or [Dynarray.filter] or [Array.to_list]
     followed by [List.filter] and [Array.of_list].
     But it only works if the original array is not needed afterwards,
     and if we're ok if the array is longer than the number of actually useful items
     it contains. *)
  let filter_to_the_beginning array f =
    let count = ref 0 in
    for i = 0 to Array.length array - 1 do
      if f array.(i) then (
        array.(!count) <- array.(i);
        incr count
      )
    done;
    !count

  (* Assumes [current_ref] is [None]. *)
  let open_and_write log_dir s =
    (
      match max_log_file_count with
        | None ->
            ()
        | Some max_count ->
            match Sys.readdir log_dir with
              | exception Sys_error error ->
                  Printf.eprintf "failed to read directory %s: %s\n%!" log_dir error
              | files ->
                  let current_count =
                    filter_to_the_beginning files @@ fun name ->
                    Filename.check_suffix name ".log"
                  in
                  (* At this point [files] contains [current_count] log files
                     at the beginning of the array, and the rest are not log files. *)
                  if current_count >= max_count then
                    (* We need to make room so that there are [max_count - 1] log files. *)
                    (* Sort by filename so that we can delete the oldest-looking files.
                       (There is no [Array.sort_sub] but if there would be,
                       it would avoid a call to [Array.sub] and thus would be more
                       efficient.) *)
                    let log_files = Array.sub files 0 current_count in
                    Array.fast_sort String.compare log_files;
                    for i = 0 to current_count - max_count do
                      let path = Filename.concat log_dir log_files.(i) in
                      try
                        Sys.remove path
                      with Sys_error error ->
                        Printf.eprintf "failed to delete log file %s: %s\n%!" path error
                    done
    );
    (* We could check if the file exists and try to append a number.
       But in practice if the file exists for the same timestamp:
       - maybe the system clock is a bit broken
       - or maybe [max_log_file_size] was set too low
         In any case it's probably not worth the trouble,
         especially considering it creates new problems,
         like not being able to 100% reliably use lexicographical order
         to deduce which files are older
         (unless we pad with an infinite number of zeros). *)
    let path = Filename.concat log_dir (Time.(now () |> show_stamp) ^ ".log") in
    try
      let channel = open_out path in
      current_ref := Some { channel; size = String.length s + 1 };
      output_string channel s;
      output_char channel '\n';
      flush channel
    with Sys_error error ->
      Printf.eprintf "failed to open log file %s: %s\n%!" path error

  let append f =
    match log_dir with
      | None ->
          ()
      | Some log_dir ->
          let s = f () in
          match !current_ref with
            | None ->
                open_and_write log_dir s
            | Some current ->
                match max_log_file_size with
                  | None ->
                      write current s
                  | Some max_log_file_size ->
                      if current.size + String.length s > max_log_file_size then (
                        close_out current.channel;
                        current_ref := None;
                        open_and_write log_dir s
                      )
                      else
                        write current s

end

type level =
  | Debug
  | Info
  | Warning
  | Error

type value =
  | B of bool
  | C of char
  | I of int
  | F of float
  | S of string
  | L of value list

let rec print_value = function
  | B false -> Printf.printf "false"
  | B true -> Printf.printf "true"
  | C char -> Printf.printf "%C" char
  | I int -> Printf.printf "%d" int
  | F float -> Printf.printf "%g" float
  | S string -> Printf.printf "%S" string
  | L [] -> print_string "[]"
  | L (head :: tail) ->
      print_char '[';
      print_value head;
      List.iter (fun v -> print_char ';'; print_value v) tail;
      print_char ']'

(* TODO: should we use `String for numbers, since `Float potentially loses precision? *)
let rec encode_value: value -> JSON.u = function
  | B x -> `Bool x
  | C x -> `String (String.make 1 x)
  | I x -> `Float (float x)
  | F x -> `Float x
  | S x -> `String x
  | L x -> `A (List.map encode_value x)

let print_key key =
  if color then print_string "\027[34m\027[1m";
  print_string key;
  if color then print_string "\027[0m"

let encode_level =
  (* Avoid reallocating the `String everytime. *)
  let debug = `String "debug" in
  let info = `String "info" in
  let warning = `String "warning" in
  let error = `String "error" in
  function
    | Debug -> debug
    | Info -> info
    | Warning -> warning
    | Error -> error

let message level ?extra message values =
  if verbose || (match level with Debug -> false | Info | Warning | Error -> true) then (
    print_string (
      match level, color with
        | Debug, false -> "[DBUG] "
        | Debug, true -> "[\027[2mDBUG\027[0m] "
        | Info, _ -> "[INFO] "
        | Warning, false -> "[WARN] "
        | Warning, true -> "[\027[33mWARN\027[0m] "
        | Error, false -> "[EROR] "
        | Error, true -> "[\027[31m\027[1mEROR\027[0m] "
    );
    print_string message;
    (
      match values with
        | [] ->
            ()
        | (head_key, head_value) :: tail ->
            print_string " (";
            print_key head_key;
            print_char '=';
            print_value head_value;
            (
              Fun.flip List.iter tail @@ fun (key, value) ->
              print_string ", ";
              print_key key;
              print_char '=';
              print_value value
            );
            Printf.printf ")"
    );
    Printf.printf "\n%!";
    if verbose then
      match extra with
        | None ->
            ()
        | Some extra ->
            let lines =
              (
                match extra with
                  | `String s -> s
                  | _ -> JSON.encode_u extra
              )
              |> String.split_on_char '\n'
              |> List.filter ((<>) "")
            in
            Fun.flip List.iter lines @@ fun line ->
            print_string "       ";
            print_endline line
  );
  File.append @@ fun () ->
  let json =
    `O (
      ("t", `String (Time.(show_stamp (now ())))) ::
      ("l", encode_level level) ::
      ("m", `String message) ::
      (
        match values with
          | [] ->
              []
          | _ :: _ ->
              [ "v", `O (List.map (fun (k, v) -> k, encode_value v) values) ]
      ) @
      (
        match extra with
          | None ->
              []
          | Some extra ->
              [ "x", extra ]
      )
    )
  in
  Ezjsonm.value_to_string ~minify:true json

let debug = message Debug
let info = message Info
let warn = message Warning
let error = message Error
