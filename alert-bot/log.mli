(** Log messages. *)

(** Whether [--verbose] was specified. *)
val verbose: bool

(** Log levels. *)
type level = Debug | Info | Warning | Error

(** Values of log message parameters. *)
type value =
  | B of bool
  | C of char
  | I of int
  | F of float
  | S of string
  | L of value list

(** Emit a message.

    Usage: [message level text values]

    If [level] is [Debug], messages are not printed on [stdout] except in verbose mode.

    [?extra] can be specified to include more information that is only printed
    in verbose mode.

    [text] should be static.
    To include contextual information, use [values].
    This structures log files and thus makes them easier to analyze using external tools
    such as [jq]. *)
val message: level -> ?extra: JSON.u -> string -> (string * value) list -> unit

(** Same as [message Debug]. *)
val debug: ?extra: JSON.u -> string -> (string * value) list -> unit

(** Same as [message Info]. *)
val info: ?extra: JSON.u -> string -> (string * value) list -> unit

(** Same as [message Warning]. *)
val warn: ?extra: JSON.u -> string -> (string * value) list -> unit

(** Same as [message Error]. *)
val error: ?extra: JSON.u -> string -> (string * value) list -> unit
