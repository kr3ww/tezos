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

module Worker
    (Name : Worker_intf.NAME)
    (Request : Worker_intf.REQUEST)
    (Types : Worker_intf.TYPES) : sig
  module type HANDLERS = sig
    type self

    type launch_error

    val on_launch :
      self ->
      Name.t ->
      Types.parameters ->
      (Types.state, launch_error) result Eio.Promise.t

    val on_request : self -> ('a, 'request_error) Request.t -> unit -> 'a
    (* ('a, 'request_error) result Eio.Promise.t *)

    val on_no_request : self -> unit Eio.Promise.t

    val on_close : self -> unit Eio.Promise.t

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Eio.Promise.t

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Eio.Promise.t
  end

  type 'a queue

  and bounded

  and infinite

  type dropbox

  type 'a message_error =
    | Closed of error trace option
    | Request_error of 'a
    | Any of exn

  type any_request = Any_request : ('a, 'b) Request.t -> any_request

  type message =
    | Message : {
        request : ('a, 'b) Request.t;
        resolver : ('a, exn) result Eio.Promise.u;
        timestamp : Ptime.t;
      }
        -> message
    | Shutdown : message

  type status = Running | Shutdown

  type _ buffer =
    | Queue_buffer : message Eio.Stream.t -> infinite queue buffer
    | Bounded_buffer : message Eio.Stream.t -> bounded queue buffer
    | Dropbox_buffer : message Eio.Stream.t -> dropbox buffer

  and 'kind t = {
    timeout : Time.System.Span.t option;
    parameters : Types.parameters;
    buffer : 'kind buffer;
    stream_explorer : int ref;
    mutable state : Types.state option;
    mutable status : status;
    name : Name.t;
    (* EIO Stuff *)
    switch : Eio.Switch.t;
    domain_mgr : [`Domain_mgr] Eio.Domain_manager.t;
  }

  and _ buffer_kind =
    | Queue : infinite queue buffer_kind
    | Bounded : {size : int} -> bounded queue buffer_kind
    | Dropbox : {
        merge :
          dropbox t -> any_request -> any_request option -> any_request option;
      }
        -> dropbox buffer_kind

  val take : 'a t -> message

  val take_nonblocking : 'a t -> message option

  val add : 'a t -> message -> unit

  val is_empty : 'a t -> bool

  type exn += Request_exn

  val state : 'a t -> Types.state option

  val switch : 'a t -> Eio.Switch.t

  val create :
    'kind buffer_kind ->
    domains:int ->
    name:Name.t ->
    Types.parameters ->
    sw:Eio.Switch.t ->
    Eio.Domain_manager.ty Eio.Resource.t ->
    (module HANDLERS
       with type self = 'kind t
        and type launch_error = 'launch_error) ->
    ('kind t, 'launch_error) result

  exception Pushing_to_shutdown_worker of string

  val push_request :
    label:string ->
    ?_priority:int ->
    'a t ->
    ('b, 'c) Request.t ->
    'd ->
    ('b, exn) result Eio.Promise.t

  val shutdown : 'a t -> unit

  val push_request_lwt :
    label:string ->
    ?_priority:int ->
    'a t ->
    ('b, 'c) Request.t ->
    'd ->
    'b Lwt.t
end
