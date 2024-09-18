open Types

module ISet = Set.Make(Int)

let to_set0 s =
  let rec aux acc i j c =
    if j = 0 then acc
    else if c mod 2 = 1 then aux (ISet.add (i*8+8-j) acc) i (j-1) (c lsr 1)
    else aux acc i (j-1) (c lsr 1) in
  snd @@ String.fold_left (fun (i, acc) c ->
    let c = Char.code c in
    let acc = aux acc i 8 c in
    (i-1), acc) (0xff, ISet.empty) s

let to_set (b: b) =
  let s = Hex.to_string (`Hex (b :> string)) in
  to_set0 s

let add_entry0 s acc =
  let h = Crypto.keccak s in
  let aux s i =
    let c1 = Char.code @@ String.get s i in
    let c2 = Char.code @@ String.get s (i+1) in
    (c1 land 7) * 0x100 + c2 in
  let s = ISet.of_list @@ List.init 3 (fun i -> aux h (2*i)) in
  ISet.union acc s

let add_entry (b: b) acc =
  let s = Hex.to_string (`Hex (b :> string)) in
  add_entry0 s acc

let of_set0 s =
  String.init 0x100 @@ fun i ->
  Char.chr @@ fst @@ List.fold_left (fun (acc, r) j ->
    if ISet.mem ((0xff-i)*8+j) s then (acc lor r, r lsl 1)
    else (acc, r lsl 1)) (0, 1) @@ List.init 8 Fun.id

let of_set s =
  let x = of_set0 s in
  b @@ Hex.show @@ Hex.of_string x

let of_event ?address e =
  let acc = Option.fold ~none:ISet.empty ~some:(fun (a: address) -> add_entry (a :> b) ISet.empty) address in
  let acc =
    if e.e_anonymous then acc
    else add_entry (Evm.event_id ~name:e.e_name @@ List.map fst e.e_types) acc in
  List.fold_left (fun acc ((t, indexed), v) ->
    match indexed, v with
    | false, _ | _, None -> acc
    | _, Some v ->
      List.fold_left (fun acc v -> add_entry Evm.(of_rope @@ encode_value t v) acc)
        acc v)
    acc (List.combine e.e_types e.e_values)

let mem s b = ISet.subset s (to_set b)
