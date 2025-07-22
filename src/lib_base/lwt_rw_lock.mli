type 'a t

val create : 'a -> 'a t

val acquire : 'a t -> ('a -> 'b Lwt.t) -> 'b Lwt.t

val write : 'a t -> ('a -> 'a Lwt.t) -> unit Lwt.t
