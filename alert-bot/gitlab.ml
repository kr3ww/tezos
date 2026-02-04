open Misc

module Project =
struct

  type t =
    {
      id: int;
      name: string;
      web_url: string;
      namespace: string;
      path_with_namespace: string;
      default_branch: string;
    }

  let decode (json: JSON.t) =
    {
      id = JSON.(json |-> "id" |> as_int);
      name = JSON.(json |-> "name" |> as_string);
      web_url = JSON.(json |-> "web_url" |> as_string);
      namespace = JSON.(json |-> "namespace" |> as_string);
      path_with_namespace = JSON.(json |-> "path_with_namespace" |> as_string);
      default_branch = JSON.(json |-> "default_branch" |> as_string);
    }

end

module Job =
struct

  type status =
    | Canceled
    | Canceling
    | Created
    | Failed
    | Manual
    | Pending
    | Running
    | Skipped
    | Success
    | Other of string

  let show_status = function
    | Canceled -> "canceled"
    | Canceling -> "canceling"
    | Created -> "created"
    | Failed -> "failed"
    | Manual -> "manual"
    | Pending -> "pending"
    | Running -> "running"
    | Skipped -> "skipped"
    | Success -> "success"
    | Other x -> x

  type t =
    {
      id: int;
      stage: string;
      name: string;
      created_at: Time.stamp option;
      started_at: Time.stamp option;
      finished_at: Time.stamp option;
      status: status;
      manual: bool;
    }

  let decode_status (json: JSON.t) =
    match json |> JSON.as_opt |> Option.map JSON.as_string with
      | Some "canceled" -> Canceled
      | Some "canceling" -> Canceling
      | Some "created" -> Created
      | Some "failed" -> Failed
      | Some "manual" -> Manual
      | Some "pending" -> Pending
      | Some "running" -> Running
      | Some "skipped" -> Skipped
      | Some "success" -> Success
      | Some x -> Other x
      | None -> Other ""

  let decode_optional_timestamp (json: JSON.t) =
    match JSON.as_string_opt json with
      | None ->
          None
      | Some s ->
          Time.parse_stamp s

  let decode (json: JSON.t) =
    {
      id = JSON.(json |-> "id" |> as_int);
      stage = JSON.(json |-> "stage" |> as_string);
      name = JSON.(json |-> "name" |> as_string);
      created_at = JSON.(json |-> "created_at" |> decode_optional_timestamp);
      started_at = JSON.(json |-> "started_at" |> decode_optional_timestamp);
      finished_at = JSON.(json |-> "finished_at" |> decode_optional_timestamp);
      status = JSON.(json |-> "status" |> decode_status);
      manual = JSON.(json |-> "manual" |> as_bool);
    }

end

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
      project: Project.t;
      jobs: Job.t list;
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

  let decode (json: JSON.t) =
    let object_attributes = JSON.(json |-> "object_attributes") in
    {
      id = JSON.(object_attributes |-> "id" |> as_int);
      name = JSON.(object_attributes |-> "name" |> as_opt |> Option.map as_string);
      source = JSON.(object_attributes |-> "source" |> decode_source);
      status = JSON.(object_attributes |-> "status" |> decode_status);
      url = JSON.(object_attributes |-> "url" |> as_string);
      project = JSON.(json |-> "project" |> Project.decode);
      jobs = JSON.(json |-> "builds" |> as_list |> List.map Job.decode);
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
          Pipeline (Pipeline.decode json)
      | _ ->
          Other

  let catch_json_errors f x =
    match f x with
      | exception JSON.Error error ->
          Error (show_json_error error)
      | value ->
          Ok value

  let decode_body body =
    catch_json_errors parse_request_body body

end
