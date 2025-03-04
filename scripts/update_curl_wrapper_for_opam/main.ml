open Misc

let rex ?opts r = (r, Re.compile (Re.Perl.re ?opts r))

let ( =~ ) s (_, r) = Re.execp r s

let opam_repository =
  Clap.mandatory_string
    ~placeholder:"OPAM_REPOSITORY"
    ~description:"Path to a clone of ocaml/opam-repository."
    ()

let () = Clap.close ()

let get_package_url name version =
  let filename =
    opam_repository // "packages" // name // (name ^ "." ^ version) // "opam"
  in
  let* items =
    try Ok (OpamParser.FullPos.file filename).file_contents with
    | OpamLexer.Error msg -> fail "failed to parse %s: %s" filename msg
    | Parsing.Parse_error -> fail "failed to parse %s" filename
  in
  let url = ref None in
  ( Fun.flip List.iter items @@ fun item ->
    match item.pelem with
    | Section {section_kind = {pelem = "url"; _}; section_items; _} -> (
        Fun.flip List.iter section_items.pelem @@ fun item ->
        match item.pelem with
        | Variable ({pelem = "src"; _}, {pelem = String src; _}) ->
            url := Some src
        | _ -> ())
    | _ -> () ) ;
  Ok !url

let main =
  let* root =
    let rec find path =
      if Sys.file_exists (path // ".git") then Ok path
      else
        let parent = Filename.dirname path in
        if String.length parent < String.length path then find parent
        else fail "failed to find .git directory"
    in
    find (Sys.getcwd ())
  in
  let* {Opam.depends; _} =
    Opam.parse_file (root // "opam/virtual/octez-deps.opam.locked")
  in
  let depends =
    Fun.flip List.filter_map depends @@ fun {name; condition} ->
    match condition with
    | Comparison (EQ, Version_value version) -> Some (name, version)
    | _ ->
        prerr_endline ("Ignoring " ^ name) ;
        None
  in
  let* depends =
    list_map_r depends @@ fun (name, version) ->
    let* url = get_package_url name version in
    match url with None -> Ok [] | Some url -> Ok [(name, version, url)]
  in
  let depends = List.flatten depends in
  let erratique_ch = rex "erratique.ch" in
  Printf.printf "case \"$ORIGINAL_URL\" in\n" ;
  let* () =
    list_iter_r depends @@ fun (name, version, url) ->
    if not (url =~ erratique_ch) then unit
    else if String.contains url '\'' then fail "URL contains a quote: %S" url
    else
      let new_url =
        Printf.sprintf
          "https://github.com/dbuenzli/%s/archive/refs/tags/v%s.tar.gz"
          name
          version
      in
      if String.contains new_url '\'' then
        fail "New URL would contain a quote: %S" new_url
      else
        let code =
          Sys.command
            (Printf.sprintf
               "curl --head --fail --silent '%s' > /dev/null"
               new_url)
        in
        if code <> 0 then (
          Printf.eprintf "curl failed on %S, ignoring\n%!" new_url ;
          unit)
        else (
          Printf.printf "  '%s')\n    URL='%s'\n    ;;\n%!" url new_url ;
          unit)
  in
  Printf.printf "  *)\n    URL=\"$ORIGINAL_URL\"\nesac\n%!";
  unit

let () =
  match main with
  | Ok () -> ()
  | Error {message; _} ->
      prerr_endline ("Error: " ^ String.concat ": " message) ;
      exit 1
