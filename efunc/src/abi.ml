type mutability = [ `pure | `view | `nonpayable | `payable ] [@enum]

type abi_param = {
  a_name: string;
  a_type: string;
  a_components: abi_param list; [@dft []]
  a_indexed: bool; [@dft false]
}

type abi_element =
  | Constructor of { inputs : abi_param list; mutability: mutability [@key "stateMutability"] } [@kind] [@kind_label "type"]
  | Fallback of (mutability [@wrap "stateMutability"]) [@kind] [@kind_label "type"]
  | Receive of (unit [@encoding Json_encoding.(obj1 (req "stateMutability" (constant "payable")))]) [@kind] [@kind_label "type"]
  | Function of { name: string; inputs: abi_param list; mutability: mutability; [@key "stateMutability"]
                  outputs: abi_param list } [@kind] [@kind_label "type"] [@ignore]
  | Event of { name: string; inputs: abi_param list; anonymous: bool } [@kind] [@kind_label "type"]


let is_fixed a =
  let array a  = match String.rindex_opt a.a_type '[' with
    | None -> true
    | Some i when String.sub a.a_type 0 i = "bytes" -> true
    | Some i -> String.get a.a_type (i+1) <> ']' in
  let rec aux a =
    match String.sub a.a_type 0 3 with
    | "int" | "uin" | "boo" | "add" | "fix" | "ufi" -> true && array a
    | "byt" -> a.a_type <> "bytes"
    | "str" -> false
    | "tup" -> List.for_all aux a.a_components
    | _ -> false in
  aux a
