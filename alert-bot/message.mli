type t =
  | Text of string
  | Emoji of string
  | User of Slack.User_ID.t
  | Channel of Slack.Channel_ID.t
  | Link of { url: string; text: string option }
  | Color of int
  | Code of t
  | Bold of t
  | Italic of t
  | Strike of t
  | Header of string
  | Paragraph of t
  | Preformatted of t
  | Quote of t
  | List of t list
  | Seq of t list

val encode: t -> JSON.u

val decode: JSON.t -> t

val convert: t -> Slack.Chat.block list

module Make:
sig
  val text: string -> t
  val emoji: string -> t
  val user: Slack.User_ID.t -> t
  val channel: Slack.Channel_ID.t -> t
  val link: ?text: string -> string -> t
  val color: int -> t
  val code: t list -> t
  val bold: t list -> t
  val italic: t list -> t
  val strike: t list -> t
  val header: string -> t
  val paragraph: t list -> t
  val preformatted: t list -> t
  val quote: t list -> t
  val list: t list -> t
  val empty: t
  val seq: t list -> t
end
