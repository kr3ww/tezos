open Misc

module Alert_ID: ID

type metadata =
  {
    timestamp: Time.stamp;
    triggered_by: Slack.User_ID.t;
  }

module Outgoing_alert:
sig
  type t
  val timestamp: t -> Time.stamp
  val sender: t -> string
  val text: t -> string
  val messages: t -> Slack.Message_ID.t list
  val assignees: t -> (Slack.User_ID.t * metadata) list
  val last_assignee: t -> Slack.User_ID.t option
  val fixed_by: t -> (Slack.User_ID.t * metadata) list
end

type alert_config =
  {
    send_to: Slack.Recipient.t list;
    cooldown: Time.seconds;
  }

val save: unit -> [> `ok | `failed of string ]
val load: unit -> [> `ok | `failed of string ]

val get_configured_alerts: unit -> (Alert_ID.t * alert_config) list

val configure_alert: Alert_ID.t -> alert_config -> unit

val get_last_outgoing_alert: Alert_ID.t -> Outgoing_alert.t option

val get_all_last_outgoing_alerts: unit -> (Alert_ID.t * Outgoing_alert.t) list

val get_silenced_until: Alert_ID.t -> Time.stamp option

val alert: Alert_ID.t -> sender: string -> text: string ->
  [> `no_such_alert
  | `alert_is_disabled
  | `rate_limited of Slack.Message_ID.t list
  | `send_to of Outgoing_alert.t * Slack.Recipient.t list ]

val add_message: Alert_ID.t -> Slack.Message_ID.t -> [> `no_such_alert | `ok ]

val add_assignee: Alert_ID.t -> triggered_by: Slack.User_ID.t -> assignee: Slack.User_ID.t ->
  [> `already_assigned | `no_such_alert | `ok ]

val mark_as_fixed: Alert_ID.t -> triggered_by: Slack.User_ID.t -> fixed_by: Slack.User_ID.t ->
  [> `already_fixed | `no_such_alert | `ok ]

val set_username: Slack.User_ID.t -> string -> unit

(* val get_username: Slack.User_ID.t -> string option *)
