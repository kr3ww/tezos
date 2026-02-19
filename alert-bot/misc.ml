(* module String_set = Set.Make (String) *)
(* module String_map = Map_make (String) *)

module List =
struct
  include List
  let iter' l f = List.iter f l
  let map' l f = List.map f l
  let rev_map' l f = List.rev_map f l
  let fold' a l f = List.fold_left f a l
  let sort' l f = List.sort f l
  let exists' l f = List.exists f l
  let for_all' l f = List.for_all f l
  let concat_map' l f = List.concat_map f l
  let find_map' l f = List.find_map f l
  let filter' l f = List.filter f l
  let filter_map' l f = List.filter_map f l

  (* Same as [List.take] but also returns whether there is more. *)
  let limit limit list =
    let rec take acc n l =
      if n <= 0 then
        List.rev acc, not (List.is_empty l)
      else
        match l with
          | [] ->
              list, false
          | head :: tail ->
              take (head :: acc) (n - 1) tail
    in
    take [] limit list
end

module Option =
struct
  include Option
  let map' o f = Option.map f o
end

module String =
struct
  include String
  let map' s f = String.map f s
  let for_all' s f = String.for_all f s
end

module type ID =
sig
  type t
  val show: t -> string
  val parse: string -> t
  val encode: t -> JSON.u
  val decode: JSON.t -> t
  val compare: t -> t -> int
  val equal: t -> t -> bool

  module Map:
  sig
    include Map.S with type key = t
    val iter': 'a t -> (key -> 'a -> unit) -> unit
    val fold': 'a -> 'b t -> ('a -> key -> 'b -> 'a) -> 'a
    val keys: 'a t -> key list
    val encode: ('a -> JSON.u) -> 'a t -> JSON.u
    val encode': 'a t -> ('a -> JSON.u) -> JSON.u
    val decode: (JSON.t -> 'a) -> JSON.t -> 'a t
    val decode': JSON.t -> (JSON.t -> 'a) -> 'a t
  end
end

module Make_ID(): ID =
struct
  type t = ID of string [@@unboxed]
  let show (ID x) = x
  let parse x = ID x
  let encode (ID ts): JSON.u = `String ts
  let decode json = ID (JSON.as_string json)
  let compare (ID a) (ID b) = String.compare a b
  let equal (ID a) (ID b) = String.equal a b

  module Map =
  struct
    include Map.Make (struct type nonrec t = t let compare = compare end)

    let iter' map f = iter f map

    let fold' acc map f =
      fold (fun k v acc -> f acc k v) map acc

    let keys map =
      List.rev @@ fold' [] map @@ fun acc k _ -> k :: acc

    let encode encode_value map =
      `O (
        List.map' (bindings map) @@ fun (ID k, v) ->
        k, encode_value v
      )

    let encode' map encode_value = encode encode_value map

    let decode decode_value json =
      List.fold' empty (JSON.as_object json) @@ fun acc (k, v) ->
      add (ID k) (decode_value v) acc

    let decode' json decode_value = decode decode_value json
  end
end

let sf = Printf.sprintf
let (let*) = Lwt.bind
let return = Lwt.return
let unit = return ()
let encode_string x = `String x
let default x = function None -> x | Some x -> x

(* Removes the JSON itself, only keep the error. *)
let show_json_error error =
  let error = JSON.show_error error in
  match String.rindex_opt error '\n' with
    | None ->
        error
    | Some index ->
        String.sub error (index + 1) (String.length error - index - 1)
