(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

let (//) = Filename.concat
let sf = Printf.sprintf
let echo x = Printf.ksprintf print_endline x
let (let*) = Lwt.bind
let return = Lwt.return
let map l f = List.map f l
let iter l f = List.iter f l
let filter l f = List.filter f l

module Limiter =
struct

  let max_active = 4

  type t =
    {
      mutable active: int;
      pending: unit Lwt.u Queue.t;
    }

  let state =
    {
      active = 0;
      pending = Queue.create ();
    }

  let lock () =
    if state.active < max_active then (
      state.active <- state.active + 1;
      return ()
    )
    else
      let promise, resolver = Lwt.wait () in
      Queue.add resolver state.pending;
      promise

  let release () =
    match Queue.take_opt state.pending with
      | None ->
          state.active <- state.active - 1
      | Some pending ->
          Lwt.wakeup_later pending ()

end

module GitLab =
struct

  let get ~token ~project url =
    let* () = Limiter.lock () in
    let url_string =
      "https://gitlab.com/api/v4/projects/" ^ Uri.pct_encode project ^ "/" ^ url
    in
    let url = Uri.of_string url_string in
    echo "%s" url_string;
    let headers = Option.map (Cohttp.Header.(add (init ()) "PRIVATE-TOKEN")) token in
    let* (response, response_body) = Cohttp_lwt_unix.Client.call ?headers `GET url in
    let* response_body = Cohttp_lwt.Body.to_string response_body in
    Limiter.release ();
    match response.status with
      | #Cohttp.Code.success_status ->
          return (JSON.parse ~origin: "gitlab_response" response_body)
      | status ->
          failwith @@ sf "GitLab responded with %s - %s"
            (Cohttp.Code.string_of_status status)
            response_body

  type user =
    {
      username: string;
    }

  let as_user json =
    JSON.(json |-> "username" |> as_string |> fun username -> { username })

  type status = Opened | Closed | Merged

  let as_status json =
    match JSON.as_string json with
      | "opened" -> Opened
      | "closed" -> Closed
      | "merged" -> Merged
      | s -> failwith @@ sf "Unknown status: %s" s

  type merge_request =
    {
      iid: int;
      web_url: string;
      title: string;
      milestone: string option;
      labels: string list;
      author: user;
      assignees: user list;
      reviewers: user list;
      status: status;
      approvals: user list;
      dependencies: merge_request list;
    }

  let as_merge_request json =
    {
      iid = JSON.(json |-> "iid" |> as_int);
      web_url = JSON.(json |-> "web_url" |> as_string);
      title = JSON.(json |-> "title" |> as_string);
      milestone = JSON.(json |-> "milestone" |-> "title" |> as_string_opt);
      labels = JSON.(json |-> "labels" |> as_list |> List.map as_string);
      author = JSON.(json |-> "author" |> as_user);
      assignees = JSON.(json |-> "assignees" |> as_list |> List.map as_user);
      reviewers = JSON.(json |-> "reviewers" |> as_list |> List.map as_user);
      status = JSON.(json |-> "state" |> as_status);
      approvals = []; (* to be filled by a different API call *)
      dependencies = []; (* to be filled by a different API call *)
    }

  let get_approvals ~token ~project ~merge_request_id =
    Lwt.catch
      (
        fun () ->
          let* json =
            get ~token ~project (sf "merge_requests/%d/approvals" merge_request_id)
          in
          JSON.(
            json |-> "approved_by" |> as_list |> List.map @@ fun json ->
            json |-> "user" |> as_user
          )
          |> return
      )
      (
        function
          | Failure message ->
              echo "Warning: failed to retrieve approvals for !%d: %s"
                merge_request_id message;
              return []
          | exn ->
              raise exn
      )

  let get_dependencies ~token ~project ~merge_request_id =
    Lwt.catch
      (
        fun () ->
          let* json = get ~token ~project (sf "merge_requests/%d/blocks" merge_request_id) in
          JSON.(
            json
            |> as_list
            |> List.map (fun item -> item |-> "blocking_merge_request" |> as_merge_request)
          )
          |> return
      )
      (
        function
          | Failure message ->
              echo "Warning: failed to retrieve dependencies for !%d: %s"
                merge_request_id message;
              return []
          | exn ->
              raise exn
      )

  let get_opened_merge_requests_by_author ~token ~project ~author =
    let* json =
      get ~token ~project (sf "merge_requests?author_username=%s&state=opened" author)
    in
    let mrs = JSON.as_list json |> List.map as_merge_request in
    Fun.flip Lwt_list.map_p mrs @@ fun mr ->
    let* approvals = get_approvals ~token ~project ~merge_request_id: mr.iid in
    let* dependencies = get_dependencies ~token ~project ~merge_request_id: mr.iid in
    return { mr with approvals; dependencies }

end

module HTML =
struct

  type node =
    | Text of string
    | Node of {
        tag: string;
        parameters: (string * string) list;
        contents: node list;
      }
    | E
    | L of node list

  let int i = Text (string_of_int i)
  let text s = Text s

  let param name value other_params =
    match value with
      | None ->
          other_params
      | Some value ->
          (name, value) :: other_params

  let node tag ?(p = []) ?c contents =
    let p = param "class" c p in
    Node { tag; parameters = p; contents }

  let html = node "html"
  let head = node "head"
  let title = node "title"
  let link = node "link"
  let body = node "body"
  let h1 = node "h1"
  let h2 = node "h2"
  let h3 = node "h3"
  let div = node "div"
  let span = node "span"
  let table = node "table"
  let tr = node "tr"
  let th = node "th"
  let td = node "td"
  let ul = node "ul"
  let ol = node "ol"
  let li = node "li"
  let a ?href ?(p = []) = node ~p: (param "href" href p) "a"

  let concat ?(sep = E) = function
    | [] ->
        E
    | [ head ] ->
        head
    | head :: tail ->
        L (head :: (map tail (fun item -> L [ sep; item ])))

  let _ =
    (* Prevent warning 32 and 37 *)
    ignore (h3, div, span, ul, ol, li)

  let output_with_entities ch s =
    for i = 0 to String.length s - 1 do
      match s.[i] with
        | '"' -> output_string ch "&quot;"
        | '<' -> output_string ch "&lt;"
        | '>' -> output_string ch "&gt;"
        | c -> output_char ch c
    done

  let rec output ch = function
    | Text t ->
        output_with_entities ch t
    | Node { tag; parameters; contents } ->
        output_char ch '<';
        output_string ch tag;
        (
          iter parameters @@ fun (name, value) ->
          output_char ch ' ';
          output_string ch name;
          output_string ch "=\"";
          output_with_entities ch value;
          output_char ch '"'
        );
        (
          match contents with
            | [] ->
                output_string ch "/>"
            | _ :: _ ->
                output_char ch '>';
                iter contents (output ch);
                output_string ch "</";
                output_string ch tag;
                output_char ch '>'
        )
    | E ->
        ()
    | L l ->
        iter l (output ch)

end

let () =
  let output_file =
    Clap.default_string
      ~long: "output"
      ~short: 'o'
      "triage.html"
  in
  let project =
    Clap.default_string
      ~long: "project"
      ~placeholder: "NAME"
      "tezos/tezos"
  in
  let authors =
    Clap.list_string
      ~placeholder: "USERNAME"
      ()
  in
  Clap.close ();

  let authors =
    match authors with
      | _ :: _ ->
          authors
      | [] ->
          [
            "Killian-Delarue";
            "abate";
            "neo.nl";
            "onurb";
            "romain.nl";
          ]
  in

  let first_name u =
    match u.GitLab.username with
      | "Killian-Delarue" -> "Killian"
      | "abate" -> "Pietro"
      | "neo.nl" -> "Nohmane"
      | "onurb" -> "Bruno"
      | "romain.nl" -> "Romain"
      | u -> u
  in

  let merge_requests =
    List.flatten @@ Lwt_main.run @@
    Fun.flip Lwt_list.map_p authors @@ fun author ->
    GitLab.get_opened_merge_requests_by_author ~token: None ~project ~author
  in

  let project_root =
    let cwd = Sys.getcwd () in
    match Sys.getenv_opt "DUNE_SOURCEROOT" with
      | Some x ->
          if Filename.is_relative x then
            cwd // x
          else
            x
      | None ->
          let rec find path =
            if Sys.file_exists (path // ".git") then
              Some path
            else
              let parent = Filename.dirname path in
              if String.length parent < String.length path then
                find parent
              else
                None
          in
          match find cwd with
            | Some x ->
                x
            | None ->
                cwd
  in
  let css_path = project_root // "scripts/triage/style.css" in

  let html =
    let open HTML in
    let merge_request_table mrs =
      table [
        tr [
          th [ text "Author" ];
          th [ text "ID" ];
          th [ text "Title" ];
          th [ text "Approvals" ];
          th [ text "Dependencies" ];
        ];
        L (
          map mrs @@ fun (mr: GitLab.merge_request) ->
          tr [
            td [ text (first_name mr.author) ];
            td [ a ~href: mr.web_url [ text "!"; int mr.iid ] ];
            td [ a ~href: mr.web_url [ text mr.title ] ];
            td [ text (String.concat ", " (map mr.approvals first_name)) ];
            td [
              concat ~sep: (text ", ") @@ map mr.dependencies @@ fun mr ->
              a ~href: mr.web_url [ text "!"; int mr.iid ]
            ];
          ]
        );
      ]
    in
    html [
      head [
        title [ text "Triage" ];
        link ~p: [ "rel", "stylesheet"; "type", "text/css"; "href", css_path ] [];
      ];
      body [
        h1 [ text "Triage" ];
        h2 [ text "Priority: Critical (P0)" ];
        merge_request_table (
          filter merge_requests @@ fun mr ->
          List.mem "priority::critical" mr.labels
        );
        h2 [ text "Priority: High (P1)" ];
        merge_request_table (
          filter merge_requests @@ fun mr ->
          List.mem "priority::high" mr.labels
        );
        h2 [ text "Priority: Medium (P2)" ];
        merge_request_table (
          filter merge_requests @@ fun mr ->
          List.mem "priority::medium" mr.labels
        );
        h2 [ text "Priority: Low (P3)" ];
        merge_request_table (
          filter merge_requests @@ fun mr ->
          List.mem "priority::low" mr.labels
        );
        h2 [ text "Priority: None" ];
        merge_request_table (
          filter merge_requests @@ fun mr ->
          not (List.mem "priority::critical" mr.labels) &&
          not (List.mem "priority::high" mr.labels) &&
          not (List.mem "priority::medium" mr.labels) &&
          not (List.mem "priority::low" mr.labels)
        );
      ];
    ]
  in

  let ch = open_out output_file in
  (
    Fun.protect ~finally: (fun () -> close_out ch) @@ fun () ->
    HTML.output ch html
  );

  let code = Sys.command (Filename.quote_command "xdg-open" [ output_file ]) in
  if code <> 0 then (
    echo "xdg-open returned error code %d" code;
    echo "You can open the file manually: %s" output_file;
    exit 1;
  );
  echo "Opened in your browser: %s" output_file
