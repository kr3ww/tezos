open Misc

module API_token:
sig
  type t

  (** Convert an API token to a string.

      Be careful not to display it to the wrong person,
      or to the right person but in an insecure fashion. *)
  val show: t -> string

  val parse: string -> t
end

module Alert_ID: ID

type metadata =
  {
    timestamp: Time.stamp;
    user: Slack.User_ID.t;
  }

type via = Slack | GitLab | Alertmanager | API

module Recommendation:
sig
  type t
  val timestamp: t -> Time.stamp
  val recommender: t -> Slack.User_ID.t
  val recommendee: t -> Slack.User_ID.t
  val message_id: t -> Slack.Message_ID.t
end

module Outgoing_alert:
sig
  type t
  val timestamp: t -> Time.stamp
  val sender: t -> Slack.User_ID.t
  val via: t -> via
  val text: t -> Message.t
  val messages: t -> Slack.Message_ID.t list
  val recommendations: t -> Recommendation.t list
  val assignees: t -> (Slack.User_ID.t * metadata) list
  val last_assignee: t -> Slack.User_ID.t option
  val fixed_by: t -> (Slack.User_ID.t * metadata) list
  val is_fixed: t -> bool
end

type alert_config =
  {
    send_to: Slack.Recipient.Set.t;
    cooldown: Time.seconds;
  }

val save: unit -> [> `ok | `failed of string ]
val load: unit -> [> `ok | `file_not_found of string | `failed of string ]

val generate_api_token: Slack.User_ID.t -> API_token.t option

val delete_api_token: API_token.t -> unit

val get_api_token_user: API_token.t -> Slack.User_ID.t option

val get_user_api_tokens: Slack.User_ID.t -> API_token.t list

val configure_alert: Alert_ID.t -> alert_config -> unit

val delete_alert: Alert_ID.t -> unit

val is_alert_configured: Alert_ID.t -> bool

val get_alert_configuration: Alert_ID.t -> alert_config option

val get_configured_alerts: unit -> (Alert_ID.t * alert_config) list

val get_last_outgoing_alert: Alert_ID.t -> Outgoing_alert.t option

val get_all_last_outgoing_alerts: unit -> (Alert_ID.t * Outgoing_alert.t) list

val get_silenced_until: Alert_ID.t -> Time.stamp option

type filter =
  | Alert_ID_matches_glob of string
  | Has_recipient of Slack.Recipient.t
  | Silenced
  | Fixed
  | Fixed_by of Slack.User_ID.t
  | Assigned
  | Assigned_to of Slack.User_ID.t
  | True
  | False
  | Not of filter
  | And of filter * filter
  | Or of filter * filter

val get_alerts: ?filter: filter -> limit: int -> unit ->
  (Alert_ID.t * alert_config * Outgoing_alert.t option) list * bool

val get_outgoing_alerts: ?filter: filter -> limit: int -> unit ->
  (Alert_ID.t * alert_config * Outgoing_alert.t) list * bool

val alert: Alert_ID.t -> sender: Slack.User_ID.t -> via: via -> text: Message.t ->
  [> `no_such_alert
  | `alert_is_disabled
  | `rate_limited of Slack.Message_ID.t list
  | `send_to of Outgoing_alert.t option * Outgoing_alert.t * Slack.Recipient.t list ]

val add_message: Alert_ID.t -> Slack.Message_ID.t -> [> `no_such_alert | `ok ]

val add_assignee: Alert_ID.t -> triggered_by: Slack.User_ID.t -> assignee: Slack.User_ID.t ->
  [> `already_fixed
  | `already_assigned
  | `no_such_alert
  | `ok_self
  | `ok_recommend of Outgoing_alert.t ]

val add_recommendation:
  Alert_ID.t ->
  recommender: Slack.User_ID.t ->
  recommendee: Slack.User_ID.t ->
  Slack.Message_ID.t -> [> `no_such_alert | `ok ]

val mark_as_fixed: Alert_ID.t -> triggered_by: Slack.User_ID.t -> fixed_by: Slack.User_ID.t ->
  [> `already_fixed | `no_such_alert | `ok ]

val set_username: Slack.User_ID.t -> string -> unit
