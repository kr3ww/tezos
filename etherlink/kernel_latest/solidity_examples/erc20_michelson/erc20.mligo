(*
 * ERC-20 token semantics, implemented in CameLIGO for the Michelson
 * runtime of Tezos X.
 *
 * Status: SCAFFOLD. Compilation against `ligo` not yet wired in.
 *
 * Design notes:
 *   - All mutating entrypoints are admin-gated (SENDER == admin).
 *     `admin` is set at origination to the KT1 alias of the EVM-side
 *     wrapper contract. Only the wrapper can mutate state; it is
 *     responsible for authenticating the actual EVM `msg.sender` and
 *     passing it explicitly as `from_`.
 *   - Balances and allowances are bigmaps keyed by KT1 alias (each
 *     EVM address gets a deterministic alias via the runtime gateway's
 *     `deriveAlias*` view methods).
 *   - `nat` is unbounded in Michelson, so no integer overflow concerns.
 *     The wrapper is responsible for clamping to `uint256` on the EVM
 *     read side if any consumer cares (in practice no real token
 *     supply approaches 2^256).
 *)

type transfer_param = {
  from_  : address;
  to_    : address;
  amount : nat;
}

type transfer_from_param = {
  spender : address;
  from_   : address;
  to_     : address;
  amount  : nat;
}

type approve_param = {
  owner   : address;
  spender : address;
  amount  : nat;
}

type mint_param = {
  to_    : address;
  amount : nat;
}

type burn_param = {
  from_  : address;
  amount : nat;
}

type metadata = {
  name     : string;
  symbol   : string;
  decimals : nat;
}

type storage = {
  balances     : (address, nat) big_map;
  allowances   : (address * address, nat) big_map;
  total_supply : nat;
  admin        : address;
  metadata     : metadata;
}

(* --- helpers ------------------------------------------------------- *)

let only_admin (s : storage) : unit =
  if Tezos.get_sender () <> s.admin
  then failwith "Tezos X ERC-20: only the wrapper can mutate state"

let get_balance (owner : address) (s : storage) : nat =
  match Big_map.find_opt owner s.balances with
  | Some b -> b
  | None   -> 0n

let get_allowance (owner : address) (spender : address) (s : storage) : nat =
  match Big_map.find_opt (owner, spender) s.allowances with
  | Some a -> a
  | None   -> 0n

let credit (account : address) (amount : nat)
           (balances : (address, nat) big_map)
           : (address, nat) big_map =
  let cur =
    match Big_map.find_opt account balances with
    | Some b -> b
    | None   -> 0n
  in
  Big_map.update account (Some (cur + amount)) balances

let debit (account : address) (amount : nat)
          (balances : (address, nat) big_map)
          : (address, nat) big_map =
  let cur =
    match Big_map.find_opt account balances with
    | Some b -> b
    | None   -> 0n
  in
  if cur < amount then failwith "Tezos X ERC-20: insufficient balance";
  Big_map.update account (Some (abs (cur - amount))) balances

(* --- entrypoints --------------------------------------------------- *)

[@entry]
let transfer (p : transfer_param) (s : storage)
             : operation list * storage =
  let () = only_admin s in
  let balances = debit p.from_ p.amount s.balances in
  let balances = credit p.to_ p.amount balances in
  ([], { s with balances = balances })

[@entry]
let approve (p : approve_param) (s : storage)
            : operation list * storage =
  let () = only_admin s in
  let allowances =
    Big_map.update (p.owner, p.spender) (Some p.amount) s.allowances
  in
  ([], { s with allowances = allowances })

[@entry]
let transfer_from (p : transfer_from_param) (s : storage)
                  : operation list * storage =
  let () = only_admin s in
  let allowed = get_allowance p.from_ p.spender s in
  if allowed < p.amount
  then failwith "Tezos X ERC-20: insufficient allowance";
  let allowances =
    Big_map.update
      (p.from_, p.spender)
      (Some (abs (allowed - p.amount)))
      s.allowances
  in
  let balances = debit p.from_ p.amount s.balances in
  let balances = credit p.to_ p.amount balances in
  ([], { s with balances = balances; allowances = allowances })

[@entry]
let mint (p : mint_param) (s : storage)
         : operation list * storage =
  let () = only_admin s in
  let balances = credit p.to_ p.amount s.balances in
  ([], { s with balances = balances;
                total_supply = s.total_supply + p.amount })

[@entry]
let burn (p : burn_param) (s : storage)
         : operation list * storage =
  let () = only_admin s in
  let balances = debit p.from_ p.amount s.balances in
  if s.total_supply < p.amount
  then failwith "Tezos X ERC-20: total_supply underflow";
  ([], { s with balances = balances;
                total_supply = abs (s.total_supply - p.amount) })

(* --- views (read-only, callable from EVM via callMichelsonView) ---- *)

[@view]
let balance_of (owner : address) (s : storage) : nat =
  get_balance owner s

[@view]
let allowance ((owner, spender) : address * address) (s : storage) : nat =
  get_allowance owner spender s

[@view]
let total_supply (() : unit) (s : storage) : nat =
  s.total_supply

[@view]
let token_metadata (() : unit) (s : storage) : metadata =
  s.metadata
