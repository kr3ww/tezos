open Misc

module Web_hook =
struct

  type status =
    | Resolved
    | Firing
    | Other of string

  let show_status = function
    | Resolved -> "resolved"
    | Firing -> "firing"
    | Other x -> x

  let decode_status (json: JSON.t) =
    match JSON.as_string json with
      | "resolved" -> Resolved
      | "firing" -> Firing
      | x -> Other x

  type alert =
    {
      status: status;
      generator_url: string;
      fingerprint: string;
      labels: (string * string) list;
      annotations: (string * string) list;
    }

  let decode_labels (json: JSON.t) =
    json |> JSON.as_object |> List.map (fun (k, v) -> k, JSON.as_string v)

  let decode_alert (json: JSON.t) =
    {
      status = JSON.(json |-> "status" |> decode_status);
      generator_url = JSON.(json |-> "generatorURL" |> as_string);
      fingerprint = JSON.(json |-> "fingerprint" |> as_string);
      labels = JSON.(json |-> "labels" |> decode_labels);
      annotations = JSON.(json |-> "annotations" |> decode_labels);
    }

  type body =
    {
      group_key: string;
      truncated_alerts: int;
      status: status;
      receiver: string;
      external_url: string;
      alerts: alert list;
      group_labels: (string * string) list;
      common_labels: (string * string) list;
      common_annotations: (string * string) list;
    }

  let parse_request_body body =
    let json = JSON.parse ~origin: "request body" body in
    {
      group_key = JSON.(json |-> "groupKey" |> as_string);
      truncated_alerts = JSON.(json |-> "truncatedAlerts" |> as_int);
      status = JSON.(json |-> "status" |> decode_status);
      receiver = JSON.(json |-> "receiver" |> as_string);
      external_url = JSON.(json |-> "externalURL" |> as_string);
      alerts = JSON.(json |-> "alerts" |> as_list |> List.map decode_alert);
      group_labels = JSON.(json |-> "groupLabels" |> decode_labels);
      common_labels = JSON.(json |-> "commonLabels" |> decode_labels);
      common_annotations = JSON.(json |-> "commonAnnotations" |> decode_labels);
    }

  let catch_json_errors f x =
    match f x with
      | exception JSON.Error error ->
          Error (show_json_error error)
      | value ->
          Ok value

  let decode_body body =
    catch_json_errors parse_request_body body

  let get_alertname body =
    match List.assoc_opt "alertname" body.group_labels with
      | Some _ as x ->
          x
      | None ->
          List.assoc_opt "alertname" body.common_labels

  let get_description body =
    match List.assoc_opt "description" body.common_annotations with
      | Some _ as x ->
          x
      | None ->
          List.find_map' body.alerts @@ fun alert ->
          List.assoc_opt "description" alert.annotations

end
