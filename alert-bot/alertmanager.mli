module Web_hook :
sig
  type status =
    | Resolved
    | Firing
    | Other of string

  val show_status: status -> string

  type alert =
    {
      status: status;
      generator_url: string;
      fingerprint: string;
      labels: (string * string) list;
      annotations: (string * string) list;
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

  val decode_body: string -> (body, string) result

  val get_alertname: body -> string option
  val get_description: body -> string option
end
