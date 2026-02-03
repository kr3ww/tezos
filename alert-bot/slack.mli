(** Slack API.

    To simplify its interface, this module uses Clap to define command-line arguments
    to control how to connect to Slack. *)

open Misc

(** Whether to show a response to everyone or not.

    See: https://docs.slack.dev/interactivity/implementing-slash-commands/#responding_to_commands *)
type response_type =
  | Ephemeral (** Only show to the user that typed the slash command. *)
  | In_channel (** Show the slash command and the response to everyone. *)

module TS:
sig
  (** Slack timestamps.

      Timestamps are in particular used as message identifiers.

      This module provides a JSON codec that uses the same format
      as JSON values received from Slack. *)

  (** Slack timestamps. *)
  type t

  (** Encode a Slack timestamp into JSON. *)
  val encode: t -> JSON.u

  (** Decode JSON into a Slack timestamp. *)
  val decode: JSON.t -> t
end

(** Channel identifiers, such as ["C123456"]. *)
module Channel_ID:
sig
  include ID

  (** Convert a channel ID into a string that Slack can understand.

      The result is of the form ["<#C123456>"]
      and will be shown by slack as channel link looking like [#general]. *)
  val encode_for_slack: t -> string
end

(** User identifiers, such as ["U123456"]. *)
module User_ID:
sig
  include ID

  (** Convert a user ID into a string that Slack can understand.

      The result is of the form ["<@U123456>"]
      and will be shown by slack looking like [@Alfred Dupont]. *)
  val encode_for_slack: t -> string
end

(** User group identifiers. *)
module Usergroup_ID: ID

module Message_ID:
sig
  (** Message identifiers are pairs of a channel identifier and a timestamp (ts). *)

  (** Message identifiers. *)
  type t

  (** Encode a message identifiers into a JSON object. *)
  val encode: t -> JSON.u

  (** Decode a message identifiers from a JSON object. *)
  val decode: JSON.t -> t
end

module Recipient:
sig
  (** Message recipients for {!Chat.post_message}. *)

  (** Message recipients.

      Channel names can include the ['#'] symbol, or not. *)
  type t =
    | Channel_name of string
    | Channel_ID of Channel_ID.t
    | User_ID of User_ID.t

  (** Encode a message recipient into a JSON object. *)
  val encode: t -> JSON.u

  (** Decode a message recipient from a JSON object. *)
  val decode: JSON.t -> t

  (** Convert a string into a message recipient.

      The recipient type is decided from the first character.
      Returns [None] if it does not look like a valid recipient. *)
  val parse: string -> t option

  (** Convert a message recipient into a string for display purposes. *)
  val show: t -> string

  (** Convert a recipient into a string that Slack can understand. *)
  val encode_for_slack: t -> string

  module Set: Set.S with type elt = t
end

module Rich_text:
sig
  (** Rich text blocks.

      See: https://docs.slack.dev/reference/block-kit/blocks/rich-text-block/ *)

  (** [@here], [@channel] and [@everyone]. *)
  type broadcast_range = Here | Channel | Everyone

  (** Date formats, which can be concatenated. *)
  type date_format_item =
    | Text of string (** Raw text (should not include braces). *)
    | Day_divider_pretty (** [yesterday], [today], [tomorrow], [Date_long] without the year, or [Date_long] *)
    | Date_num (** [YYYY-MM-DD] *)
    | Date_slash (** [DD/MM/YYYY] (subject to locale preferences) *)
    | Date_long (** [Wednesday, January 21st, 2026] *)
    | Date_long_full (** [August 9, 2020] *)
    | Date_long_pretty (** [yesterday], [today], [tomorrow], or [Date_long] *)
    | Date (** [August 9] *)
    | Date_pretty (** [yesterday], [today], [tomorrow], or [Date] *)
    | Date_short (** [Aug 9, 2020] *)
    | Date_short_pretty (** [yesterday], [today], [tomorrow], or [Date_short] *)
    | Time (** [2:34 PM] or [14:34] *)
    | Time_secs (** [2:34:56 PM] or [14:34:56] *)
    | Ago (** [3 minutes ago], [4 hours ago], [2 days ago], ... *)

  (** Inner rich text elements. *)
  type element

  (** An empty element. Useful in {!seq}. *)
  val empty: element

  (** Concatenate some elements. *)
  val seq: element list -> element

  (** Make an element of type ["broadcast"]. *)
  val broadcast: broadcast_range -> element

  (** Make an element of type ["color"].

      E.g. [0xFF0000] is red, [0x00FF00] is green, [0x0000FF] is blue. *)
  val color: int -> element

  (** Make an element of type ["channel"]. *)
  val channel:
    ?bold: bool -> ?italic: bool -> ?strike: bool ->
    ?highlight: bool -> ?client_highlight: bool -> ?unlink: bool ->
    Channel_ID.t -> element

  (** Make an element of type ["date"].

      Example: [date [ Date; Text " at "; Time ] (Time.now ())] *)
  val date:
    ?url: string -> ?fallback: string ->
    date_format_item list -> Time.stamp -> element

  (** Make an element of type ["emoji"].

      Example: [emoji "wave::skin-tone-2"] *)
  val emoji: ?unicode: string -> string -> element

  (** Make an element of type ["link"].

      Example: [link ~text: "localhost" "http://localhost/"] *)
  val link:
    ?text: string -> ?unsafe: bool ->
    ?bold: bool -> ?italic: bool -> ?strike: bool -> ?code: bool ->
    string -> element

  (** Make an element of type ["text"]. *)
  val text:
    ?bold: bool -> ?italic: bool -> ?strike: bool -> ?code: bool ->
    string -> element

  (** Same as {!text} but uses a format string. *)
  val textf:
    ?bold: bool -> ?italic: bool -> ?strike: bool -> ?code: bool ->
    ('a, unit, string, element) format4 -> 'a

  (** Make an element of type ["user"]. *)
  val user:
    ?bold: bool -> ?italic: bool -> ?strike: bool ->
    ?highlight: bool -> ?client_highlight: bool -> ?unlink: bool ->
    User_ID.t -> element

  (** Make an element of type ["usergroup"]. *)
  val usergroup:
    ?bold: bool -> ?italic: bool -> ?strike: bool ->
    ?highlight: bool -> ?client_highlight: bool -> ?unlink: bool ->
    Usergroup_ID.t -> element

  (** Toplevel rich text elements. *)
  type top

  (** Make an element of type ["rich_text_section"]. *)
  val section: element list -> top

  (** Make an element of type ["rich_text_list"]. *)
  val list:
    ?ordered: bool -> ?indent: int -> ?offset: int -> ?border: int ->
    element list list -> top

  (** Make an element of type ["rich_text_preformatted"]. *)
  val preformatted: ?border: int -> element list -> top

  (** Make an element of type ["rich_text_quote"]. *)
  val quote: ?border: int -> element list -> top

  (** Blocks of type ["rich_text"]. *)
  type t

  (** Make a rich text block. *)
  val make: ?block_id: string -> top list -> t
end

(** Responses from the Slack API when no error occurred. *)
type 'a response =
  {
    warnings: string list;
    response: ('a, string list) result;
  }

module Chat:
sig
  (** Endpoints in the [chat] method family of Slack. *)

  (** Text objects.

      See: https://docs.slack.dev/reference/block-kit/composition-objects/text-object/

      Warning: the markdown flavor is different from the one you can use
      when posting Slack messages manually. *)
  type text =
    | Plain_text of { text: string; emoji: bool }
    | Markdown of { text: string; verbatim: bool }


  (** Action elements for action blocks.

      - [Button]: see: https://docs.slack.dev/reference/block-kit/block-elements/button-element/
      - [Users_select]: see: https://docs.slack.dev/reference/block-kit/block-elements/select-menu-element#users_select *)
  type action_element =
    | Button of {
        text: text;
        value: string;
        action_id: string;
      }
    | Users_select of {
        placeholder: string option;
        placeholder_emoji: bool;
        initial_user: User_ID.t option;
        action_id: string;
      }

  (** Short-hand to build a [Button] with [Plain_text] text.

      [emoji] defaults to [false].
      [value] defaults to [""]. *)
  val plain_text_button: ?emoji: bool -> ?value: string -> action_id: string ->
    string -> action_element

  (** Short-hand to build a [Users_select]. *)
  val users_select:
    ?placeholder: string -> ?placeholder_emoji: bool ->
    ?initial_user: User_ID.t -> action_id: string ->
    unit -> action_element

  (** Message blocks.

      - [Section]: see: https://docs.slack.dev/reference/block-kit/blocks/section-block
      - [Actions]: see https://docs.slack.dev/reference/block-kit/blocks/actions-block

      Test playground: https://app.slack.com/block-kit-builder *)
  type block =
    | Rich_text of Rich_text.t
    | Header of { text: string; emoji: bool }
    | Section of { text: text }
    | Actions of { elements: action_element list }

  (** Short-hand to build a [Section] with [Plain_text] text.

      [emoji] defaults to [false]. *)
  val plain_text_section: ?emoji:bool -> string -> block

  (** Short-hand to build a [Section] with [Markdown] text.

      [verbatim] defaults to [false]. *)
  val markdown_section: ?verbatim: bool -> string -> block

  (** Short-hand to build an [Actions]. *)
  val actions: action_element list -> block

  (** Sequences of blocks, with a fallback text for accessibility. *)
  type blocks =
    {
      fallback_text: string option;
      blocks: block list;
    }

  (** Short-hand to build [blocks] with a single markdown block.

      [verbatim] defaults to [false]. *)
  val markdown_blocks: ?verbatim: bool -> string -> blocks

  (** Contents of a message.

      - [Text]: raw text (no formatting).
      - [Markdown]: text formatted using markdown.
      - [Blocks]: text formatted using blocks. Can include interactive elements.

      The markdown flavor is the one you can use when posting Slack messages manually. *)
  type message_contents =
    | Text of string
    | Markdown of string
    | Blocks of blocks

  (** Post a new message using the [chat.postMessage] method.

      See: https://docs.slack.dev/reference/methods/chat.postMessage

      [channel] can be:
      - a channel ID (e.g. ["C123456"]);
      - a channel name;
      - a group ID (e.g. ["G123456"]);
      - or a user ID (e.g. ["U123456"] or ["W123456"]).

      Returns the timestamp of the message and the channel ID.
      They can be used together as a message identifier
      in other methods such as [chat.update]. *)
  val post_message: Recipient.t -> message_contents -> Message_ID.t response Lwt.t

  (** Edit a message using the [chat.update] method.

      See: https://docs.slack.dev/reference/methods/chat.update

      [channel] can be:
      - a channel ID (e.g. ["C123456"]) - NOT a channel name;
      - a group ID (e.g. ["G123456"]);
      - a direct message ID (e.g. ["D123456"]) - NOT a user ID.

      The timestamp identifies the message to edit. *)
  val update: Message_ID.t -> message_contents -> unit response Lwt.t
end

module Interactivity:
sig
  (** Decoding interaction payloads.

      Interaction payloads are sent by Slack to your application on an HTTP endpoint
      of your choosing, when Slack users interact with messages posted by your application. *)

  (** Slack users. *)
  type user =
    {
      user_id: User_ID.t;
      username: string;
      name: string; (** Deprecated? Equal to [username] in practice. *)
      team_id: string;
    }

  (** Slack channels. *)
  type channel =
    {
      channel_id: Channel_ID.t;
      name: string;
    }

  (** Actions of interaction payloads.

      [action_id] and [value] are the values provided in the action element. *)
  type action =
    | Button of {
        action_id: string;
        value: string;
      }
    | Users_select of {
        action_id: string;
        selected_user: User_ID.t;
      }

  (** Get the [action_id] field of an {!action}. *)
  val action_id: action -> string

  (** URLs where one can send responses to interactions. *)
  type response_url

  (** Interaction payloads. *)
  type payload =
    {
      type_: string;
      user: user;
      api_app_id: string;
      token: string;
      channel: channel option;
      actions: action list;
      response_url: response_url option;
    }

  (** Decode the body received on the request URL.

      The request URL is configured in the settings of the Slack application,
      in Interactivity & Shortcuts.

      Warning: interaction payloads contain the application verification token.
      You should thus probably not log them. Although, those tokens are deprecated. *)
  val decode_body: string -> (payload, string) result

  (** Send a response to an interaction.

      If [replace_original] is set to [true], Slack will modify the original message
      instead of creating a new one. This is actually the default behavior of the Slack API;
      but this function uses a default value of [false].

      [response_type] defaults to [Ephemeral].

      One has 30 minutes to send a response.
      Sending a response is not mandatory. *)
  val respond: ?replace_original: bool -> ?response_type: response_type ->
    response_url -> Chat.blocks -> unit response Lwt.t
end

module Slash:
sig
  (** Decoding slash commands.

      Slash commands are sent by Slack to your application on an HTTP endpoint
      of your choosing, when users type a slash command configured for your application. *)

  (** Slash commands. *)
  type command =
    {
      token: string;
      channel_id: Channel_ID.t option;
      channel_name: string option;
      user_id: User_ID.t;
      command: string;
      text: string;
      api_app_id: string;
    }

  (** Decode the body received on the request URL.

      The request URL is configured in the settings of the Slack application,
      more specifically in the settings of each slash command,
      in Slash Commands.

      Warning: interaction payloads contain the application verification token.
      You should thus probably not log them. Although, those tokens are deprecated. *)
  val decode_body: string -> [> `ok of command | `missing_key of string ]

  (** Encode a response.

      [response_type] defaults to [Ephemeral].

      The resulting JSON should be sent in the body of the HTTP response
      to the HTTP request resulting from the slash command,
      with HTTP code 200, and with [Content-Type: application/json].
      See: https://docs.slack.dev/interactivity/implementing-slash-commands/#responding_to_commands*)
  val response: ?response_type: response_type -> Chat.blocks -> JSON.u

  (** Short-hand to encode a response using a single rich text block.

      [response_type] defaults to [Ephemeral]. *)
  val rich_text_response:
    ?response_type: response_type ->
    ?fallback_text: string ->
    Rich_text.top list -> Ezjsonm.value

  (** Short-hand to encode a response with a single markdown section.

      [response_type] defaults to [Ephemeral].
      [verbatim] defaults to [false]. *)
  val markdown_response: ?response_type: response_type -> ?verbatim: bool -> string -> JSON.u
end

(* TODO: Remove and use the Message module everywhere instead. *)
module Simple_blocks:
sig
  (** Short-hands to make message contents using blocks. *)

  (** Make a paragraph out of plain text. *)
  val paragraph: string -> Chat.block

  (** Make a paragraph out of rich text elements. *)
  val rich_paragraph: Rich_text.element list -> Chat.block

  (** Make a header. *)
  val header: string -> Chat.block

  (** Make an itemized list. *)
  val list: Rich_text.element list list -> Chat.block

  (** Make raw text. *)
  val text: string -> Rich_text.element

  (** Same as {!text} but using format strings. *)
  val textf: ('a, unit, string, Rich_text.element) format4 -> 'a

  (** Make an emoji.

      Example: [emoji "wave::skin-tone-2"] *)
  val emoji: string -> Rich_text.element

  (** Make italic text. *)
  val italic: string -> Rich_text.element

  (** Same as {!italic} but using format strings. *)
  val italicf: ('a, unit, string, Rich_text.element) format4 -> 'a

  (** Make bold text. *)
  val bold: string -> Rich_text.element

  (** Same as {!bold} but using format strings. *)
  val boldf: ('a, unit, string, Rich_text.element) format4 -> 'a

  (** Make monospace text. *)
  val code: string -> Rich_text.element

  (** Same as {!code} but using format strings. *)
  val codef: ('a, unit, string, Rich_text.element) format4 -> 'a

  (** Make a channel link. *)
  val channel: Channel_ID.t -> Rich_text.element

  (** Make a user link. *)
  val user: User_ID.t -> Rich_text.element
end

(** Verify an HTTP request that is supposed to come from Slack. *)
val verify_request: HTTP.Server.request ->
  (unit,
   [> `bad_signature
   | `invalid_header of string
   | `missing_header of string
   | `multiple_header of string
   | `request_was_not_made_recently
   | `signing_secret_is_not_configured ]) result
