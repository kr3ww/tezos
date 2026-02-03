type seconds = Seconds of float [@@unboxed]

val encode_seconds: seconds -> JSON.u
val decode_seconds: JSON.t -> seconds

type stamp

val compare_stamp: stamp -> stamp -> int

val now: unit -> stamp
val add_seconds: stamp -> seconds -> stamp
val subtract: stamp -> stamp -> seconds

val show_stamp: stamp -> string
val parse_stamp: string -> stamp option

val show_stamp_for_humans: stamp -> string

val encode_stamp: stamp -> JSON.u
val decode_stamp: JSON.t -> stamp

val to_unix: stamp -> float
val from_unix: float -> stamp

module Math:
sig
  val ( + ) : stamp -> seconds -> stamp
  val ( - ) : stamp -> stamp -> seconds
  val ( = ) : stamp -> stamp -> bool
  val ( < ) : stamp -> stamp -> bool
  val ( > ) : stamp -> stamp -> bool
  val ( <= ) : stamp -> stamp -> bool
  val ( >= ) : stamp -> stamp -> bool
  val ( <> ) : stamp -> stamp -> bool
end
