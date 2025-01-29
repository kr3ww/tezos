(* SPDX-CopyrightText 2025 Functori <contact@functori.com> *)

#include "./ticket_type.mligo"

type storage = {
  fast_withdrawal_contract: address;
  exchanger : address;
  withdrawal_id : nat;
  target : address;
  timestamp : timestamp;
  service_provider : address;
}

type payout_entry = {
  fast_withdrawal_contract: address;
  withdrawal_id : nat;
  ticket : tez_ticket;
  target : address;
  timestamp : timestamp;
  service_provider : address;
}

type payout_entry_proxy = {
  fast_withdrawal_contract: address;
  exchanger : address;
  withdrawal_id : nat;
  target : address;
  timestamp : timestamp;
  service_provider : address;
}

type return = operation list * storage

[@entry]
let payout_proxy ({fast_withdrawal_contract; exchanger; withdrawal_id; target; timestamp; service_provider} : payout_entry_proxy) (_storage: storage) : return =
  let amount = Tezos.get_amount () in
  let payout = Tezos.address (Tezos.self("%payout"): tez_ticket contract) in
  match Tezos.get_entrypoint_opt "%mint" exchanger with
  | None -> failwith "Invalid tez ticket contract"
  | Some contract ->
    let mint = Tezos.Next.Operation.transaction payout amount contract in
    let payout_storage = {fast_withdrawal_contract; exchanger; withdrawal_id; target; timestamp; service_provider} in
    [mint], payout_storage

[@entry]
let payout (ticket: tez_ticket) ({fast_withdrawal_contract; exchanger; withdrawal_id; target; timestamp; service_provider}: storage) : return =
  match Tezos.get_entrypoint_opt "%payout_withdrawal" fast_withdrawal_contract with
  | None -> failwith "Invalid entrypoint"
  | Some contract ->
      let payload = (withdrawal_id, (ticket, (target, (timestamp, service_provider)))) in
      [Tezos.Next.Operation.transaction payload 0mutez contract], {fast_withdrawal_contract; exchanger; withdrawal_id; target; timestamp; service_provider}
