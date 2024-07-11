(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2023 Marigold, <contact@marigold.dev>                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type recursives = string list

type references = {
  descriptions : (string * Binary_schema.toplevel_encoding) list;
}
[@@unwrapped]

(* Simple Union find implementation, there are several optimizations
   that give UF it's usual time complexity that could be added.
   If this is a bottleneck, they're easy to add. *)
module UF : sig
  type t

  val add : t -> Binary_schema.description -> unit

  val find : t -> string -> Binary_schema.description

  val union :
    t -> new_canonical:Binary_schema.description -> existing:string -> unit

  val empty : unit -> t
end = struct
  open Binary_schema

  type ele = Ref of string | Root of description

  type t = (string, ele) Hashtbl.t

  let add t x = Hashtbl.replace t x.title (Root x)

  let rec find tbl key =
    match Hashtbl.find tbl key with Ref s -> find tbl s | Root desc -> desc

  let union tbl ~new_canonical ~existing =
    add tbl new_canonical ;
    let root = find tbl existing in
    if root.title <> new_canonical.title then
      Hashtbl.replace tbl root.title (Ref new_canonical.title)

  let empty () = Hashtbl.create 128
end

let fixup_references uf =
  let open Binary_schema in
  let rec fixup_layout = function
    | Ref s -> Ref (UF.find uf s).title
    | Enum (i, name) -> Enum (i, (UF.find uf name).title)
    | Seq (layout, len) -> Seq (fixup_layout layout, len)
    | ( Zero_width | Int _ | Bool
      | RangedInt (_, _, _)
      | RangedFloat (_, _)
      | Float | Bytes | String | Padding ) as enc ->
        enc
  in
  let field = function
    | Named_field (name, kind, layout) ->
        Named_field (name, kind, fixup_layout layout)
    | Anonymous_field (kind, layout) ->
        Anonymous_field (kind, fixup_layout layout)
    | (Dynamic_size_field _ | Optional_field _) as field -> field
  in
  function
  | Obj {fields} -> Obj {fields = List.map field fields}
  | Cases ({cases; _} as x) ->
      Cases
        {
          x with
          cases =
            List.map
              (fun (i, name, fields) -> (i, name, List.map field fields))
              cases;
        }
  | Int_enum _ as ie -> ie

let z_reference_name = "Z.t"

let z_reference_description =
  "A variable-length sequence of bytes encoding a Zarith integer. Each byte \
   has a running unary size bit: the most significant bit of each byte \
   indicates whether this is the last byte in the sequence (0) or whether the \
   sequence continues (1). The second most significant bit of the first byte \
   is reserved for the sign (0 for positive, 1 for negative). Size and sign \
   bits ignored, the data is the binary representation of the absolute value \
   of the number in little-endian order."

let z_encoding =
  Binary_schema.Obj {fields = [Named_field ("Z.t", `Dynamic, Bytes)]}

let add_z_reference uf {descriptions} =
  UF.add
    uf
    {title = z_reference_name; description = Some z_reference_description} ;
  {descriptions = (z_reference_name, z_encoding) :: descriptions}

let n_reference_name = "N.t"

let n_reference_description =
  "A variable-length sequence of bytes encoding a Zarith natural number. Each \
   byte has a running unary size bit: the most significant bit of each byte \
   indicates whether this is the last byte in the sequence (0) or whether the \
   sequence continues (1). Size bits ignored, the data is the binary \
   representation of the number in little-endian order."

let n_encoding =
  Binary_schema.Obj {fields = [Named_field ("N.t", `Dynamic, Bytes)]}

let add_n_reference uf {descriptions} =
  UF.add
    uf
    {title = n_reference_name; description = Some n_reference_description} ;
  {descriptions = (n_reference_name, n_encoding) :: descriptions}

let dedup_canonicalize uf l =
  let module Tbl = Hashtbl.Make (struct
    type t = Binary_schema.toplevel_encoding

    let hash = Binary_schema.hash_toplevel_encoding

    let equal a b = a = b
  end) in
  let tbl : Binary_schema.description Tbl.t = Tbl.create 100 in
  let rec run l =
    Tbl.clear tbl ;
    let new_union = ref false in
    let fixedup =
      l
      |> List.filter_map (fun (name, layout) ->
             match Tbl.find_opt tbl layout with
             | None ->
                 let desc = UF.find uf name in
                 Tbl.add tbl layout desc ;
                 Some (desc.title, layout)
             | Some original_desc ->
                 new_union := true ;
                 UF.union uf ~new_canonical:original_desc ~existing:name ;
                 None)
      |> List.map (fun (desc, layout) -> (desc, fixup_references uf layout))
    in
    if !new_union then run fixedup
    else List.map (fun (name, layout) -> (UF.find uf name, layout)) fixedup
  in
  run l

type pdesc = P : 'x Encoding.desc -> pdesc

let describe (type x) (encoding : x Encoding.t) =
  let open Encoding in
  let uf = UF.empty () in
  let uf_add_name title = UF.add uf {title; description = None} in
  let add_reference name description {descriptions} =
    {descriptions = (name, description) :: descriptions}
  in
  let new_reference =
    let x = ref ~-1 in
    fun () ->
      x := !x + 1 ;
      let name = "X_" ^ string_of_int !x in
      uf_add_name name ;
      name
  in
  let may_new_reference = function
    | None -> new_reference ()
    | Some name ->
        uf_add_name name ;
        name
  in
  let rec extract_dynamic :
      type x.
      string option ->
      x Encoding.desc ->
      Binary_size.length option * string option * pdesc =
   fun ref_name -> function
    | Conv {encoding; _} -> extract_dynamic ref_name encoding.encoding
    | Describe {id = ref_name; encoding; _} ->
        extract_dynamic (Some ref_name) encoding.encoding
    | Splitted {encoding; _} -> extract_dynamic ref_name encoding.encoding
    | Delayed f -> extract_dynamic ref_name (f ()).encoding
    | Dynamic_size {kind; encoding} -> (Some kind, ref_name, P encoding.encoding)
    | enc -> (None, ref_name, P enc)
  in
  let rec field_descr :
      type a.
      recursives ->
      references ->
      a Encoding.field ->
      Binary_schema.field_descr list * references =
   fun recursives references -> function
    | Req {name; encoding = {encoding; _}; _}
    | Dft {name; encoding = {encoding; _}; _} -> (
        let dynamics, ref_name, P field = extract_dynamic None encoding in
        let layout, references = layout ref_name recursives references field in
        if layout = Zero_width then ([], references)
        else
          let field_descr =
            Binary_schema.Named_field (name, classify_desc field, layout)
          in
          match dynamics with
          | Some kind ->
              ([Dynamic_size_field (ref_name, 1, kind); field_descr], references)
          | None -> ([field_descr], references))
    | Opt {kind = `Variable; name; encoding = {encoding; _}; _} ->
        let layout, references = layout None recursives references encoding in
        ([Named_field (name, `Variable, layout)], references)
    | Opt {kind = `Dynamic; name; encoding = {encoding; _}; _} ->
        let layout, references = layout None recursives references encoding in
        ( [
            Binary_schema.Optional_field name;
            Named_field (name, classify_desc encoding, layout);
          ],
          references )
  and obj fields = Binary_schema.Obj {fields}
  and union :
      type a.
      string option ->
      recursives ->
      references ->
      Kind.t ->
      Binary_size.tag_size ->
      a case list ->
      string * references =
   fun ref_name recursives references kind size cases ->
    let cases =
      List.sort (fun (t1, _) (t2, _) -> (compare : int -> int -> int) t1 t2)
      @@ List.fold_left
           (fun acc (Case {tag; _} as case) ->
             if Uint_option.is_some tag then (Uint_option.get tag, case) :: acc
             else acc)
           []
           cases
    in
    let tag_field =
      Binary_schema.Named_field
        ( "Tag",
          `Fixed (Binary_size.tag_size size),
          Int
            ( (size :> Binary_schema.integer_extended),
              TzEndian.default_endianness ) )
    in
    let cases, references =
      List.fold_right
        (fun (tag, Case case) (cases, references) ->
          let fields, references =
            fields None recursives references case.encoding.encoding
          in
          ((tag, Some case.title, tag_field :: fields) :: cases, references))
        cases
        ([], references)
    in
    let name = may_new_reference ref_name in
    let references =
      add_reference name (Cases {kind; tag_size = size; cases}) references
    in
    (name, references)
  and describe :
      type b.
      ?description:string ->
      title:string ->
      string ->
      recursives ->
      references ->
      b desc ->
      string * references =
   fun ?description ~title name recursives references encoding ->
    let new_canonical = {Binary_schema.title; description} in
    let layout, references = layout None recursives references encoding in
    match layout with
    | Ref ref_name ->
        UF.union uf ~existing:ref_name ~new_canonical ;
        (ref_name, references)
    | Zero_width -> (name, references)
    | layout ->
        UF.add uf new_canonical ;
        ( name,
          add_reference
            name
            (obj [Anonymous_field (classify_desc encoding, layout)])
            references )
  and enum : type a. (a, _) Hashtbl.t -> a array -> _ =
   fun tbl encoding_array ->
    ( Binary_size.range_to_size ~minimum:0 ~maximum:(Array.length encoding_array),
      List.map
        (fun i -> (i, fst @@ Hashtbl.find tbl encoding_array.(i)))
        (List.init (Array.length encoding_array) (fun i -> i)) )
  and fields :
      type b.
      string option ->
      recursives ->
      references ->
      b Encoding.desc ->
      Binary_schema.fields * references =
   fun ref_name recursives references -> function
    | Obj field -> field_descr recursives references field
    | Objs {left; right; _} ->
        let left_fields, references =
          fields None recursives references left.encoding
        in
        let right_fields, references =
          fields None recursives references right.encoding
        in
        (left_fields @ right_fields, references)
    | Null -> ([], references)
    | Empty -> ([], references)
    | Ignore -> ([], references)
    | Constant _ -> ([], references)
    | Dynamic_size {kind; encoding} ->
        let fields, refs =
          fields None recursives references encoding.encoding
        in
        (Dynamic_size_field (None, List.length fields, kind) :: fields, refs)
    | Check_size {encoding; _} ->
        fields ref_name recursives references encoding.encoding
    | Conv {encoding; _} ->
        fields ref_name recursives references encoding.encoding
    | Describe {id = name; encoding; _} ->
        fields (Some name) recursives references encoding.encoding
    | Splitted {encoding; _} ->
        fields ref_name recursives references encoding.encoding
    | Delayed func -> fields ref_name recursives references (func ()).encoding
    | List {length_limit = len; length_encoding = None; elts = {encoding; _}} ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (`Variable, Seq (layout, len))], references)
    | List {length_limit = len; length_encoding = Some le; elts = {encoding; _}}
      ->
        let layout_length, references =
          layout None recursives references le.encoding
        in
        let layout_elements, references =
          layout None recursives references encoding
        in
        ( [
            Anonymous_field (classify_desc le.encoding, layout_length);
            Anonymous_field (`Variable, Seq (layout_elements, len));
          ],
          references )
    | Array {length_limit = len; length_encoding = None; elts = {encoding; _}}
      ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (`Variable, Seq (layout, len))], references)
    | Array
        {length_limit = len; length_encoding = Some le; elts = {encoding; _}} ->
        let layout_length, references =
          layout None recursives references le.encoding
        in
        let layout_elements, references =
          layout None recursives references encoding
        in
        ( [
            Anonymous_field (classify_desc le.encoding, layout_length);
            Anonymous_field (`Variable, Seq (layout_elements, len));
          ],
          references )
    | Bytes (kind, _) ->
        ([Anonymous_field ((kind :> Kind.t), Bytes)], references)
    | String (kind, _) ->
        ([Anonymous_field ((kind :> Kind.t), String)], references)
    | Bigstring (kind, _) ->
        ([Anonymous_field ((kind :> Kind.t), String)], references)
    | Padded ({encoding = e; _}, n) ->
        let fields, references = fields ref_name recursives references e in
        (fields @ [Named_field ("padding", `Fixed n, Padding)], references)
    | String_enum (tbl, encoding_array) as encoding ->
        let size, cases = enum tbl encoding_array in
        let name = may_new_reference ref_name in
        ( [Anonymous_field (classify_desc encoding, Ref name)],
          add_reference name (Int_enum {size; cases}) references )
    | Tup {encoding; _} ->
        let layout, references =
          layout ref_name recursives references encoding
        in
        if layout = Zero_width then ([], references)
        else ([Anonymous_field (classify_desc encoding, layout)], references)
    | Tups {left; right; _} ->
        let fields1, references =
          fields None recursives references left.encoding
        in
        let fields2, references =
          fields None recursives references right.encoding
        in
        (fields1 @ fields2, references)
    | Union {kind; tag_size; cases; _} ->
        let name, references =
          union None recursives references kind tag_size cases
        in
        ([Anonymous_field (kind, Ref name)], references)
    | Mu {kind; name; title; description; fix} as encoding ->
        let kind = (kind :> Kind.t) in
        let title = match title with Some title -> title | None -> name in
        if List.mem name recursives then
          ([Anonymous_field (kind, Ref name)], references)
        else
          let {encoding; _} = fix {encoding; json_encoding = None} in
          let name, references =
            describe
              ~title
              ?description
              name
              (name :: recursives)
              references
              encoding
          in
          ([Anonymous_field (kind, Ref name)], references)
    | Bool as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Int8 as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Uint8 as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Int16 _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Uint16 _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Int31 _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Int32 _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Int64 _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | N as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Z as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | RangedInt _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | RangedFloat _ as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
    | Float as encoding ->
        let layout, references = layout None recursives references encoding in
        ([Anonymous_field (classify_desc encoding, layout)], references)
  and layout :
      type c.
      string option ->
      recursives ->
      references ->
      c Encoding.desc ->
      Binary_schema.layout * references =
   fun ref_name recursives references -> function
    | Null -> (Zero_width, references)
    | Empty -> (Zero_width, references)
    | Ignore -> (Zero_width, references)
    | Constant _ -> (Zero_width, references)
    | Bool -> (Bool, references)
    | Int8 -> (Int (`Int8, TzEndian.default_endianness), references)
    | Uint8 -> (Int (`Uint8, TzEndian.default_endianness), references)
    | Int16 endianness -> (Int (`Int16, endianness), references)
    | Uint16 endianness -> (Int (`Uint16, endianness), references)
    | Int31 endianness ->
        (RangedInt (~-1073741824, endianness, 1073741823), references)
    | Int32 endianness -> (Int (`Int32, endianness), references)
    | Int64 endianness -> (Int (`Int64, endianness), references)
    | N -> (Ref n_reference_name, add_n_reference uf references)
    | Z -> (Ref z_reference_name, add_z_reference uf references)
    | RangedInt {minimum; endianness; maximum} ->
        (RangedInt (minimum, endianness, maximum), references)
    | RangedFloat {minimum; maximum} ->
        (RangedFloat (minimum, maximum), references)
    | Float -> (Float, references)
    | Bytes (_kind, _) -> (Bytes, references)
    | String (_kind, _) -> (String, references)
    | Bigstring (_kind, _) -> (String, references)
    | Padded _ as enc ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references enc in
        let references = add_reference name (obj fields) references in
        (Ref name, references)
    | String_enum (tbl, encoding_array) ->
        let name = may_new_reference ref_name in
        let size, cases = enum tbl encoding_array in
        let references =
          add_reference name (Int_enum {size; cases}) references
        in
        (Enum (size, name), references)
    | Array {length_limit = _; length_encoding = Some _; elts = _} as encoding
      ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references encoding in
        UF.add uf {title = name; description = None} ;
        (Ref name, add_reference name (obj fields) references)
    | Array {length_limit = len; length_encoding = None; elts = data} ->
        let descr, references =
          layout None recursives references data.encoding
        in
        (Seq (descr, len), references)
    | List {length_limit = _; length_encoding = Some _; elts = _} as encoding ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references encoding in
        UF.add uf {title = name; description = None} ;
        (Ref name, add_reference name (obj fields) references)
    | List {length_limit = len; length_encoding = None; elts = data} ->
        let layout, references =
          layout None recursives references data.encoding
        in
        (Seq (layout, len), references)
    | Obj (Req {encoding = {encoding; _}; _})
    | Obj (Dft {encoding = {encoding; _}; _}) ->
        layout ref_name recursives references encoding
    | Obj (Opt _) as enc ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references enc in
        let references = add_reference name (obj fields) references in
        (Ref name, references)
    | Objs _ as descr ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references descr in
        if fields = [] then (Zero_width, references)
        else
          let references = add_reference name (obj fields) references in
          (Ref name, references)
    | Tup {encoding; _} -> layout ref_name recursives references encoding
    | Tups _ as descr ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references descr in
        if fields = [] then (Zero_width, references)
        else
          let references = add_reference name (obj fields) references in
          (Ref name, references)
    | Union {kind; tag_size; cases; _} ->
        let name, references =
          union ref_name recursives references kind tag_size cases
        in
        (Ref name, references)
    | Mu {name; title; description; fix; _} as encoding ->
        let title = match title with Some title -> title | None -> name in
        if List.mem name recursives then (Ref name, references)
        else
          let {encoding; _} = fix {encoding; json_encoding = None} in
          let name, references =
            describe
              name
              ~title
              ?description
              (name :: recursives)
              references
              encoding
          in
          (Ref name, references)
    | Conv {encoding; _} ->
        layout ref_name recursives references encoding.encoding
    | Describe {id = name; encoding; _} ->
        layout (Some name) recursives references encoding.encoding
    | Splitted {encoding; _} ->
        layout ref_name recursives references encoding.encoding
    | Dynamic_size e as encoding ->
        let name = may_new_reference ref_name in
        let fields, references = fields None recursives references encoding in
        UF.add uf {title = name; description = None} ;
        let references =
          match e.kind with
          | `N -> add_n_reference uf references
          | _ -> references
        in
        (Ref name, add_reference name (obj fields) references)
    | Check_size {encoding; _} ->
        layout ref_name recursives references encoding.encoding
    | Delayed func -> layout ref_name recursives references (func ()).encoding
  in
  let fields, references =
    fields None [] {descriptions = []} encoding.encoding
  in
  uf_add_name "" ;
  let _, toplevel = List.hd (dedup_canonicalize uf [("", obj fields)]) in
  let filtered =
    List.filter
      (fun (name, encoding) ->
        match encoding with
        | Binary_schema.Obj {fields = [Anonymous_field (_, Ref reference)]} ->
            UF.union uf ~new_canonical:(UF.find uf name) ~existing:reference ;
            false
        | Obj _ | Cases _ | Int_enum _ -> true)
      (List.rev references.descriptions)
  in
  let fields = dedup_canonicalize uf filtered in
  let toplevel = fixup_references uf toplevel in
  {Binary_schema.toplevel; fields}

(* The second half of this file is for the description of encoding as
   Kaitai Struct files. *)

open Kaitai.Types
open Kaitai_schema_state

let rec seq_field_of_data_encoding0 :
    type a. state -> a Encoding.t -> string -> state * AttrSpec.t list =
 fun state ({encoding; _} as whole_encoding) id ->
  let id = escape_id id in
  match encoding with
  | Null -> (state, [])
  | Empty -> (state, [])
  | Ignore -> (state, [])
  | Constant _ -> (state, [])
  | Bool ->
      let state = add_enum state Kaitai_schema_ground.Enum.bool in
      (state, [Kaitai_schema_ground.Attr.bool ~id])
  | Uint8 -> (state, [Kaitai_schema_ground.Attr.uint8 ~id])
  | Int8 -> (state, [Kaitai_schema_ground.Attr.int8 ~id])
  | Uint16 endian -> (state, [Kaitai_schema_ground.Attr.uint16 ~id ~endian])
  | Int16 endian -> (state, [Kaitai_schema_ground.Attr.int16 ~id ~endian])
  | Int32 endian -> (state, [Kaitai_schema_ground.Attr.int32 ~id ~endian])
  | Int64 endian -> (state, [Kaitai_schema_ground.Attr.int64 ~id ~endian])
  | Int31 endian ->
      Types.add state.types (Kaitai_schema_ground.Type.int31 ~endian) ;
      (state, [Kaitai_schema_ground.Attr.int31 ~id ~endian])
  | RangedInt {minimum; maximum; endianness = endian} ->
      let size = Binary_size.range_to_size ~minimum ~maximum in
      if minimum <= 0 then (
        let valid =
          Some
            (ValidationSpec.ValidationRange
               {min = Ast.IntNum minimum; max = Ast.IntNum maximum})
        in
        let uvalid =
          if minimum = 0 then
            Some (ValidationSpec.ValidationMax (Ast.IntNum maximum))
          else valid
        in
        match size with
        | `Uint8 ->
            ( state,
              [{(Kaitai_schema_ground.Attr.uint8 ~id) with valid = uvalid}] )
        | `Uint16 ->
            ( state,
              [
                {
                  (Kaitai_schema_ground.Attr.uint16 ~id ~endian) with
                  valid = uvalid;
                };
              ] )
        | `Uint30 ->
            ( state,
              [
                {
                  (Kaitai_schema_ground.Attr.uint30 ~id ~endian) with
                  valid = uvalid;
                };
              ] )
        | `Int8 -> (state, [{(Kaitai_schema_ground.Attr.int8 ~id) with valid}])
        | `Int16 ->
            (state, [{(Kaitai_schema_ground.Attr.int16 ~id ~endian) with valid}])
        | `Int31 ->
            Types.add state.types (Kaitai_schema_ground.Type.int31 ~endian) ;
            (state, [{(Kaitai_schema_ground.Attr.int31 ~id ~endian) with valid}]))
      else
        (* when [minimum > 0] (as is the case in this branch), data-encoding
           shifts the value of the binary representation so that the minimum is at
           [0]. E.g., the interval [200]–[300] is represented on the wire as the
           interval [0]-[100] and the de/serialisation function is responsible for
           shifting to/from the actual range. *)
        let shift = minimum in
        let shifted_id = id ^ "_shifted_to_zero" in
        let shifted_encoding : a Encoding.t =
          {
            encoding =
              RangedInt
                {
                  minimum = minimum - shift;
                  maximum = maximum - shift;
                  endianness = endian;
                };
            json_encoding = None;
          }
        in
        let state, represented_interval_attrs =
          seq_field_of_data_encoding state shifted_encoding shifted_id
        in
        let represented_interval_class =
          Kaitai_schema_helpers.class_spec_of_attrs
            ~instances:
              [
                ( "value",
                  {
                    doc =
                      {
                        summary =
                          Some
                            "The interval is represented shifted towards 0 for \
                             compactness, this instance corrects the shift.";
                        refs = [];
                      };
                    descr =
                      ValueInstanceSpec
                        {
                          id = "value";
                          value =
                            BinOp
                              {
                                left = Name shifted_id;
                                op = Add;
                                right = IntNum shift;
                              };
                          ifExpr = None;
                        };
                  } );
              ]
            represented_interval_attrs
        in
        Types.add state.types (shifted_id, represented_interval_class) ;
        ( state,
          [
            {
              (Kaitai_schema_helpers.default_attr_spec ~id) with
              dataType = ComplexDataType (UserType shifted_id);
            };
          ] )
  | Float -> (state, [Kaitai_schema_ground.Attr.float ~id])
  | RangedFloat {minimum; maximum} ->
      let valid =
        Some
          (ValidationSpec.ValidationRange
             {min = Ast.FloatNum minimum; max = Ast.FloatNum maximum})
      in
      (state, [{(Kaitai_schema_ground.Attr.float ~id) with valid}])
  | Bytes (`Fixed n, _) ->
      (state, [Kaitai_schema_ground.Attr.bytes ~id (Fixed n)])
  | Bytes (`Variable, _) ->
      (state, [Kaitai_schema_ground.Attr.bytes ~id Variable])
  | Dynamic_size
      {kind = `Uint8; encoding = {encoding = Bytes (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint8 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic8])
  | Dynamic_size
      {kind = `Uint16; encoding = {encoding = Bytes (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint16 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic16])
  | Dynamic_size
      {kind = `Uint30; encoding = {encoding = Bytes (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint30 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic30])
  | String (`Fixed n, _) ->
      (state, [Kaitai_schema_ground.Attr.string ~id (Fixed n)])
  | String (`Variable, _) ->
      (state, [Kaitai_schema_ground.Attr.string ~id Variable])
  | Dynamic_size
      {kind = `Uint8; encoding = {encoding = String (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint8 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic8])
  | Dynamic_size
      {kind = `Uint16; encoding = {encoding = String (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint16 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic16])
  | Dynamic_size
      {kind = `Uint30; encoding = {encoding = String (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint30 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic30])
  | Bigstring (`Fixed n, _) ->
      (state, [Kaitai_schema_ground.Attr.string ~id (Fixed n)])
  | Bigstring (`Variable, _) ->
      (state, [Kaitai_schema_ground.Attr.string ~id Variable])
  | Dynamic_size
      {kind = `Uint8; encoding = {encoding = Bigstring (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint8 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic8])
  | Dynamic_size
      {kind = `Uint16; encoding = {encoding = Bigstring (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint16 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic16])
  | Dynamic_size
      {kind = `Uint30; encoding = {encoding = Bigstring (`Variable, _); _}} ->
      Types.add state.types Kaitai_schema_ground.Type.bytes_dyn_uint30 ;
      (state, [Kaitai_schema_ground.Attr.bytes ~id Dynamic30])
  | Dynamic_size {kind; encoding = {encoding = Check_size {limit; encoding}; _}}
    ->
      let len_id = len_id_of_id id in
      let len_attr =
        Kaitai_schema_helpers.merge_valid
          (Kaitai_schema_ground.Attr.binary_length_kind ~id:len_id kind)
          (ValidationMax (Ast.IntNum limit))
      in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let state, attr =
        redirect
          state
          attrs
          (fun attr ->
            {attr with Kaitai.Types.AttrSpec.size = Some (Ast.Name len_id)})
          id
      in
      (state, [len_attr; attr])
  | Padded (encoding, pad) ->
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let pad_attr =
        let id = id ^ "_padding" in
        let doc =
          {
            Kaitai_schema_helpers.default_doc_spec with
            summary = Some "This field is for padding, ignore";
          }
        in
        {(Kaitai_schema_ground.Attr.bytes ~id (Fixed pad)) with doc}
      in
      (state, attrs @ [pad_attr])
  | N ->
      Types.add state.types Kaitai_schema_ground.Type.n_chunk ;
      Types.add state.types Kaitai_schema_ground.Type.n ;
      (state, [Kaitai_schema_ground.Attr.n ~id])
  | Z ->
      Types.add state.types Kaitai_schema_ground.Type.n_chunk ;
      Types.add state.types Kaitai_schema_ground.Type.z ;
      (state, [Kaitai_schema_ground.Attr.z ~id])
  | Conv {encoding; _} -> seq_field_of_data_encoding state encoding id
  | Tup _ ->
      (* single-field tup *)
      let tid_gen =
        let already_called = ref false in
        fun () ->
          if !already_called then
            raise (Invalid_argument "multiple fields inside a single-field tup") ;
          already_called := true ;
          id
      in
      seq_field_of_tups state tid_gen encoding
  | Tups _ ->
      (* multi-field tup *)
      let tid_gen = Kaitai_schema_helpers.mk_tid_gen id in
      seq_field_of_tups state tid_gen encoding
  | List {length_limit; length_encoding; elts} ->
      seq_field_of_collection state length_limit length_encoding elts id
  | Array {length_limit; length_encoding; elts} ->
      seq_field_of_collection state length_limit length_encoding elts id
  | Obj f -> seq_field_of_field state f
  | Objs {kind = _; left; right} ->
      let state, left = seq_field_of_data_encoding state left id in
      let state, right = seq_field_of_data_encoding state right id in
      let seq = left @ right in
      (state, seq)
  | Union {kind = _; tag_size; tagged_cases = _; match_case = _; cases} ->
      seq_field_of_union state tag_size cases id
  | Dynamic_size {kind; encoding} ->
      let len_id = len_id_of_id id in
      let len_attr =
        Kaitai_schema_ground.Attr.binary_length_kind ~id:len_id kind
      in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let state, attr =
        redirect
          state
          attrs
          (fun attr -> {attr with size = Some (Ast.Name len_id)})
          id
      in
      (state, [len_attr; attr])
  | Splitted {encoding; json_encoding = _; is_obj = _; is_tup = _} ->
      seq_field_of_data_encoding state encoding id
  | Describe {encoding; id; description; title} ->
      let id = escape_id id in
      let summary = summary ~title ~description in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let state, attr =
        redirect
          state
          attrs
          (fun attr -> Kaitai_schema_helpers.merge_summaries attr summary)
          id
      in
      (state, [attr])
  | Check_size {limit = _; encoding} ->
      (* TODO: Add a guard for check size.*)
      seq_field_of_data_encoding state encoding id
  | Delayed mk ->
      (* TODO: once data-encoding is monorepoed: remove delayed and have "cached" *)
      let e = mk () in
      seq_field_of_data_encoding state e id
  | Mu {name; title; description; fix; kind = _} ->
      let summary = summary ~title ~description in
      let name = escape_id name in
      if MuSet.mem name state.mus then
        (* This node was already visited, we just put a pointer. *)
        ( state,
          [
            {
              (Kaitai_schema_helpers.default_attr_spec ~id) with
              dataType = ComplexDataType (UserType name);
            };
          ] )
      else
        let state = {state with mus = MuSet.add name state.mus} in
        let fixed = fix whole_encoding in
        let state, attrs = seq_field_of_data_encoding state fixed name in
        let state, attr =
          redirect
            state
            attrs
            (fun attr -> Kaitai_schema_helpers.merge_summaries attr summary)
            name
        in
        (state, [attr])
  | String_enum (h, a) ->
      (* In kaitai, [id]s inside [EnumSpec] must be valid identifier and
         be unique for a given enum.  Here we:
          - use [escape_id] so that we have valid identifier.
         - try to preserve the original name when 2 escaped id collide.
         - find unique identifier by suffixing a number. *)
      let allocated_names =
        let t = Hashtbl.create 17 in
        Hashtbl.iter
          (fun _ (original_name, i) ->
            let name = escape_id original_name in
            if String.equal name original_name && not (Hashtbl.mem t name) then
              (* This name has is already a valid id. Let's reserve it. *)
              Hashtbl.add t name i)
          h ;
        t
      in
      let rec find_available_name ~prefix:name n =
        let name' = Printf.sprintf "%s_%d" name n in
        if Hashtbl.mem allocated_names name' then
          find_available_name ~prefix:name (succ n)
        else name'
      in
      let map =
        Hashtbl.to_seq_values h
        |> Seq.map (fun (original_name, i) ->
               (* [escape_id original_name] could fail because
                  [original_name] can be an arbitrary string. Let's only
                  revisit if we ever encounter the usecase. *)
               let name = escape_id original_name in
               let name =
                 match Hashtbl.find_opt allocated_names name with
                 | None ->
                     Hashtbl.add allocated_names name i ;
                     name
                 | Some j when i = j -> (* This name was reserved above *) name
                 | Some _ ->
                     let name' = find_available_name ~prefix:name 0 in
                     Hashtbl.add allocated_names name' i ;
                     name'
               in
               let doc =
                 DocSpec.
                   {
                     refs = [];
                     summary =
                       (if String.equal original_name name then None
                        else Some original_name);
                   }
               in
               (i, EnumValueSpec.{name; doc}))
        |> List.of_seq
        |> List.sort (fun (t1, _) (t2, _) -> compare t1 t2)
      in
      let enumspec = EnumSpec.{map} in
      let state = add_enum state (id, enumspec) in
      let dataType =
        DataType.NumericType
          (Int_type
             (match Binary_size.enum_size a with
             | `Uint8 -> Int1Type {signed = false}
             | `Uint16 ->
                 IntMultiType {signed = false; width = W2; endian = None}
             | `Uint30 ->
                 IntMultiType {signed = false; width = W4; endian = None}))
      in
      let attr =
        {
          (Kaitai_schema_helpers.default_attr_spec ~id) with
          dataType;
          enum = Some id;
        }
      in
      (state, [attr])

and seq_field_of_data_encoding :
    type a. state -> a Encoding.t -> string -> state * AttrSpec.t list =
 fun state whole_encoding id ->
  match
    AnyEncoding.Tbl.find_opt state.extern (AnyEncoding.pack whole_encoding)
  with
  | Some name ->
      let name = escape_id name in
      let state = {state with imports = StringSet.add name state.imports} in
      ( state,
        [
          {
            (Kaitai_schema_helpers.default_attr_spec ~id:(escape_id id)) with
            dataType = DataType.(ComplexDataType (UserType name));
          };
        ] )
  | None -> seq_field_of_data_encoding0 state whole_encoding id

and seq_field_of_tups :
    type a.
    state ->
    Kaitai_schema_helpers.tid_gen ->
    a Encoding.desc ->
    state * AttrSpec.t list =
 fun state tid_gen d ->
  match d with
  | Tup {encoding = Tup _ as e; json_encoding = _} ->
      seq_field_of_tups state tid_gen e
  | Tup {encoding = Tups _ as e; json_encoding = _} ->
      seq_field_of_tups state tid_gen e
  | Tup e ->
      let id = tid_gen () in
      let state, attrs = seq_field_of_data_encoding state e id in
      let state, attrs =
        match attrs with
        | [] -> (state, [])
        | [attr] ->
            if attr.id = id then (state, attrs)
            else
              (* [id] was over-ridden by a [Describe] or other construct, we
                 restore it here to guarantee names are unique. *)
              ( state,
                [
                  Kaitai_schema_helpers.merge_summaries
                    {attr with id}
                    (Some attr.id);
                ] )
        | _ :: _ ->
            let state, attr = redirect state attrs Fun.id id in
            (state, [attr])
      in
      (state, attrs)
  | Tups {kind = _; left; right} ->
      let state, left = seq_field_of_tups state tid_gen left.encoding in
      let state, right = seq_field_of_tups state tid_gen right.encoding in
      let seq = left @ right in
      (state, seq)
  | _ -> failwith "Non-tup(s) inside a tups"

and seq_field_of_field :
    type a. state -> a Encoding.field -> state * AttrSpec.t list =
 fun state f ->
  match f with
  | Req {name; encoding; title; description} ->
      let id = escape_id name in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let summary = summary ~title ~description in
      let state, attr_o =
        redirect_if_any
          state
          attrs
          (fun attr -> Kaitai_schema_helpers.merge_summaries attr summary)
          id
      in
      (state, Option.to_list attr_o)
  | Opt {name; kind = _; encoding; title; description} ->
      let cond_id = escape_id (name ^ "_tag") in
      let state = add_enum state Kaitai_schema_ground.Enum.bool in
      let cond_attr = Kaitai_schema_ground.Attr.bool ~id:cond_id in
      let cond =
        {
          Kaitai_schema_helpers.cond_no_cond with
          ifExpr =
            Some
              Ast.(
                Compare
                  {
                    left = Name cond_id;
                    ops = Eq;
                    right =
                      EnumByLabel
                        {
                          enumName = fst Kaitai_schema_ground.Enum.bool;
                          label = Kaitai_schema_ground.Enum.bool_true_name;
                          inType = Ast.empty_typeId;
                        };
                  });
        }
      in
      let id = escape_id name in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let summary = summary ~title ~description in
      let state, attr_o =
        redirect_if_any
          state
          attrs
          (fun attr ->
            {(Kaitai_schema_helpers.merge_summaries attr summary) with cond})
          id
      in
      (state, cond_attr :: Option.to_list attr_o)
  | Dft {name; encoding; default = _; title; description} ->
      (* NOTE: in binary format Dft is the same as Req *)
      let id = escape_id name in
      let state, attrs = seq_field_of_data_encoding state encoding id in
      let summary = summary ~title ~description in
      let state, attr_o =
        redirect_if_any
          state
          attrs
          (fun attr -> Kaitai_schema_helpers.merge_summaries attr summary)
          id
      in
      (state, Option.to_list attr_o)

and seq_field_of_union :
    type a.
    state ->
    Binary_size.tag_size ->
    a Encoding.case list ->
    string ->
    state * AttrSpec.t list =
 fun state tag_size cases id ->
  let tagged_cases : (int * string * string option * AnyEncoding.t) list =
    (* Some cases are JSON-only, we filter those out and we also get rid of
       parts we don't care about like injection and projection functions. *)
    List.filter_map
      (fun (Encoding.Case
             {title; tag; description; encoding; proj = _; inj = _}) ->
        Uint_option.fold
          ~none:None
          ~some:(fun tag ->
            Some (tag, escape_id title, description, AnyEncoding.pack encoding))
          tag)
      cases
  in
  let id = escape_id id in
  let tag_type : Kaitai.Types.DataType.int_type =
    match tag_size with
    | `Uint8 -> Int1Type {signed = false}
    | `Uint16 -> IntMultiType {signed = false; width = W2; endian = None}
  in
  let tag_id = id ^ "_tag" in
  let tag_enum_map =
    List.map
      (fun (tag, id, description, _) ->
        ( tag,
          EnumValueSpec.
            {name = id; doc = DocSpec.{refs = []; summary = description}} ))
      tagged_cases
    |> List.sort (fun (t1, _) (t2, _) -> compare t1 t2)
  in
  let tag_enum = EnumSpec.{map = tag_enum_map} in
  let state = add_enum state (tag_id, tag_enum) in
  let tag_attr =
    {
      (Kaitai_schema_helpers.default_attr_spec ~id:tag_id) with
      dataType = DataType.(NumericType (Int_type tag_type));
      enum = Some tag_id;
    }
  in
  let state, payload_attrs =
    List.fold_left
      (fun (state, payload_attrs)
           (_, case_id, _, AnyEncoding.AnyEncoding encoding) ->
        let state, attrs = seq_field_of_data_encoding state encoding case_id in
        match attrs with
        | [] -> (state, payload_attrs)
        | _ :: _ as attrs ->
            let state, attr =
              redirect_if_many
                state
                attrs
                (fun attr ->
                  {
                    attr with
                    cond =
                      {
                        Kaitai_schema_helpers.cond_no_cond with
                        ifExpr =
                          Some
                            (Compare
                               {
                                 left = Name tag_id;
                                 ops = Eq;
                                 right =
                                   EnumByLabel
                                     {
                                       enumName = tag_id;
                                       label = case_id;
                                       inType = Ast.empty_typeId;
                                     };
                               });
                      };
                  })
                case_id
            in
            (state, attr :: payload_attrs))
      (state, [])
      tagged_cases
  in
  let payload_attrs = List.rev payload_attrs in
  (state, tag_attr :: payload_attrs)

and seq_field_of_collection :
    type a.
    state ->
    Encoding.limit ->
    int Encoding.encoding option ->
    a Encoding.encoding ->
    string ->
    state * AttrSpec.t list =
 fun state length_limit length_encoding elts id ->
  match (length_limit, length_encoding, elts) with
  | At_most max_length, Some le, elts ->
      (* Kaitai recommend to use the [num_] prefix *)
      let length_id = "num_" ^ id in
      let state, length_attrs = seq_field_of_data_encoding state le length_id in
      let length_attr =
        match length_attrs with
        | [] -> assert false
        | [attr] ->
            Kaitai_schema_helpers.merge_valid
              attr
              (ValidationSpec.ValidationMax (Ast.IntNum max_length))
        | _ :: _ :: _ ->
            (* TODO: Big number length size not yet supported. We expect
                     [`Uint30/16/8] to produce only one attribute. *)
            failwith "Not supported (N-like header)"
      in
      let elt_id = id ^ "_elt" in
      let state, attrs = seq_field_of_data_encoding state elts elt_id in
      let state, attr =
        (* We do uncoditional redirect because there can be issues where the
           [size] of elements and the [size] of the list get mixed up.
           TODO: redirect on (a) multiple attrs and (b) single attr with [size] *)
        redirect
          state
          attrs
          (fun attr ->
            {
              attr with
              cond =
                {
                  Kaitai_schema_helpers.cond_no_cond with
                  repeat = RepeatExpr (Ast.Name length_id);
                };
            })
          (id ^ "_entries")
      in
      (state, [length_attr; attr])
  | (Exactly _ | No_limit), Some _, _ ->
      (* The same [assert false] exists in the de/serialisation functions of
         [data_encoding]. This specific case is rejected by data-encoding
         because the length of the list is both known statically and determined
         dynamically by a header which is a waste of space. *)
      assert false
  | length_limit, None, elts ->
      let elt_id = id ^ "_elt" in
      let state, attrs = seq_field_of_data_encoding state elts elt_id in
      let state, attr =
        redirect
          state
          attrs
          (fun attr ->
            match length_limit with
            | No_limit ->
                {
                  attr with
                  cond =
                    {Kaitai_schema_helpers.cond_no_cond with repeat = RepeatEos};
                }
            | At_most _max_length ->
                {
                  attr with
                  (* TODO: Add guard of length *)
                  cond =
                    {Kaitai_schema_helpers.cond_no_cond with repeat = RepeatEos};
                }
            | Exactly exact_length ->
                {
                  attr with
                  cond =
                    {
                      Kaitai_schema_helpers.cond_no_cond with
                      repeat = RepeatExpr (Ast.IntNum exact_length);
                    };
                })
          (id ^ "_entries")
      in
      (state, [attr])

let add_original_id_to_description ?description id =
  match description with
  | None -> "Encoding id: " ^ id
  | Some description -> "Encoding id: " ^ id ^ "\nDescription: " ^ description

let describe_as_kaitai :
    type a.
    id:string -> ?extern:string AnyEncoding.Tbl.t -> a Encoding.t -> ClassSpec.t
    =
 fun ~id ?(extern = AnyEncoding.Tbl.create 0) encoding ->
  let encoding_name = escape_id id in
  let extern = AnyEncoding.Tbl.copy extern in
  AnyEncoding.Tbl.remove extern (AnyEncoding.pack encoding) ;
  let state =
    {
      enums = [];
      types = Types.create ();
      mus = MuSet.empty;
      imports = StringSet.empty;
      extern;
    }
  in
  let sort l = List.sort (fun (t1, _) (t2, _) -> compare t1 t2) l in
  let set_name (spec : ClassSpec.t) =
    {spec with meta = {spec.meta with id = Some encoding_name}}
  in
  match encoding.encoding with
  | Describe {encoding; description; id = descrid; _} ->
      let description = add_original_id_to_description ?description id in
      let state, attrs = seq_field_of_data_encoding state encoding descrid in
      Kaitai_schema_helpers.class_spec_of_attrs
        ~description
        ~enums:(sort state.enums)
        ~types:(Types.to_list state.types |> sort)
        ~imports:(StringSet.elements state.imports)
        ~instances:[]
        attrs
      |> set_name
  | _ ->
      let description = add_original_id_to_description id in
      let state, attrs =
        seq_field_of_data_encoding state encoding encoding_name
      in
      Kaitai_schema_helpers.class_spec_of_attrs
        ~description
        ~enums:(sort state.enums)
        ~types:(Types.to_list state.types |> sort)
        ~imports:(StringSet.elements state.imports)
        ~instances:[]
        attrs
      |> set_name
