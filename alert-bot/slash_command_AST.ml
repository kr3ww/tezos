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
  | Alert_ID_matches_glob of string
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
  | Invalid_alert_id of { command_name: string; value: string }
  | Missing_time_unit of { command_name: string }
  | Invalid_time_unit of { command_name: string; value: string }
  | Invalid_number of { command_name: string; value: string }
  | Invalid_recipient of { command_name: string; value: string }
  | Invalid_filter of { command_name: string }
  | Too_many_arguments of { command_name: string }
  | Not_enough_arguments of { command_name: string }
  (* Help *)
  | Help
  | Help_create
  | Help_delete
  | Help_set_cooldown
  | Help_subscribe
  | Help_unsubscribe
  | Help_emit
  | Help_list
  | Help_list_config
  (* Actual commands *)
  | Create of State.Alert_ID.t
  | Delete of State.Alert_ID.t
  | Set_cooldown of State.Alert_ID.t * Time.seconds
  | Subscribe of State.Alert_ID.t * recipient list
  | Unsubscribe of State.Alert_ID.t * recipient list
  | Emit of State.Alert_ID.t * string
  | List of { config: bool; filter: filter }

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
    | Alert_ID_matches_glob pattern -> (
        match pattern with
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
