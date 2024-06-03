open Ethereum_types

type transaction_type = Legacy | Eip2930 | Eip1559

type transaction = {
  transaction_type : transaction_type;
  chain_id : quantity option;
  nonce : quantity;
  max_priority_fee_per_gas : quantity;
  max_fee_per_gas : quantity;
  gas_limit : quantity;
  to_ : address option;
  value : quantity;
  data : hash;
  access_list : unit list;
  v : quantity;
  r : hash;
  s : hash;
}

let pp_transaction_type fmt type_ =
  let open Format in
  match type_ with
  | Legacy -> fprintf fmt "Legacy"
  | Eip2930 -> fprintf fmt "Eip2930"
  | Eip1559 -> fprintf fmt "Eip1559"

let pp_transaction fmt
    {
      transaction_type;
      chain_id;
      nonce;
      max_priority_fee_per_gas;
      max_fee_per_gas;
      gas_limit;
      to_;
      value;
      data;
      access_list = _;
      v;
      r;
      s;
    } =
  let pp_option pp =
    Format.pp_print_option ~none:(fun fmt () -> Format.fprintf fmt "<none>") pp
  in
  let pp_qty fmt (Qty z) = Z.pp_print fmt z in
  Format.fprintf
    fmt
    "TransactionType: %a@.Chain_id: %a@.Nonce: %a@. Max_priority_fee_per_gas: \
     %a@. Max_fee_per_gas: %a@.Gas_limit: %a@.To: %a@.Value: %a@.Data: %a@.V: \
     %a@.R: %a@.S: %a"
    pp_transaction_type
    transaction_type
    (pp_option pp_qty)
    chain_id
    pp_qty
    nonce
    pp_qty
    max_priority_fee_per_gas
    pp_qty
    max_fee_per_gas
    pp_qty
    gas_limit
    (pp_option pp_address)
    to_
    pp_qty
    value
    pp_hash
    data
    pp_qty
    v
    pp_hash
    r
    pp_hash
    s

let decode_legacy : bytes -> transaction =
 fun bytes ->
  let open Rlp in
  match decode_exn bytes with
  | List
      [
        Value nonce;
        Value gas_price;
        Value gas_limit;
        Value to_;
        Value value;
        Value data;
        Value v;
        Value r;
        Value s;
      ] ->
      let nonce = decode_number_be nonce in
      let gas_limit = decode_number_be gas_limit in
      let gas_price = decode_number_be gas_price in
      let to_ = if to_ = Bytes.empty then None else Some (decode_address to_) in
      let value = decode_number_be value in
      let data = decode_hash data in
      let v = decode_number_be v in
      let pad_bytes_to_32 (input : bytes) : bytes =
        let input_len = Bytes.length input in
        let padded = Bytes.make 32 '\x00' in
        Bytes.blit input 0 padded (32 - input_len) input_len ;
        padded
      in
      let r = pad_bytes_to_32 r in
      let s = pad_bytes_to_32 s in
      let r = Hash (Hex (Hex.of_bytes r |> Hex.show)) in
      let s = Hash (Hex (Hex.of_bytes s |> Hex.show)) in
      let chain_id =
        let (Qty v) = v in
        let open Z in
        let chain_id =
          if v > of_int 36 then Some (div (v - of_int 35) (of_int 2))
          else if v = of_int 27 || v = of_int 28 then None
          else invalid_arg "Chain ID"
        in
        Option.map quantity_of_z chain_id
      in
      {
        transaction_type = Legacy;
        chain_id;
        nonce;
        max_priority_fee_per_gas = gas_price;
        max_fee_per_gas = gas_price;
        gas_limit;
        to_;
        value;
        data;
        access_list = [];
        v;
        r;
        s;
      }
  | _ -> assert false

let transaction_message : transaction -> bytes =
 fun {
       transaction_type = _;
       chain_id;
       nonce;
       max_priority_fee_per_gas = _;
       max_fee_per_gas;
       gas_limit;
       to_;
       value;
       data = Hash (Hex data);
       access_list = _;
       v = _;
       r = _;
       s = _;
     } ->
  let open Rlp in
  let rlp =
    let encode_qty (Qty z) = encode_z z in
    let nonce = encode_qty nonce in
    let max_fee_per_gas = encode_qty max_fee_per_gas in
    let gas_limit = encode_qty gas_limit in
    let to_ =
      match to_ with
      | Some (Address (Hex to_)) -> `Hex to_ |> Hex.to_bytes_exn
      | None -> Bytes.empty
    in
    let value = encode_qty value in
    let data = `Hex data |> Hex.to_bytes_exn in
    let chain_id =
      match chain_id with
      | Some chain_id -> encode_qty chain_id
      | None -> invalid_arg "Message with no chain id"
    in
    let r = Bytes.empty in
    let s = r in
    List
      [
        Value nonce;
        Value max_fee_per_gas;
        Value gas_limit;
        Value to_;
        Value value;
        Value data;
        Value chain_id;
        Value r;
        Value s;
      ]
  in
  let to_sign_bytes = encode rlp in
  let hash = Tezos_crypto.Hacl.Hash.Keccak_256.digest to_sign_bytes in
  hash

let transaction_to_object : transaction -> Ethereum_types.transaction_object =
 fun ({
        transaction_type = _;
        chain_id = _;
        nonce;
        max_priority_fee_per_gas = _;
        max_fee_per_gas;
        gas_limit;
        to_;
        value;
        data;
        access_list = _;
        v;
        r = Hash (Hex r_bytes) as r;
        s = Hash (Hex s_bytes) as s;
      } as transaction) ->
  let hash = transaction_message transaction in
  let parity (Qty z) =
    let buffer = Bytes.create 1 in
    Bytes.set buffer 0 (if Z.(z == of_int 2709) then '\000' else '\001') ;
    buffer
  in
  let sig_ =
    Bytes.concat
      Bytes.empty
      [
        `Hex r_bytes |> Hex.to_bytes_exn;
        `Hex s_bytes |> Hex.to_bytes_exn;
        parity v;
      ]
  in

  let caller =
    match Tezos_crypto.Signature.Secp256k1.recover sig_ hash with
    | Ok caller -> caller
    | Error _ -> invalid_arg "Invalid signature"
  in
  let from = Address (Hex (Hex.of_bytes caller |> Hex.show)) in
  let hash = Hash (Hex (Hex.of_bytes hash |> Hex.show)) in

  {
    blockHash = None;
    blockNumber = None;
    from;
    gas = gas_limit;
    gasPrice = max_fee_per_gas;
    hash;
    input = data;
    nonce;
    to_;
    transactionIndex = None;
    value;
    v;
    r;
    s;
  }

let decode_raw_transaction bytes =
  let transaction =
    match Bytes.get_uint8 bytes 0 with
    | 1 -> invalid_arg "No support for EIP2930"
    | 2 -> invalid_arg "No support for EIP1559"
    | _ ->
        Format.printf "Decoding legacy\n%!" ;
        decode_legacy bytes
  in
  transaction_to_object transaction

let is_valid bytes =
  Lwt_result_syntax.return (Either.Left (decode_raw_transaction bytes))
