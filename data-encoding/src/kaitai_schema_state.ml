module MuSet = Set.Make (String)
module StringSet = Set.Make (String)

module Types : sig
  type t

  val create : unit -> t

  val to_list : t -> (string * Kaitai.Types.ClassSpec.t) list

  val add : t -> string * Kaitai.Types.ClassSpec.t -> unit

  val add_uniq : t -> string -> Kaitai.Types.AttrSpec.t list -> string
end = struct
  (* This module is used to track kaitai types emitted during the translation.

     Because type name must be unique, we have to keep enough information to allocate meaningful fresh names.
     - A table of all types [all_types] indexed by their name.
     - A table of all [names] given to a given [ClassSpec].

     A [ClassSpec] can have multiple names, because the name is derived from the context and the same encoding
     can be used in different context.
  *)

  type t = {
    all_types : (string, Kaitai.Types.ClassSpec.t) Hashtbl.t;
    names : (Kaitai.Types.ClassSpec.t, string) Hashtbl.t;
        (* We rely on the [Hashtbl.add] semantics of not replacing
           previous bindings. See [Hashtbl.find_all] below. *)
  }

  let create () = {all_types = Hashtbl.create 20; names = Hashtbl.create 20}

  let to_list t =
    Hashtbl.to_seq t.all_types
    |> Seq.map (fun (name, (typ : Kaitai.Types.ClassSpec.t)) -> (name, typ))
    |> List.of_seq

  let find_name t ~prefix =
    if not (Hashtbl.mem t.all_types prefix) then prefix
    else
      let rec loop i =
        let candidate = Printf.sprintf "%s_%d" prefix i in
        if Hashtbl.mem t.all_types candidate then loop (succ i) else candidate
      in
      loop 0

  let name_prefix s =
    match String.rindex_opt s '_' with
    | None -> s
    | Some i ->
        if
          String.for_all
            (function '0' .. '9' -> true | _ -> false)
            (String.sub s (i + 1) (String.length s - i - 1))
        then String.sub s 0 i
        else s

  let same_id a b = String.equal (name_prefix a) (name_prefix b)

  let add t (name, typ) =
    match Hashtbl.find_opt t.all_types name with
    | None ->
        Hashtbl.add t.all_types name typ ;
        Hashtbl.add t.names typ name
    | Some cl ->
        if typ = cl then ()
        else invalid_arg (Printf.sprintf "[Types.add] Duplicated types %s" name)

  let add_uniq t id attrs =
    let name, typ = (id, Kaitai_schema_helpers.class_spec_of_attrs attrs) in
    let name =
      match Hashtbl.find_all t.names typ with
      | [] -> find_name t ~prefix:name
      | l -> (
          match List.find_opt (same_id id) l with
          | Some id -> id
          | None -> find_name t ~prefix:name)
    in
    add t (name, typ) ;
    name
end

type state = {
  enums : Kaitai_schema_ground.Enum.assoc;
  types : Types.t;
  mus : MuSet.t;
  imports : StringSet.t;
  extern : string AnyEncoding.Tbl.t;
}

(* Identifiers have a strict pattern to follow, this function removes the
   irregularities.

   Without escaping, the kaitai-struct-compiler throws the following error
   message: [error: invalid meta ID, expected /^[a-z][a-z0-9_]*$/] *)
let escape_id id =
  if String.length id < 1 then raise (Invalid_argument "empty id") ;
  let b = Buffer.create (String.length id) in
  if match id.[0] with 'a' .. 'z' | 'A' .. 'Z' -> false | _ -> true then
    Buffer.add_string b "id_" ;
  String.iter
    (function
      | ('a' .. 'z' | '0' .. '9' | '_') as c -> Buffer.add_char b c
      | 'A' .. 'Z' as c -> Buffer.add_char b (Char.lowercase_ascii c)
      | '.' | '-' | ' ' -> Buffer.add_string b "__"
      | c ->
          (* we print [%S] to force escaping of the character *)
          raise
            (Failure
               (Format.asprintf
                  "Unsupported: special character (%C) in id (%S)"
                  c
                  id)))
    id ;
  Buffer.contents b

let add_enum state enum =
  {state with enums = Kaitai_schema_helpers.add_uniq_assoc state.enums enum}

let summary ~title ~description =
  match (title, description) with
  | None, None -> None
  | None, (Some _ as s) | (Some _ as s), None -> s
  | Some t, Some d -> Some (t ^ ": " ^ d)

(* when an encoding has id [x],
   then the attr for its size has id [len_id_of_id x].
   Kaitai recomment to use the [len_] prefix in this case. *)
let len_id_of_id id = "len_" ^ id

(* in kaitai-struct, some fields can be added to single attributes but not to a
   group of them. When we want to attach a field to a group of attributes, we
   need to create an indirection to a named type. [redirect] is a function for
   adding a field to an indirection. *)
let redirect state attrs fattr id_orig =
  let id = Types.add_uniq state.types id_orig attrs in
  let attr =
    fattr
      {
        (Kaitai_schema_helpers.default_attr_spec ~id:id_orig) with
        dataType = Kaitai.Types.DataType.(ComplexDataType (UserType id));
      }
  in
  (state, attr)

(* [redirect_if_any] is like [redirect] but
   - it only does the redirection when there are multiple attributes
   - it adds the attribute directly if there is only one
   - it returns None in case of empty attributes.

   [redirect_if_any] is useful inside objs where there can be constant
   field used for prettier json encoding. Translating constant
   field would return empty attributes as they are not reflected in
   the binary encoding *)
let redirect_if_any :
    state ->
    Kaitai.Types.AttrSpec.t list ->
    (Kaitai.Types.AttrSpec.t -> Kaitai.Types.AttrSpec.t) ->
    string ->
    state * Kaitai.Types.AttrSpec.t option =
 fun state attrs fattr id ->
  match attrs with
  | [] -> (state, None)
  | [attr] -> (state, Some {(fattr attr) with id})
  | _ :: _ :: _ as attrs ->
      let state, attr = redirect state attrs fattr id in
      (state, Some attr)

(* [redirect_if_many] is like [redirect] but it only does the redirection when
   there are multiple attributes, otherwise it adds the field directly. *)
let redirect_if_many :
    state ->
    Kaitai.Types.AttrSpec.t list ->
    (Kaitai.Types.AttrSpec.t -> Kaitai.Types.AttrSpec.t) ->
    string ->
    state * Kaitai.Types.AttrSpec.t =
 fun state attrs fattr id ->
  match attrs with
  | [] -> failwith "redirect_if_many: empty list not supported"
  | [attr] -> (state, {(fattr attr) with id})
  | _ :: _ :: _ as attrs -> redirect state attrs fattr id
