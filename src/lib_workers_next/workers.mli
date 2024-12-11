type t = {mutable state : string; mutable run : (unit -> unit) option}

val workers : t list ref

val init : unit -> t

val register : t -> unit

val update : t -> string -> (unit -> unit) option -> unit

val create :
  [> float Eio.Time.clock_ty] Eio.Time.clock ->
  [> Eio.Domain_manager.ty] Eio.Domain_manager.t ->
  t ->
  unit

module Neo : sig
  type t

  val create :
    domains:int ->
    Eio.Switch.t ->
    Eio.Domain_manager.ty Eio.Domain_manager.t ->
    t

  val push_request :
    label:string ->
    ?priority:int ->
    t ->
    ('a -> 'b) ->
    'a ->
    ('b, exn) Tezos_base.TzPervasives.Result.t Eio.Promise.t

  val shutdown : t -> unit

  val push_request_lwt :
    label:string -> ?priority:int -> t -> ('a -> 'b) -> 'a -> 'b Lwt.t
end
