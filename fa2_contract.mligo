let index_address address =
  [%Michelson ({| { CONTRACT unit; IF_NONE {PUSH nat 0} {DROP; PUSH nat 10} } |} : address  -> nat )  ] address

(* Helper to convert bytes to nat *)

(* Helper to convert nat to string *)
let nat_to_string (n : nat) : string =
  let digit_to_string (d : nat) : string =
    if d = 0n then "0"
    else if d = 1n then "1"
    else if d = 2n then "2"
    else if d = 3n then "3"
    else if d = 4n then "4"
    else if d = 5n then "5"
    else if d = 6n then "6"
    else if d = 7n then "7"
    else if d = 8n then "8"
    else if d = 9n then "9"
    else "?"
  in
  let rec aux (n : nat) (acc : string) : string =
    if n < 10n then (digit_to_string n) ^ acc
    else aux (n / 10n) ((digit_to_string (n mod 10n)) ^ acc)
  in
  if n = 0n then "0" else aux n ""


(* A "page" is a single bytes value that compactly stores the owners of multiple tokens.
   This avoids the storage cost of creating a new big_map entry for every token. *)
type page = bytes
(* Each page will store this many token entries. 1024 entries * 4 bytes/entry = 4096 bytes per page. *)
let default_page_size : nat = 1024n

