open Misc

module Pipeline =
struct

  type source =
    | API
    | External
    | Merge_request_event
    | Parent_pipeline
    | Push
    | Schedule
    | Other of string

  let show_source = function
    | API -> "api"
    | External -> "external"
    | Merge_request_event -> "merge_request_event"
    | Parent_pipeline -> "parent_pipeline"
    | Push -> "push"
    | Schedule -> "schedule"
    | Other x -> x

  type status =
    | Canceled
    | Canceling
    | Failed
    | Manual
    | Pending
    | Running
    | Success
    | Other of string

  let show_status = function
    | Canceled -> "canceled"
    | Canceling -> "canceling"
    | Failed -> "failed"
    | Manual -> "manual"
    | Pending -> "pending"
    | Running -> "running"
    | Success -> "success"
    | Other x -> x

  type t =
    {
      id: int;
      name: string option;
      source: source;
      status: status;
      url: string;
    }

  let decode_source (json: JSON.t) =
    match json |> JSON.as_opt |> Option.map JSON.as_string with
      | Some "api" -> API
      | Some "external" -> External
      | Some "merge_request_event" -> Merge_request_event
      | Some "parent_pipeline" -> Parent_pipeline
      | Some "push" -> Push
      | Some "schedule" -> Schedule
      | Some x -> Other x
      | None -> Other ""

  let decode_status (json: JSON.t) =
    match json |> JSON.as_opt |> Option.map JSON.as_string with
      | Some "canceled" -> Canceled
      | Some "canceling" -> Canceling
      | Some "failed" -> Failed
      | Some "manual" -> Manual
      | Some "pending" -> Pending
      | Some "running" -> Running
      | Some "success" -> Success
      | Some x -> Other x
      | None -> Other ""

  let decode_from_object_attributes (json: JSON.t) =
    {
      id = JSON.(json |-> "id" |> as_int);
      name = JSON.(json |-> "name" |> as_opt |> Option.map as_string);
      source = JSON.(json |-> "source" |> decode_source);
      status = JSON.(json |-> "status" |> decode_status);
      url = JSON.(json |-> "url" |> as_string);
    }

end

module Web_hook =
struct

  type event =
    | Pipeline of Pipeline.t
    | Other

  let get_request_token (request: HTTP.Server.request) =
    let header_name = "X-Gitlab-Token" in
    let header_lc_name = String.lowercase_ascii header_name in
    match
      List.filter' request.headers @@ fun (name, _value) ->
      String.lowercase_ascii name = header_lc_name
    with
      | [] ->
          Error (`missing_header header_name)
      | _ :: _ :: _ ->
          Error (`multiple_header header_name)
      | [ _, value ] ->
          Ok (String.trim value)

  let parse_request_body body =
    let json = JSON.parse ~origin: "request body" body in
    match JSON.(json |-> "object_kind" |> as_string) with
      | "pipeline" ->
          Pipeline
            JSON.(json |-> "object_attributes" |> Pipeline.decode_from_object_attributes)
      | _ ->
          Other

  let catch_json_errors f x =
    match f x with
      | exception JSON.Error error ->
          let error = JSON.show_error error in
          let last_line =
            match
              String.split_on_char '\n' error
              |> List.map String.trim
              |> List.filter ((<>) "")
              |> List.rev
            with
              | [] -> ""
              | last :: _ -> last
          in
          Error last_line
      | value ->
          Ok value

  let decode_body body =
    catch_json_errors parse_request_body body

end
