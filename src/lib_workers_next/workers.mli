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
      (Types.state, launch_error) result Lwt.t

    val on_request :
      self ->
      ('a, 'request_error) Request.t ->
      ('a, 'request_error) result Lwt.t

    val on_no_request : self -> unit Lwt.t

    val on_close : self -> unit Lwt.t

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult Lwt.t

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit Lwt.t
  end

  module type EIO_HANDLERS = sig
    type self

    type launch_error

    val on_launch :
      self -> Name.t -> Types.parameters -> (Types.state, launch_error) result

    val on_request :
      self -> ('a, 'request_error) Request.t -> ('a, 'request_error) result
    (* ('a, 'request_error) result Eio.Promise.t *)

    val on_no_request : self -> unit

    val on_close : self -> unit

    val on_error :
      self ->
      Worker_types.request_status ->
      ('a, 'request_error) Request.t ->
      'request_error ->
      unit tzresult

    val on_completion :
      self ->
      ('a, 'request_error) Request.t ->
      'a ->
      Worker_types.request_status ->
      unit
  end

  module Mk (H : HANDLERS) :
    EIO_HANDLERS with type self = H.self and type launch_error = H.launch_error

  type 'a queue

  and bounded

  and infinite

  type dropbox

  type 'a message_error =
    | Closed of error trace option
    | Request_error of 'a
    | Any of exn

  type any_request = Any_request : _ Request.t -> any_request

  type message =
    | Message : {
        request : ('a, 'request_error) Request.t;
        resolver : ('a, 'request_error message_error) result Eio.Promise.u;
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
    (* mutex : Eio.Mutex.t; *)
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
    ?domains:int ->
    name:Name.t ->
    Types.parameters ->
    sw:Eio.Switch.t ->
    Eio.Domain_manager.ty Eio.Resource.t ->
    (module HANDLERS
       with type self = 'kind t
        and type launch_error = 'launch_error) ->
    ('kind t, 'launch_error) result

  val create_eio :
    'kind buffer_kind ->
    ?domains:int ->
    name:Name.t ->
    Types.parameters ->
    sw:Eio.Switch.t ->
    Eio.Domain_manager.ty Eio.Resource.t ->
    (module EIO_HANDLERS
       with type self = 'kind t
        and type launch_error = 'launch_error) ->
    ('kind t, 'launch_error) result

  val push_request :
    label:string ->
    ?_priority:int ->
    'kind t ->
    ('a, 'request_error) Request.t ->
    ('a, 'request_error message_error) result Eio.Promise.t

  val shutdown : 'a t -> unit

  val push_request_lwt :
    label:string ->
    ?_priority:int ->
    'kind t ->
    ('a, 'request_error) Request.t ->
    ('a, 'request_error message_error) result Lwt.t
end