(* Ensures that the bytes representation of the owner's compressed address is exactly 4 bytes long. *)
let pad_bytes value =
    if (Bytes.size value) = 4n then value else
    if (Bytes.size value) = 0n then Bytes.concat value 0x00000000 else
    if (Bytes.size value) = 1n then Bytes.concat value 0x000000 else
    if (Bytes.size value) = 2n then Bytes.concat value 0x0000 else
    if (Bytes.size value) = 3n then Bytes.concat value 0x00 else
      failwith "Value too long, must be 4 bytes or less"


(* Retrieves the 4-byte owner information for a token from a specific page.
   It calculates the position in the bytes and slices it. *)
let get_in_page (page : bytes) (index : nat) : bytes option =
  let page_size = Bytes.size page in
  let start = index * 4n in

  if start >= page_size then None
  else if page_size mod 4n <> 0n then failwith "CORRUPTED_PAGE_SIZE"
  else if start + 4n > page_size then failwith "SLICE_OUT_OF_BOUNDS_IN_PAGE"
  else
    Some (Bytes.slice start 4n page)

(* Updates the 4-byte owner information for a token on a specific page. *)
let update_in_page (page : bytes) (index : nat) (value : bytes) : bytes =
  let page_size = Bytes.size page in
  if Bytes.size value <> 4n then failwith "UPDATE_VALUE_INVALID_SIZE"
  else if page_size mod 4n <> 0n then failwith "UPDATE_PAGE_CORRUPTED_SIZE"
  else
    let start = index * 4n in
    let end_ = start + 4n in
    if start >= page_size then failwith "UPDATE_INDEX_OUT_OF_BOUNDS"
    else if end_ > page_size then failwith "UPDATE_SLICE_OUT_OF_BOUNDS"
    else
      let prefix = if start = 0n then 0x else Bytes.slice 0n start page in
      if end_ = page_size then
        Bytes.concat prefix value
      else
        let suffix_length = match is_nat (page_size - end_) with
          | Some len -> len
          | None -> failwith "Invalid page size" in
        let suffix = Bytes.slice end_ suffix_length page in
        Bytes.concats [prefix; value; suffix]

let append_in_page (page: bytes ) (index : nat) (value : bytes) : bytes  =
    let page_size = Bytes.size page in
    if index * 4n <> page_size then failwith (index,page_size)
  else
    Bytes.concat page value

(* Writes a token's owner data to a page. If the position is outside the current
   page boundary, it pads the page with empty bytes until it's large enough. *)
let set_token_in_page (page : bytes) (index : nat) (value : bytes) : bytes =
  if Bytes.size value <> 4n then failwith "SET_TOKEN_VALUE_INVALID_SIZE"
  else
    let target_size = (index + 1n) * 4n in
    let current_size = Bytes.size page in
    let page_padded =
      if current_size < target_size then
        let padding_needed = target_size - current_size in
        let rec create_padding (n : nat) (acc : bytes) : bytes =
          if n = 0n then acc
          else create_padding (Option.value_with_error "Negative padding" (is_nat (n - 4n))) (Bytes.concat acc 0x00000000)
        in
        Bytes.concat page (create_padding (Option.value_with_error "Negative padding needed" (is_nat padding_needed)) 0x)
      else page
    in
    update_in_page page_padded index value

type storage = {
  metadata : (string, bytes) big_map;
  (* The core of the paged storage system. Maps a page number to the page content. *)
  pages : (nat, page) big_map;
  (* The ID of the most recently updated page. *)
  latest_page : nat ;
  (* The total number of tokens ever minted (acts as the next token_id). *)
  internal_counter: nat;
  token_in_page : nat;
  metadata_base_uri : bytes;
  operators : ((address * address * nat), unit) big_map;
  admins : address set;
}

let encode_nat (n : nat) : bytes =
  if n = 1n then 0x31
  else if n = 2n then 0x32
  else if n = 3n then 0x33
  else failwith 0x34

type operator_param =
  | Add_operator of address * nat
  | Remove_operator of address * nat

type balance_of_request = { owner : address; token_id : nat }
type balance_of_response = { request : balance_of_request; balance : nat }
type balance_of_param = { requests : balance_of_request list; callback : (balance_of_response list) contract }


type add_page_param = {
  new_token_counter : nat;
  page_id : nat;
  page_bytes : bytes;
}


type transfer_tx = {
  [@annot to_] to_ : address;
  [@annot token_id] token_id : nat;
  [@annot amount] amount : nat;
}

type transfer = {
  [@annot from_] from_ : address;
  [@annot txs] txs : transfer_tx list;
}

type balance_of_request = {
  [@annot owner] owner : address;
  [@annot token_id] token_id : nat;
}

type balance_of_response = {
  [@annot request] request : balance_of_request;
  [@annot balance] balance : nat;
}

type balance_of_param = {
  [@annot requests] requests : balance_of_request list;
  [@annot callback] callback : (balance_of_response list) contract;
}

type operator_param = {
  [@annot owner] owner : address;
  [@annot operator] operator : address;
  [@annot token_id] token_id : nat;
}

type update_operator =
  | [@annot add_operator]
    Add_operator of operator_param
  | [@annot remove_operator]
    Remove_operator of operator_param

type parameter =
  (* Admin-only minting entrypoint. *)
  | Mint_addresses_page of address list
  (* Admin-only entrypoint to add a pre-constructed page. *)
  | Add_page of add_page_param
  (* User-facing burn entrypoint. *)
  | Burn_token of nat
  | Burn_tokens of nat list
  (* FA2 standard entrypoints. *)
  | Transfer of transfer list
  | Balance_of of balance_of_param
  | Update_operators of update_operator list
  (* Admin-only management entrypoints. *)
  | Add_admin of address
  | Remove_admin of address
  (* Admin-only metadata entrypoints. *)
  | Set_metadata_base_uri of bytes
  | Set_contract_metadata_uri of bytes


let only_admin (store : storage) : unit =
  if not (Set.mem (Tezos.Next.get_source ()) store.admins) then (failwith "NOT_ADMIN" : unit)

let is_admin (address:address) (store : storage) : bool =
  Set.mem address store.admins

let add_admin (new_admin : address) (store : storage) : storage =
  let () = only_admin store in
  {store with admins = Set.add new_admin store.admins}

let remove_admin (admin : address) (store : storage) : storage =
  let () = only_admin store in
  {store with admins = Set.remove admin store.admins}

let update_operators (ops : update_operator list) (sender : address) (store : storage) : storage =
  let () = only_admin store in
  let rec aux (ops  : update_operator list) (store : storage) : storage =
    match ops with
    | [] -> store
    | op :: rest ->
      (match op with
        | Add_operator {owner = _; operator; token_id} ->
            let key = (sender, operator, token_id) in
            let operators = Big_map.add key () store.operators in
            aux rest {store with operators = operators}
        | Remove_operator {owner = _; operator; token_id} ->
            let key = (sender, operator, token_id) in
            let operators = Big_map.remove key store.operators in
            aux rest {store with operators = operators})
  in
  aux ops store

let set_metadata_base_uri (new_uri : bytes) (store : storage) : storage =
  let () = only_admin store in
  { store with metadata_base_uri = new_uri }

let set_contract_metadata_uri (new_uri : bytes) (store : storage) : storage =
  let () = only_admin store in
  { store with metadata = Big_map.add "" new_uri store.metadata }

type request = { owner:address; token_id : nat}

[@view]
let total_supply (token_id : nat) (store : storage) : nat =
  if token_id < store.internal_counter then 1n else 0n

[@view]
let all_tokens (_param : unit) (store : storage) : nat list =
  let rec generate_token_ids (current_id : nat) (max_id : nat) (acc : nat list) : nat list =
    if current_id >= max_id then acc
    else generate_token_ids (current_id + 1n) max_id (current_id :: acc)
  in
  (generate_token_ids 1n store.internal_counter [])

(* This function handles the core logic of adding a token to a page.
   If a token is the first of a new page, it stores the completed previous page
   and starts a new one. Otherwise, it just updates the current page. *)
let add_token_page ((token_id, revealed_address) : (nat*nat)) (current_page_with_id: nat * page) (store: storage) : storage * page =
  let (page_id, current_page) = current_page_with_id in
  let offset = token_id mod default_page_size in
  if offset = 0n && token_id <> 0n then
    (* This token is the first on a new page. The `current_page` variable holds the
       completed data for the *previous* page, which we now add to the `pages` big_map. *)
    let prev_page_id = Option.value_with_error "Negative Page ID" (is_nat (page_id - 1n)) in
    let store_with_page = { store with pages = Big_map.add prev_page_id current_page store.pages } in
    let new_page = set_token_in_page 0x offset (pad_bytes (bytes revealed_address)) in
    ({ store_with_page with internal_counter = store_with_page.internal_counter + 1n; latest_page = page_id }, new_page)
  else
    (* This token fits on an existing page. *)
    let new_page = set_token_in_page current_page offset (pad_bytes (bytes revealed_address)) in
    ({ store with internal_counter = store.internal_counter + 1n }, new_page)

let mint_addresses_page (addresses : address list) (store: storage) : operation list * storage =
  let () = only_admin store in
  let initial_token_id = store.internal_counter in
  let initial_page_id = initial_token_id / default_page_size in
  let last_page = match Big_map.find_opt store.latest_page store.pages with
    | Some page -> page
    | None -> 0x
  in
  let (final_store, final_page, final_page_id) = List.fold_left
    (fun ((current_store, current_page, _current_page_id), address : (storage*bytes*nat)*address) ->
      let token_id_for_mint = current_store.internal_counter in
      let page_id_for_mint = token_id_for_mint / default_page_size in
      let updated_store, new_page = add_token_page (token_id_for_mint, index_address address) (page_id_for_mint, current_page) current_store in
      (updated_store, new_page, page_id_for_mint))
    (store, last_page, initial_page_id)
    addresses
  in
  ([], { final_store with pages = Big_map.add final_page_id final_page final_store.pages;
                                  latest_page = final_page_id;
  })

let max (a:nat) b =
  if a > b then a else b

let add_page (param : add_page_param) (store : storage) : operation list * storage =
  let () = only_admin store in
  let page_id = param.page_id in
  let page_bytes = param.page_bytes in
  if Bytes.size page_bytes mod 4n <> 0n then
    (failwith "ADD_PAGE_INVALID_SIZE" : operation list * storage)
  else
    let pages = Big_map.add page_id page_bytes store.pages in
    ([], {store with pages = pages;
                internal_counter = param.new_token_counter;
                latest_page = max store.latest_page page_id})



let balance_of (param : balance_of_param) (store : storage) : operation list =
  let responses = List.map (fun (req : balance_of_request) ->
    let page_id = req.token_id / default_page_size in
    let balance =
      if req.token_id >= store.internal_counter then 0n
      else
        match Big_map.find_opt page_id store.pages with
        | None -> 0n
        | Some page ->
          let index_in_page = req.token_id mod default_page_size in
          (match get_in_page page index_in_page with
          | None -> 0n
          | Some token_owner_bytes ->
            let request_owner : nat  = index_address req.owner in
            let request_owner_bytes = pad_bytes (bytes request_owner) in
            if token_owner_bytes = request_owner_bytes then 1n else 0n)
    in
    { request = req; balance = balance }
  ) param.requests in
  [Tezos.Next.Operation.transaction responses 0tez param.callback]

let transfer ([@annot transfer] transfers : transfer list) (store : storage) : operation list * storage =
  let sender = Tezos.Next.get_sender () in
  List.fold_left (fun ((ops,store) , {from_; txs} : (operation list *storage) * transfer) ->
    List.fold_left (fun ((ops,store),{to_; token_id; amount} : ((operation list)  *storage) * transfer_tx) ->
      let is_operator () = Big_map.mem (from_, sender, token_id) store.operators in
      if amount <> 1n then
        (failwith "FA2_NFT_AMOUNT_INVALID" : operation list * storage)
      else if not ((sender = from_) or is_operator ()) then
        (failwith "FA2_NOT_OPERATOR" :operation list *  storage)
      else if token_id >= store.internal_counter then
        (failwith "FA2_TOKEN_UNDEFINED" : operation list * storage)
      else
        let page_id = token_id / default_page_size in
        match Big_map.find_opt page_id store.pages with
        | None -> (failwith "FA2_TOKEN_UNDEFINED")
        | Some page ->
            let index_in_page = token_id mod default_page_size in
            (match get_in_page page index_in_page with
            | None -> (failwith "FA2_TOKEN_UNDEFINED")
            | Some token_owner_bytes ->
              let from_revealed_nat : nat = index_address from_ in
                let from_owner_bytes = pad_bytes (bytes from_revealed_nat) in
                if token_owner_bytes <> from_owner_bytes then
                  failwith "FA2_INSUFFICIENT_BALANCE"
                else
                  let to_owner_nat : nat  = index_address from_  in
                  let to_owner_bytes = pad_bytes (bytes to_owner_nat) in
                  let new_page = update_in_page page index_in_page to_owner_bytes in
                  let new_pages = Big_map.add page_id new_page store.pages in
                  let emit_transfer_event  : operation = Tezos.Next.Operation.emit "%transfer" (from_,to_,token_id) in
                  (List.cons emit_transfer_event ops),{ store with pages = new_pages })
    ) (ops,store) txs
  ) ([],store) transfers

let burn_tokens (token_ids : nat list) (store : storage) : storage =
  let sender = Tezos.Next.get_sender () in
  let sender_revealed_nat : nat = index_address sender in
  List.fold_left (fun (store, token_id : storage * nat) ->
    if token_id >= store.internal_counter then failwith "FA2_TOKEN_UNDEFINED" else

    let page_id = token_id / default_page_size in
    match Big_map.find_opt page_id store.pages with
    | None -> failwith "FA2_TOKEN_UNDEFINED"
    | Some page ->
      let index_in_page = token_id mod default_page_size in
      (match get_in_page page index_in_page with
      | None -> failwith "FA2_TOKEN_UNDEFINED"
      | Some token_owner_bytes ->
        let sender_owner_bytes = pad_bytes (bytes sender_revealed_nat) in
        if token_owner_bytes <> sender_owner_bytes && not (is_admin sender store) then failwith "NOT_OWNER"
        else
          (* Burning is achieved by replacing the owner's data with empty bytes. *)
          let burned_value = 0x00000000 in
          let new_page = update_in_page page index_in_page burned_value in
          let new_pages = Big_map.add page_id new_page store.pages in
          { store with pages = new_pages })
  ) store token_ids


type token_metadata = {
  token_id : nat;
  token_info : (string, bytes) map;
}

[@view]
let token_metadata ([@annot token_id] token_id : nat) (store : storage) : token_metadata =
  let url = Bytes.concats [store.metadata_base_uri; encode_nat token_id; 0x2e6a736f6e] in
  let token_info = Map.literal [ ("", url) ] in
  { token_id; token_info }

[@entry]
let main (param : parameter) (store: storage) : operation list * storage =
  match param with
  | Mint_addresses_page (addresses) ->
    mint_addresses_page addresses store
  | Add_page add_page_param -> add_page add_page_param store
  | Burn_token (token_id) ->
    ([], burn_tokens [token_id] store)
  | Burn_tokens (token_ids) ->
    ([], burn_tokens token_ids store)
  | Transfer (transfers) ->
    ( transfer transfers store)
  | Balance_of (param) ->
    (balance_of param store, store)
  | Update_operators (ops) ->
    ([], update_operators ops (Tezos.Next.get_sender()) store)
  | Set_metadata_base_uri (new_uri) ->
    ([], set_metadata_base_uri new_uri store)
  | Set_contract_metadata_uri (new_uri) -> ([], set_contract_metadata_uri new_uri store)
  | Add_admin admin -> ([], add_admin admin store)
  | Remove_admin admin -> ([], remove_admin admin store)


let init_storage_gen (admins: address set) (metadata: bytes) : storage =
  {
    pages = Big_map.empty;
    internal_counter = 1n;
    latest_page = 0n;
    token_in_page = 0n;
    metadata_base_uri = 0x;
    operators = Big_map.empty;
    admins;
    metadata = Big_map.literal [("", metadata)];
  }

let init_storage : storage =
  init_storage_gen
    (Set.literal [("tz1R4EjaQqeBhBP2dztahpkzHTZ61PSssqkh" : address); ("tz1NiaviJwtMbpEcNqSP6neeoBYj8Brb3QPv" : address); ("tz3RacukKe72q5mQSjiQaoK3HvjcbZwKry9Q" : address); ("tz1TAmiugkCdptgd3BSzQsvRmEjszrZ5VrTq": address)])
    (0x68747470733a2f2f6372696d736f6e2d726561722d7370696465722d3332342e6d7970696e6174612e636c6f75642f697066732f6261666b72656963696f376e36786f6d6f67666e323766746a6f6479766272326e716d647472726b6f776f6a6169617965656d357767626c377469)
