(** Abstract Syntax Tree.

    The AST is very generic.
    This allows us to use [Slash_command_lexer] and [Slash_command_parser] for all commands,
    and thus makes it easier to implement new commands.

    It also allows [Slash_command_parser] to accept many more inputs,
    which is good because the errors it produces are not very helpful. *)

type time_unit =
  | Seconds
  | Minutes
  | Hours
  | Days
  | Weeks
  | Months
  | Years

type argument =
  | Word of { l: string; o: string } (** lowercase, original *)
  | User of { user_id: Slack.User_ID.t; name: string option }
  | Channel of { channel_id: Slack.Channel_ID.t; name: string option }
  | Not of argument
  | And of argument * argument
  | Or of argument * argument

type t = argument list
