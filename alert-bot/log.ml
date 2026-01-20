let color =
  Clap.flag
    ~set_long: "color"
    ~unset_long: "no-color"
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
    false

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

let rec eprint_value = function
  | B false -> Printf.eprintf "false"
  | B true -> Printf.eprintf "true"
  | C char -> Printf.eprintf "%C" char
  | I int -> Printf.eprintf "%d" int
  | F float -> Printf.eprintf "%g" float
  | S string -> Printf.eprintf "%S" string
  | L [] -> prerr_string "[]"
  | L (head :: tail) ->
      prerr_char '[';
      eprint_value head;
      List.iter (fun v -> prerr_char ';'; eprint_value v) tail;
      prerr_char ']'

let prerr_key key =
  if color then prerr_string "\027[34m\027[1m";
  prerr_string key;
  if color then prerr_string "\027[0m"

let message level ?extra message values =
  if verbose || (match level with Debug -> false | Info | Warning | Error -> true) then (
    prerr_string (
      match level, color with
        | Debug, false -> "[DBUG] "
        | Debug, true -> "[\027[2mDBUG\027[0m] "
        | Info, _ -> "[INFO] "
        | Warning, false -> "[WARN] "
        | Warning, true -> "[\027[33mWARN\027[0m] "
        | Error, false -> "[EROR] "
        | Error, true -> "[\027[31m\027[1mEROR\027[0m] "
    );
    prerr_string message;
    (
      match values with
        | [] ->
            ()
        | (head_key, head_value) :: tail ->
            prerr_string " (";
            prerr_key head_key;
            prerr_char '=';
            eprint_value head_value;
            (
              Fun.flip List.iter tail @@ fun (key, value) ->
              prerr_string ", ";
              prerr_key key;
              prerr_char '=';
              eprint_value value
            );
            Printf.eprintf ")"
    );
    Printf.eprintf "\n%!";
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
            prerr_string "       ";
            prerr_endline line
  )

let debug = message Debug
let info = message Info
let warn = message Warning
let error = message Error
