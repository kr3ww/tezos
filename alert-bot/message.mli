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
  | Paragraph of t
  | Preformatted of t
  | Quote of t
  | List of t list
  | Seq of t list

val encode: t -> JSON.u

val decode: JSON.t -> t

val convert: t -> Slack.Chat.block list
