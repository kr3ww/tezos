
(*
open Ppxlib
open Eth.Abi
open Ast_builder.Default

let debug = match Sys.getenv_opt "EFUNC_PPX_DEBUG" with
  | Some "true" | Some "1" -> true
  | _ -> false

let record_to_object ~loc ~self e = match e.pexp_desc with
  | Pexp_record (l, None) ->
    pexp_object ~loc @@ class_structure ~self:(ppat_any ~loc)
      ~fields:(List.map (fun (lid, e) ->
          pcf_method ~loc ({lid with txt = Longident.name lid.txt}, Public,
                           Cfk_concrete (Fresh, self#expression e))) l)
  | _ -> e

let rec type_of_component ~loc a : expression =
  let rec array a f  =
    match String.rindex_opt a.a_type '[' with
    | None -> f a
    | Some i when String.sub a.a_type 0 i = "bytes" -> f a
    | Some i ->
      let j = String.rindex a.a_type ']' in
      if j = i+1 then [%expr `array [%e array {a with a_type = String.sub a.a_type 0 i} f]]
      else [%expr `farray ([%e array {a with a_type = String.sub a.a_type 0 i} f], [%e eint ~loc (int_of_string (String.sub a.a_type (i+1) (j-i-1)))])] in
  match String.sub a.a_type 0 3 with
  | "int" -> array a @@ fun a ->
    [%expr `int [%e eint ~loc (int_of_string @@ String.sub a.a_type 3 (String.length a.a_type-3))]]
  | "uin" -> array a @@ fun a ->
    [%expr `uint [%e eint ~loc (int_of_string @@ String.sub a.a_type 4 (String.length a.a_type-4))]]
  | "boo" -> array a @@ fun _ -> [%expr `bool]
  | "add" -> array a @@ fun _ -> [%expr `address]
  | "fix" ->
    array a @@ fun a ->
    let i = String.rindex a.a_type 'x' in
    [%expr `fixed (
        [%e eint ~loc (int_of_string @@ String.sub a.a_type 5 (i-5))],
        [%e eint ~loc (int_of_string @@ String.sub a.a_type (i+1) (String.length a.a_type-i-1))])]
  | "ufi" ->
    array a @@ fun a ->
    let i = String.rindex a.a_type 'x' in
    [%expr `ufixed (
        [%e eint ~loc (int_of_string @@ String.sub a.a_type 6 (i-6))],
        [%e eint ~loc (int_of_string @@ String.sub a.a_type (i+1) (String.length a.a_type-i-1))])]
  | "byt" ->
    array a @@ fun a ->
    if a.a_type = "bytes" then [%expr `bytes]
    else [%expr `fbytes [%e eint ~loc (int_of_string @@ String.sub a.a_type 5 (String.length a.a_type-5))]]
  | "str" -> array a @@ fun _ -> [%expr `string]
  | "tup" -> array a @@ fun a ->
    [%expr `tuple [%e elist ~loc @@ List.map (type_of_component ~loc) a.a_components]]
  | s -> Location.raise_errorf ~loc "type %s not understood" s

let type_of_param ~loc ~input l =
  if input then elist ~loc @@ List.map (type_of_component ~loc) l
  else match l with
    | [ x ] ->
      if is_fixed x then type_of_component ~loc x
      else [%expr `tuple [[%e type_of_component ~loc x]]]
    | l -> [%expr `tuple [%e elist ~loc @@ List.map (type_of_component ~loc) l]]

let rec fill_names l =
  let tuple = List.for_all (fun a -> a.a_name = "") l in
  List.mapi (fun i a ->
      let a_name =
        if a.a_name = "" && not tuple then "_" ^ string_of_int i
        else a.a_name in
      let a_components = fill_names a.a_components in
      {a with a_name; a_components}) l

let produce ~loc ~name ~name_ml l =
  let rec array f root a =
    match String.rindex_opt a.a_type '[' with
    | None -> f root a
    | Some i when String.sub a.a_type 0 i = "bytes" -> f root a
    | Some i ->
      [%expr `array (List.map (fun x -> [%e array f (evar ~loc "x") {a with a_type = String.sub a.a_type 0 i}]) [%e root])] in
  let rec aux root a =
    match String.sub a.a_type 0 3 with
    | "int" | "uin" | "fix" | "ufix" -> [%expr `int [%e root]]
    | "boo" -> [%expr `bool [%e root]]
    | "add" -> [%expr `address [%e root]]
    | "byt" -> [%expr `bytes [%e root]]
    | "str" -> [%expr `string [%e root]]
    | "tup" ->
      if List.for_all (fun a -> a.a_name = "") a.a_components then
        let l = List.mapi (fun i a ->
            let root = evar ~loc @@ "x" ^ (string_of_int i) in
            array aux root a) a.a_components in
        let p = ppat_tuple ~loc @@ List.mapi (fun i _ -> pvar ~loc @@ "x" ^ (string_of_int i)) a.a_components in
        [%expr
          let [%p p] = [%e root] in
          `array [%e elist ~loc l]]
      else
        let l = List.map (fun a ->
            let root = pexp_send ~loc root {txt=a.a_name; loc} in
            array aux root a) a.a_components in
        [%expr `array [%e elist ~loc l]]
    | _ -> Location.raise_errorf ~loc "type %s not understood" a.a_type in
  let tuple = List.for_all (fun a -> a.a_name = "") l in
  let root = evar ~loc "x" in
  let e_fv, p = match l with
    | [ a ] -> elist ~loc [array aux root a], pvar ~loc "x"
    | l ->
      if tuple then
        let l = List.mapi (fun i a ->
            let root = evar ~loc @@ "x" ^ (string_of_int i) in
            array aux root a) l in
        let p = ppat_tuple ~loc @@ List.mapi (fun i _ -> pvar ~loc @@ "x" ^ (string_of_int i)) l in
        elist ~loc l, p
      else
        let l = List.map (fun a ->
            let root = pexp_send ~loc root {txt=a.a_name; loc} in
            array aux root a) l in
        elist ~loc l, pvar ~loc "x" in
  let inputs = pexp_send ~loc (evar ~loc "self") {txt=name_ml^"_inputs";loc} in
  [%expr fun [%p p] ->
    Eth.Evm.encode ~name:[%e estring ~loc name] [%e inputs] [%e e_fv]]

let extract ~loc ~name l =
  let err root p e =
    [%expr match [%e root] with
      | [%p p] -> [%e e]
      | _ -> failwith "unexpected decoded type"] in
  let rec array f root a =
    match String.rindex_opt a.a_type '[' with
    | None -> f root a
    | Some i when String.sub a.a_type 0 i = "bytes" -> f root a
    | Some i ->
      let p = [%pat? `array l] in
      let e = [%expr List.map (fun x -> [%e array f (evar ~loc "x") {a with a_type = String.sub a.a_type 0 i}]) l] in
      err root p e in
  let rec aux root a =
    match String.sub a.a_type 0 3 with
    | "int" | "uin" | "fix" | "ufix" -> err root [%pat? `int x] [%expr x]
    | "boo" -> err root [%pat? `bool x] [%expr x]
    | "add" -> err root [%pat? `address x] [%expr x]
    | "byt" -> err root [%pat? `bytes x] [%expr x]
    | "str" -> err root [%pat? `string x] [%expr x]
    | "tup" ->
      let p = [%pat? `array [%p plist ~loc
            (List.init (List.length a.a_components)
               (fun i -> pvar ~loc ("x"^string_of_int i)))]] in
      let tuple = List.for_all (fun a -> a.a_name = "") a.a_components in
      let e =
        if not tuple then
          let fields = List.mapi (fun i a ->
              let e = array aux (evar ~loc ("x"^string_of_int i)) a in
              pcf_method ~loc ({txt=a.a_name; loc}, Public, Cfk_concrete (Fresh, e))) a.a_components in
          pexp_object ~loc @@ class_structure ~self:[%pat? _]  ~fields
        else
          let l = List.mapi (fun i a ->
              array aux (evar ~loc ("x"^string_of_int i)) a) a.a_components in
          pexp_tuple ~loc l in
      err root p e
    | _ -> Location.raise_errorf ~loc "type %s not understood" a.a_type in
  let root = evar ~loc "x" in
  let e_fv = match l with
    | [ a ] -> array aux root a
    | l ->
      let tuple = List.for_all (fun a -> a.a_name = "") l in
      let p = [%pat? `array [%p plist ~loc (List.init (List.length l) (fun i -> pvar ~loc ("x"^string_of_int i)))]] in
      let e =
        if not tuple then
          let fields = List.mapi (fun i a ->
              let e = array aux (evar ~loc ("x"^string_of_int i)) a in
              pcf_method ~loc ({txt=a.a_name; loc}, Public, Cfk_concrete (Fresh, e))) l in
          pexp_object ~loc @@ class_structure ~self:[%pat? _]  ~fields
        else
          let l = List.mapi (fun i a ->
              array aux (evar ~loc ("x"^string_of_int i)) a) l in
          pexp_tuple ~loc l in
      [%expr match x with
        | [%p p] -> [%e e]
        | _ -> failwith "unexpected decoded type"] in
  [%expr fun b ->
    let x = Eth.Evm.decode
        [%e pexp_send ~loc (evar ~loc "self") {txt=name^"_outputs";loc}] b in
    [%e e_fv]]

let send ~loc ~name ~payable ~empty =
  let data_b, p =
    if empty then [%expr Eth.Evm.method_id ~name:[%e estring ~loc name] []], punit ~loc
    else eapply ~loc (pexp_send ~loc (evar ~loc "self") {txt="produce_"^name; loc}) [ evar ~loc "x" ],
         pvar ~loc "x" in
  if payable then
    [%expr
      fun ?base ?chain_id ?nonce ?gas_limit ?max_priority_fee
        ?max_fee ?value ?access_list ~sk ?dst [%p p] ->
        let data = Eth.B [%e data_b] in
        let ti = Eth.ti ?chain_id ?nonce ?gas_limit ?max_priority_fee ?max_fee ?value ?access_list ~data dst in
        Eth.send ?base ~sk ti]
  else
    [%expr
      fun ?base ?chain_id ?nonce ?gas_limit ?max_priority_fee
        ?max_fee ?access_list ~sk ?dst [%p p] ->
        let data = Eth.B [%e data_b] in
        let ti = Eth.ti ?chain_id ?nonce ?gas_limit ?max_priority_fee ?max_fee ?access_list ~data dst in
        Eth.send ?base ~sk ti]

let call ~loc ~name ~empty =
  let data_b, p =
    if empty then [%expr Eth.Evm.method_id ~name:[%e estring ~loc name] []], punit ~loc
    else eapply ~loc (pexp_send ~loc (evar ~loc "self") {txt="produce_"^name; loc}) [ evar ~loc "x" ],
         pvar ~loc "x" in
  [%expr
    fun ?base ?chain_id ?nonce ?gas_limit ?max_priority_fee
      ?max_fee ?value ?access_list ?level ?src ?dst [%p p] ->
      let data = Eth.B [%e data_b] in
      let ti = Eth.ti ?chain_id ?nonce ?gas_limit ?max_priority_fee
          ?max_fee ?value ?access_list ~data dst in
      Fun.flip Lwt.map (Eth.call ?base ?level ?src ti) @@ function
      | Ok (`bytes b) -> Ok ([%e pexp_send ~loc (evar ~loc "self") {txt="extract_"^name; loc}] b)
      | Ok _ -> failwith "expected bytes"
      | Error e -> Error e]

let event ~loc ~name ~name_ml ~anonymous ~n ~indexed =
  if n <> 0 then
    let types =
      [%expr List.combine [%e pexp_send ~loc (evar ~loc "self") {txt=name_ml^"_event_inputs"; loc}]
          [%e indexed]] in
    [%expr fun ?(values=[%e elist ~loc @@ List.init n (fun _ -> [%expr None])]) () ->
      { Eth.e_name = [%e estring ~loc name]; e_types = [%e types];
        e_values = values; e_anonymous = [%e ebool ~loc anonymous] }]
  else
    [%expr
      { Eth.e_name = [%e estring ~loc name]; e_types = [];
        e_values = []; e_anonymous = [%e ebool ~loc anonymous] }]

let filter ~loc ~name ~empty =
  if not empty then
    [%expr fun ?values () ->
      let e = [%e pexp_send ~loc (evar ~loc "self") {txt=name^"_event"; loc}] ?values () in
      let f, _, _ = Eth.Utils.event_filter e in
      f]
  else
    [%expr
      let f, _, _ = Eth.Utils.event_filter [%e pexp_send ~loc (evar ~loc "self") {txt=name^"_event"; loc}] in
      f]

let listen ~loc ~name ~empty =
  if not empty then
    [%expr fun ?base ?from ~to_ ?addresses ?values () ->
      let e = [%e pexp_send ~loc (evar ~loc "self") {txt=name^"_event"; loc}] ?values () in
      Eth.events ?base ?from ?to_ ?addresses e]
  else
    [%expr fun ?base ?from ~to_ ?addresses () ->
      let e = [%e pexp_send ~loc (evar ~loc "self") {txt=name^"_event"; loc}] in
      Eth.events ?base ?from ?to_ ?addresses e]

let process_abi ~loc f =
  let ic = open_in f in
  let s = really_input_string ic (in_channel_length ic) in
  close_in ic;
  let abi = EzEncoding.destruct (Json_encoding.list abi_element_enc) s in
  let aux l name =
    let name = String.uncapitalize_ascii name in
    match List.assoc_opt name l with
    | None -> name, (name, 1) :: l
    | Some i -> name^"_"^string_of_int i, (name, i+1) :: List.remove_assoc name l in
  let fields, _ = List.fold_left (fun (acc, names)  -> function
      | Function {inputs; outputs; name; mutability; _} ->
        let name_ml, names = aux names name in
        let inputs = fill_names inputs in
        let outputs = fill_names outputs in
        let n = List.length inputs in
        let inputs =
          if n <> 0 then
            let inputs_t = type_of_param ~loc ~input:true inputs in
            let p = produce ~loc ~name ~name_ml inputs in [
              pcf_method ~loc ({txt=name_ml^"_inputs"; loc}, Public, Cfk_concrete (Fresh, inputs_t));
              pcf_method ~loc ({txt="produce_"^name_ml; loc}, Public, Cfk_concrete (Fresh, p));
            ]
          else [] in
        let outputs, empty_output =
          if List.length outputs <> 0 then
            let outputs_t = type_of_param ~loc ~input:false outputs in
            let extract = extract ~loc ~name:name_ml outputs in [
              pcf_method ~loc ({txt=name_ml^"_outputs"; loc}, Public, Cfk_concrete (Fresh, outputs_t));
              pcf_method ~loc ({txt="extract_"^name_ml; loc}, Public, Cfk_concrete (Fresh, extract));
            ], false
          else [], true in
        let op = match mutability with
          | `view when not empty_output -> [ pcf_method ~loc ({txt=name_ml; loc}, Public, Cfk_concrete (Fresh, call ~loc ~name:name_ml ~empty:(n=0))) ]
          | `payable -> [ pcf_method ~loc ({txt=name_ml; loc}, Public, Cfk_concrete (Fresh, send ~loc ~name:name_ml ~empty:(n=0) ~payable:true)) ]
          | `nonpayable -> [ pcf_method ~loc ({txt=name_ml; loc}, Public, Cfk_concrete (Fresh, send ~loc ~name:name_ml ~empty:(n=0) ~payable:false)) ]
          | _ -> [] in
        acc @ inputs @ outputs @ op, names
      | Event {name; inputs; anonymous } ->
        let name_ml, names = aux names name in
        let indexed = elist ~loc @@ List.map (fun a -> ebool ~loc a.a_indexed) inputs in
        let n = List.length inputs in
        let inputs =
          if n <> 0 then
            let inputs_t = type_of_param ~loc ~input:true inputs in [
              pcf_method ~loc ({txt=name_ml^"_event_inputs"; loc}, Public, Cfk_concrete (Fresh, inputs_t));
            ]
          else [] in
        let event = [
          pcf_method ~loc ({txt=name_ml^"_event"; loc}, Public, Cfk_concrete (Fresh, event ~loc ~name ~name_ml ~anonymous ~n ~indexed));
          pcf_method ~loc ({txt=name_ml^"_filter"; loc}, Public, Cfk_concrete (Fresh, filter ~loc ~name:name_ml ~empty:(n=0)));
          pcf_method ~loc ({txt="listen_"^name_ml; loc}, Public, Cfk_concrete (Fresh, listen ~loc ~name:name_ml ~empty:(n=0)))
        ] in
        acc @ inputs @ event, names
      | _ -> acc, names) ([], []) abi in
  let e = pexp_object ~loc @@ class_structure ~self:[%pat? self] ~fields in
  if debug then Format.eprintf "%s\n@." @@ Pprintast.string_of_expression e;
  e

let transform =
  object(self)
    inherit Ast_traverse.map as super
    method! expression e = match e.pexp_desc with
      | Pexp_extension ({txt="abi"; _}, PStr [ {pstr_desc=Pstr_eval ({pexp_desc=Pexp_constant (Pconst_string (s, _, _)); _}, _); _} ]) ->
        let dir_path = Filename.concat (Sys.getenv "PWD") (Filename.dirname e.pexp_loc.loc_start.pos_fname) in
        let file = if Filename.is_relative s then (Filename.concat dir_path s) else s in
        Ast_helper.with_default_loc e.pexp_loc @@ fun () ->
        process_abi ~loc:e.pexp_loc file
      | Pexp_apply ({pexp_desc=Pexp_ident {txt=Lident "~#"; _}; _}, [ Nolabel, e ]) ->
        Ast_helper.with_default_loc e.pexp_loc @@ fun () ->
        record_to_object ~loc:e.pexp_loc ~self e
      | _ -> super#expression e
  end

let () =
  Driver.register_transformation "efunc_ppx" ~impl:transform#structure
*)
