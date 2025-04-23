let sf = Printf.sprintf
let (let*) = Result.bind
let echo x = Printf.ksprintf print_endline x
let echo_e x = Printf.ksprintf prerr_endline x

let list_map_r l f =
  let rec loop acc = function
    | [] ->
        Ok (List.rev acc)
    | head :: tail ->
        let* head = f head in
        loop (head :: acc) tail
  in
  loop [] l

(* Shared memory is divided proportional to the number of processes that share it. *)
(* https://stackoverflow.com/questions/131303/how-can-i-measure-the-actual-memory-usage-of-an-application-or-process *)
let get_memory pid =
  try
    let ch = open_in ("/proc/" ^ string_of_int pid ^ "/smaps") in
    Fun.protect ~finally: (fun () -> close_in ch) @@ fun () ->
    let rec sum_pss acc =
      match input_line ch with
        | exception End_of_file ->
            acc
        | line ->
            let parse_error () = failwith (Printf.sprintf "failed to parse %S" line) in
            let line = String.trim line in
            let value =
              if not (String.starts_with ~prefix: "Pss:" line) then
                0
              else if not (String.ends_with ~suffix: "kB" line) then
                parse_error ()
              else
                let value =
                  String.sub line
                    (String.length "Pss:")
                    (String.length line - String.length "Pss:" - String.length "kB")
                  |> String.trim
                in
                match int_of_string_opt value with
                  | None ->
                      parse_error ()
                  | Some value ->
                      value
            in
            sum_pss (acc + value)
    in
    Ok (sum_pss 0)
  with Sys_error message | Failure message ->
    Error message

type process_info =
  {
    pid: int;
    command: string;
    memory_kb: int;
    children: process_info list;
  }

let rec input_lines ?(acc = []) ch =
  match input_line ch with
    | exception End_of_file ->
        List.rev acc
    | line ->
        input_lines ~acc: (line :: acc) ch

let get_children pid =
  try
    (* I think a task is the same as a thread. *)
    let task_path = "/proc/" ^ string_of_int pid ^ "/task" in
    let parse_tid line =
      match int_of_string_opt (String.trim line) with
        | None ->
            failwith (sf "failed to parse %S from %s as a TID" line task_path)
        | Some pid ->
            pid
    in
    let task_ids = Sys.readdir task_path |> Array.to_list |> List.map parse_tid in
    let get_task_children tid =
      let task_children_path = task_path ^ "/" ^ string_of_int tid ^ "/children" in
      let ch = open_in task_children_path in
      Fun.protect ~finally: (fun () -> close_in ch) @@ fun () ->
      let parse_pid line =
        match int_of_string_opt line with
          | None ->
              failwith (sf "failed to parse %S from %s as a PID" line task_children_path)
          | Some pid ->
              pid
      in
      input_lines ch
      |> List.map (String.split_on_char ' ')
      |> List.flatten
      |> List.map String.trim
      |> List.filter ((<>) "")
      |> List.map parse_pid
    in
    Ok (List.flatten (List.map get_task_children task_ids))
  with Sys_error message | Failure message ->
    Error message

let get_command pid =
  let path = "/proc/" ^ string_of_int pid ^ "/comm" in
  try
    let ch = open_in path in
    Fun.protect ~finally: (fun () -> close_in ch) @@ fun () ->
    Ok (input_line ch)
  with Sys_error message ->
    Error message

let rec get_process_info ~recursively pid =
  let* command = get_command pid in
  let* memory_kb = get_memory pid in
  let* children =
    if recursively then
      let* children = get_children pid in
      list_map_r children (get_process_info ~recursively)
    else
      Ok []
  in
  Ok {
    pid;
    command;
    memory_kb;
    children;
  }

let output_process_info ~verbose info =
  if verbose then (
    let rec loop level info =
      let indent = String.make (level * 2) ' ' in
      echo "%s[%d] %d kB (%s)" indent info.pid info.memory_kb info.command;
      List.iter (loop (level + 1)) info.children
    in
    loop 0 info
  );
  let rec total acc info =
    List.fold_left total (acc + info.memory_kb) info.children
  in
  echo "Total: %d kB" (total 0 info)

let with_openfile path flags f =
  match Unix.openfile path flags 0o600 with
    | exception Unix.Unix_error (code, _, _) ->
        Error (Unix.error_message code)
    | file ->
        Fun.protect ~finally: (fun () -> Unix.close file) @@ fun () ->
        f file

let watch_child ~recursively ~verbose ~frequency pid =
  let rec loop () =
    match Unix.waitpid [ WNOHANG ] pid with
      | exception Unix.Unix_error (code, _, _) ->
          Error (Unix.error_message code)
      | pid', status ->
          if pid' = pid then
            match status with
              | WEXITED n ->
                  if verbose then echo "Process exited with code %d" n;
                  Ok ()
              | WSIGNALED _ ->
                  if verbose then echo "Process was killed by signal";
                  Ok ()
              | WSTOPPED _ ->
                  if verbose then echo "Process was stopped by signal";
                  Ok ()
          else (
            (
              match get_process_info ~recursively pid with
                | Error message ->
                    echo_e "Failed to get process info: %s" message
                | Ok info ->
                    output_process_info ~verbose info
            );
            Unix.sleepf (1. /. frequency);
            loop ()
          )
  in
  loop ()

let watch_pid ~recursively ~verbose ~frequency pid =
  let rec loop () =
    (
      match get_process_info ~recursively pid with
        | Error message ->
            echo_e "Failed to get process info: %s" message
        | Ok info ->
            output_process_info ~verbose info
    );
    Unix.sleepf (1. /. frequency);
    loop ()
  in
  loop ()

let run_and_watch ~recursively ~verbose ~frequency
    ~stdout_path ~stderr_path executable arguments =
  with_openfile stdout_path [ O_WRONLY ] @@ fun process_stdout ->
  with_openfile stderr_path [ O_WRONLY ] @@ fun process_stderr ->
  let argv = Array.of_list (executable :: arguments) in
  match Unix.create_process executable argv Unix.stdin process_stdout process_stderr with
    | exception Unix.Unix_error (code, _, _) ->
        Error (Unix.error_message code)
    | pid ->
        watch_child ~recursively ~verbose ~frequency pid

let () =
  Clap.description "Measure a process memory usage.";
  let verbose =
    Clap.flag
      ~set_long: "verbose"
      ~set_short: 'v'
      ~description: "Output more information, such as information about child processes."
      false
  in
  let recursively =
    Clap.flag
      ~set_long: "recursively"
      ~set_short: 'r'
      ~description:
        "Measure memory usage of child processes as well, recursively, to output the total."
      false
  in
  let frequency =
    Clap.default_float
      ~long: "frequency"
      ~short: 'f'
      ~description: "How many times to measure per second, if not measuring only once."
      10.
  in
  let command =
    Clap.subcommand [
      (
        Clap.case "get"
          ~description: "Measure memory usage of a process that is already running."
        @@ fun () ->
        let watch =
          Clap.flag
            ~set_long: "watch"
            ~set_short: 'w'
            ~description: "Repeat the measurement forever."
            false
        in
        let pid =
          Clap.mandatory_int
            ~placeholder: "PID"
            ~description: "PID of the process to measure."
            ()
        in
        `get (pid, watch)
      );
      (
        Clap.case "run"
          ~description: "Run a program and measure its memory usage until it exists."
        @@ fun () ->
        let stdout_path =
          Clap.default_string
            ~long: "redirect-process-stdout-to"
            ~short: 'O'
            ~placeholder: "PATH"
            ~description: "Redirect the standard output channel of the process to PATH."
            "/dev/null"
        in
        let stderr_path =
          Clap.default_string
            ~long: "redirect-process-stderr-to"
            ~short: 'E'
            ~placeholder: "PATH"
            ~description: "Redirect the standard error channel of the process to PATH."
            "/dev/null"
        in
        let executable =
          Clap.mandatory_string
            ~placeholder: "EXECUTABLE"
            ~description: "Name of the executable to run."
            ()
        in
        let arguments =
          Clap.list_string
            ~placeholder: "ARGUMENTS"
            ~description: "Arguments to pass to EXECUTABLE."
            ()
        in
        `run (executable, arguments, stdout_path, stderr_path)
      );
    ]
  in
  Clap.close ();

  let result =
    match command with
      | `get (pid, watch) ->
          if watch then
            watch_pid ~recursively ~verbose ~frequency pid
          else
            let* info = get_process_info ~recursively pid in
            output_process_info ~verbose info;
            Ok ()
      | `run (executable, arguments, stdout_path, stderr_path) ->
          run_and_watch ~recursively ~verbose ~frequency
            ~stdout_path ~stderr_path executable arguments
  in
  match result with
    | Ok () ->
        ()
    | Error message ->
        echo_e "Error: %s" message
