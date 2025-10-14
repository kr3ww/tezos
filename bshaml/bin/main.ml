open Bshaml.Base

(*

To make OCaml scripts, one may be tempted to call [ocaml] from the shebang.
This is the method that is documented in the OCaml manual.
But this method requires specifying directives to include the necessary library paths,
and directives to load those libraries (.cma).
Those paths are relative to the directory from where the script is run;
not where the script is located. Which means that those scripts can only
be run from one location.
Also, it would be annoying to have to copy-paste the common directives that
all scripts use. You can try [dune top] to see what directives dune suggests.

One may instead try to use a shebang that runs [dune exec].
But it creates other issues, and in any case, [dune exec] is very slow to initialize
in our repository. It also requires to write a [dune] file, with cooperation
from the manifest. At this point, this is no longer a script.

This is why we provide a wrapper, the bshaml executable, to use in the shebang.
This wrapper can run the script with the right library paths,
providing a set of pervasive libraries.

The wrapper could call the OCaml toplevel with the right paths as command-line arguments.
But it creates an issue: libraries requested using command-line arguments
get the wrong value of [Sys.argv]. Indeed, the toplevel receives all the arguments
that the wrapper passes to it (obviously), like all the library paths.
This is what the value of [Sys.argv] is at the time the toplevel loads the libraries.
Only after that does the toplevel transforms [Sys.argv] to only keep the actual
script arguments, and to put the script path in [Sys.argv.(0)].
In conclusion, a library like Clap would have to be explicitly re-initialized
by the script, with [Clap.init]. Annoying.

This is why the wrapper calls the OCaml compiler to produce an executable instead.
But this in turn creates another problem: the OCaml compiler, contrary to the
OCaml toplevel, fails on the shebang. So the wrapper has to remove the shebang.
Also, the compiler produces multiple intermediary files (.cmo, .cmi) in addition
to the executable, which all have to be cleaned up. Still, this is doable,
and this is the solution we chose in the current implementation.

But there is yet another issue. Bshaml — both the executable and the library —
must be installed. The executable must be in the PATH for the shebang to work,
in particular. One way to install it is via [opam install opam/bshaml.opam].
But it fails because this opam file contains [rm -r vendors contrib]
and somehow those don't exist in opam's sandbox.
This can probably be fixed, after investigating more.
[dune exec tobi -- install bshaml] works fine though.
Whatever the chosen solution is, the main issue is that it makes developing
Bshaml a bit of a pain, because it needs to be installed everytime one
wants to test a change. This is fast with Tobi but it requires changes
to have been committed.

Yet another issue is merlin. Since we don't build the script with dune,
we have to write the [.merlin] file ourselves. It is not very hard
and one can just copy-paste the same exact [.merlin] file in all directories
that contain scripts. Or one can live without merlin.

*)

let run_script ml_path script_args =
  let rec find_root cwd ml_path =
    let dot_git = cwd // ".git" in
    if Sys.file_exists dot_git && Sys.is_directory dot_git then
      Some (cwd, ml_path)
    else
      let parent = Filename.dirname cwd in
      if String.length parent < String.length cwd then
        find_root parent (Filename.basename cwd // ml_path)
      else None
  in
  match find_root (Sys.getcwd ()) ml_path with
  | None ->
      error "failed to find project root" ;
      exit 1
  | Some (root, ml_path) ->
      Sys.chdir root ;
      (* Compile in a temporary directory.
         (If we called the toplevel intead, Sys.arg would be wrong in libraries.) *)
      let temp_dir = Filename.temp_dir "bshaml" "" in
      let base = Filename.basename ml_path |> Filename.remove_extension in
      let temp_ml_path = temp_dir // (base ^ ".ml") in
      let temp_cmo_path = temp_dir // (base ^ ".cmo") in
      let temp_cmi_path = temp_dir // (base ^ ".cmi") in
      let temp_exe_path = temp_dir // (base ^ ".exe") in
      let remove_temp_dir () =
        let remove_with remove path =
          if Sys.file_exists path then
            try remove path
            with Sys_error message ->
              warning "failed to remove temporary file: %s" message
        in
        let rm = remove_with Sys.remove in
        let rmdir = remove_with Sys.rmdir in
        rm temp_ml_path ;
        rm temp_cmo_path ;
        rm temp_cmi_path ;
        rm temp_exe_path ;
        rmdir temp_dir
      in
      Fun.protect ~finally:remove_temp_dir @@ fun () ->
      (* First we need to remove the shebang, because the OCaml compiler,
         contrary to the OCaml toplevel, does not ignore it and fails instead. *)
      let code =
        (* TODO: parse the file ourselves instead of using tail,
           and check that the first line is indeed a shebang *)
        Sys.command
        @@ Filename.quote_command "tail" ["-n"; "+2"; ml_path]
        ^ " > "
        ^ Filename.quote temp_ml_path
      in
      if code <> 0 then (
        error "failed to remove shebang" ;
        exit code) ;
      let code =
        Sys.command
        @@ Filename.quote_command "ocamlc"
        @@ List.flatten
             [
               ["-I"; "+unix"];
               ["-I"; "_opam/lib/clap"];
               ["-I"; "_opam/lib/bshaml"];
               ["unix.cma"; "clap.cma"; "bshaml.cma"];
               ["-open"; "Bshaml"];
               ["-open"; "Bshaml.Base"];
               [temp_ml_path];
               ["-o"; temp_exe_path];
             ]
      in
      if code <> 0 then (
        error "compilation failed" ;
        exit code) ;
      (* Run. *)
      exit @@ Sys.command @@ Filename.quote_command temp_exe_path script_args

let usage () =
  let line = prerr_endline in
  line "Usage: bshaml <PATH>" ;
  line "" ;
  line "Runs the script at <PATH>, which should be an .ml file." ;
  line "In practice you should use the following shebang in your script:" ;
  line "" ;
  line "#!/usr/bin/env bshaml" ;
  line "" ;
  line "Then give your script execution rights and execute it directly." ;
  ()

let () =
  if Array.length Sys.argv < 2 then (
    usage () ;
    exit 0)
  else
    let script = Sys.argv.(1) in
    if not (Filename.check_suffix script ".ml") then (
      error "expected .ml extension in: %s" script ;
      exit 1) ;
    let script_args =
      Array.sub Sys.argv 2 (Array.length Sys.argv - 2) |> Array.to_list
    in
    run_script script script_args
