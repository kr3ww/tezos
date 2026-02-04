module Project:
sig

  type t =
    {
      id: int;
      name: string;
      web_url: string;
      namespace: string;
      path_with_namespace: string;
      default_branch: string;
    }

end

module Job:
sig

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

  val show_status: status -> string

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

end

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
      project: Project.t;
      jobs: Job.t list;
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
