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
