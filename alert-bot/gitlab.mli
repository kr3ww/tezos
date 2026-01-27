module Pipeline:
sig

  type source =
    | API
    | External
    | Merge_request_event
    | Parent_pipeline
    | Push
    | Schedule
    | Other of string

  val show_source: source -> string

  type status =
    | Canceled
    | Canceling
    | Failed
    | Manual
    | Pending
    | Running
    | Success
    | Other of string

  val show_status: status -> string

  type t =
    {
      id: int;
      name: string option;
      source: source;
      status: status;
      url: string;
    }

end

module Web_hook:
sig
  type event =
    | Pipeline of Pipeline.t
    | Other

  val get_request_token: HTTP.Server.request ->
    (string, [> `missing_header of string | `multiple_header of string ]) result

  val decode_body: string -> (event, string) result
end
