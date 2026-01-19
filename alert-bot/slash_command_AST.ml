open Misc

type user =
  | User_ID of Slack.User_ID.t
  | Me

type channel =
  | Channel_ID of Slack.Channel_ID.t
  | Here

type recipient =
  | User of user
  | Channel of channel

type filter =
  | Has_alert_ID of State.Alert_ID.t
  | Has_recipient of recipient
  | Silenced
  | Fixed
  | Fixed_by of user
  | Assigned
  | Assigned_to of user
  | True
  | False
  | Not of filter
  | And of filter * filter
  | Or of filter * filter

type t =
  (* Errors *)
  | Invalid_command_name of string
  | Invalid_alert_id of string
  | Missing_time_unit
  | Invalid_time_unit of string
  | Invalid_number of string
  | Invalid_recipient of string
  | Invalid_filter
  | Too_many_arguments
  | Not_enough_arguments
  (* Help *)
  | Help
  | Help_create
  | Help_set_cooldown
  | Help_subscribe
  | Help_unsubscribe
  | Help_emit
  | Help_list
  (* Actual commands *)
  | Create of State.Alert_ID.t
  | Set_cooldown of State.Alert_ID.t * Time.seconds
  | Subscribe of State.Alert_ID.t * recipient list
  | Unsubscribe of State.Alert_ID.t * recipient list
  | Emit of State.Alert_ID.t * string
  | List of filter

let show_user = function
  | User_ID user_id -> Slack.User_ID.encode_for_slack user_id
  | Me -> "me"

let show_channel = function
  | Channel_ID channel_id -> Slack.Channel_ID.encode_for_slack channel_id
  | Here -> "here"

let show_recipient = function
  | User user -> show_user user
  | Channel channel -> show_channel channel

let show_filter filter =
  let buffer = Buffer.create 256 in
  let addc = Buffer.add_char buffer in
  let adds = Buffer.add_string buffer in
  let add_user = function
    | User_ID user_id -> adds (Slack.User_ID.encode_for_slack user_id)
    | Me -> adds "me"
  in
  let add_channel = function
    | Channel_ID channel_id -> adds (Slack.Channel_ID.encode_for_slack channel_id)
    | Here -> adds "here"
  in
  let rec add ctx = function
    | Has_alert_ID alert_id -> (
        match State.Alert_ID.show alert_id with
          | "not" | "and" | "or" | "here" | "me"
          | "silenced" | "fixed" | "by" | "assigned" | "to" as id ->
              addc '"';
              adds id;
              addc '"'
          | id ->
              (* Not a keyword, no need for quotes. *)
              adds id
      )
    | Has_recipient (User user) ->
        add_user user
    | Has_recipient (Channel channel) ->
        add_channel channel
    | Silenced ->
        adds "silenced"
    | Fixed ->
        adds "fixed"
    | Fixed_by user ->
        adds "fixed by ";
        add_user user
    | Assigned ->
        adds "assigned"
    | Assigned_to user ->
        adds "assigned to ";
        add_user user
    | True ->
        adds "true"
    | False ->
        adds "false"
    | Not a ->
        adds "not ";
        add `NOT a
    | And (a, b) ->
        let parentheses =
          match ctx with
            | `NOT -> true
            | `AND | `OR -> false
        in
        if parentheses then addc '(';
        add `AND a;
        adds " and ";
        add `AND b;
        if parentheses then addc ')'
    | Or (a, b) ->
        let parentheses =
          match ctx with
            | `NOT | `AND -> true
            | `OR -> false
        in
        if parentheses then addc '(';
        add `OR a;
        adds " or ";
        add `OR b;
        if parentheses then addc ')'
  in
  add `OR filter;
  Buffer.contents buffer

(* Make sure a string can be used in markdown, inside a code quote.
   But prevent injecting weird stuff. *)
let escape = String.map @@ function
  | 'a'..'z' | 'A'..'Z' | '0'..'9' | '.' | '_' | '-' as c -> c
  | _ -> '?'

let show = function
  (* Errors *)
  | Invalid_command_name x -> sf "invalid command name: `%s`" (escape x)
  | Invalid_alert_id x -> sf "invalid alert ID: `%s`" (escape x)
  | Missing_time_unit -> "missing time unit"
  | Invalid_time_unit x -> sf "invalid time unit: `%s`" (escape x)
  | Invalid_number x -> sf "invalid number: `%s`" (escape x)
  | Invalid_recipient x -> sf "invalid recipient: `%s`" (escape x)
  | Invalid_filter -> "invalid filter"
  | Too_many_arguments -> "too many arguments"
  | Not_enough_arguments -> "not enough arguments"
  (* Help *)
  | Help -> "help"
  | Help_create -> "help create"
  | Help_set_cooldown -> "help set_cooldown"
  | Help_subscribe -> "help subscribe"
  | Help_unsubscribe -> "help unsubscribe"
  | Help_emit -> "help emit"
  | Help_list -> "help list"
  (* Actual commands *)
  | Create alert_id -> sf "create %s" (State.Alert_ID.show alert_id)
  | Set_cooldown (alert_id, Seconds seconds) ->
      sf "set_cooldown %s %g seconds" (State.Alert_ID.show alert_id) seconds
  | Subscribe (alert_id, recipients) ->
      sf "subscribe %s %s" (State.Alert_ID.show alert_id)
        (List.map show_recipient recipients |> String.concat " ")
  | Unsubscribe (alert_id, recipients) ->
      sf "unsubscribe %s %s" (State.Alert_ID.show alert_id)
        (List.map show_recipient recipients |> String.concat " ")
  | Emit (alert_id, text) ->
      sf "emit %s %s" (State.Alert_ID.show alert_id) text
  | List filter ->
      sf "list %s" (show_filter filter)
