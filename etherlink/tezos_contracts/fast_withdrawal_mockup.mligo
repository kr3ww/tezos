(* SPDX-CopyrightText 2025 Functori <contact@functori.com> *)
(* SPDX-CopyrightText 2025 Nomadic Labs <contact@nomadic-labs.com> *)

#include "./ticket_type.mligo"

type payout = {
  amount: nat;
  timestamp: timestamp;
  payer: address;
  target: address;
  payload: bytes;
  l2_caller: bytes;
}

type storage = {
  exchanger: address;
  fa_exchanger: address; (* the address of the ticketer for FA tokens *)
  withdrawals : (nat, payout) big_map;
}

type withdrawal_entry = {
  withdrawal_id : nat;
  ticket : tez_ticket;
  timestamp : timestamp;
  target: address;
  payload: bytes;
  l2_caller: bytes;
}

type payout_entry = {
  withdrawal_id : nat;
  ticket : tez_ticket;
  target : address;
  timestamp : timestamp;
  payer : address;
  payload: bytes;
  l2_caller: bytes;
}

type return = operation list * storage

[@entry]
let payout_withdrawal ({withdrawal_id; ticket; target; timestamp; payer; payload; l2_caller} : payout_entry) (storage: storage) : return =
  let is_in_storage = Option.is_some (Big_map.find_opt withdrawal_id storage.withdrawals) in
  (* Ensure that the fast withdrawal was not already payed. *)
  if not is_in_storage then
    (* Update storage to record prepayment. *)
    let (ticketer, (ticket_contents, _ticket_amount)), ticket = Tezos.Next.Ticket.read ticket in
    let (_, (_, amount)), ticket = Tezos.Next.Ticket.read ticket in
    let updated_withdrawals = Big_map.add withdrawal_id {amount; timestamp; payer; target; payload; l2_caller} storage.withdrawals in
    let storage = { storage with withdrawals = updated_withdrawals } in
    if ticketer = storage.exchanger then
      (* call tez ticketer *)
      let () = match ticket_contents with
         | (_, Some _) -> failwith "Unexpected token metadata for tez withdrawal"
         | (a, None) -> if a = 0n then () else failwith "Bad token id for tez withdrawal"
      in
      let contract = match Tezos.get_entrypoint_opt "%burn" storage.exchanger with
         | None -> failwith "Invalid tez ticket contract"
         | Some contract -> contract
      in
      ([Tezos.Next.Operation.transaction (target, ticket) 0mutez contract], storage)
    else
      let contract = match Tezos.get_entrypoint_opt "%withdraw" storage.fa_exchanger with
        | None -> failwith "Invalid token ticket contract"
        | Some contract -> contract
      in
      ([Tezos.Next.Operation.transaction (target, ticket) 0mutez contract], storage)
  else
    failwith "The fast withdrawal was already payed"

   
[@entry]
let default ({ withdrawal_id; ticket; timestamp; target; payload; l2_caller} : withdrawal_entry) (storage: storage) : return =
  let (ticketer, (ticket_contents, ticket_amount)), ticket = Tezos.Next.Ticket.read ticket in
   let contract =
  if ticketer = storage.exchanger then
          let () = match ticket_contents with
            | (_, Some _) -> failwith "Unexpected token metadata for tez withdrawal"
            | (a, None) -> if a = 0n then () else failwith "Bad token id for tez withdrawal"
          in
           match Tezos.get_entrypoint_opt "%burn" storage.exchanger with
            | None -> failwith "Invalid tez ticket contract"
            | Some contract -> contract
   else
    match Tezos.get_entrypoint_opt "%withdraw" storage.fa_exchanger with
          | None -> failwith "Invalid token ticket contract"
          | Some contract -> contract
  in

   match Big_map.find_opt withdrawal_id storage.withdrawals with
    | None ->
      (* No advance payment found, send to the withdrawer. *)
      ([Tezos.Next.Operation.transaction (target, ticket) 0mutez contract], storage)
    | Some payout ->
      (* Check if the provider has prepaid. *)
       if payout.timestamp = timestamp && payout.amount = ticket_amount
         && payout.payload = payload && payout.l2_caller = l2_caller && payout.target = target then
        (* Everything matches, the withdrawal was payed, we send the amount
           to the payer. *)
        let updated_withdrawals = Big_map.remove withdrawal_id storage.withdrawals in
        let storage = { storage with withdrawals = updated_withdrawals } in
          ([Tezos.Next.Operation.transaction (payout.payer, ticket) 0mutez contract], storage)
      else
        ([Tezos.Next.Operation.transaction (target, ticket) 0mutez contract], storage)
