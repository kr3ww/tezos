
type address = int

type giver_kind =
| GiverSource
| GiverContainer of address

val giver_kind_rect : 'a1 -> (address -> 'a1) -> giver_kind -> 'a1

val giver_kind_rec : 'a1 -> (address -> 'a1) -> giver_kind -> 'a1

type receiver_kind =
| ReceiverSink
| ReceiverContainer of address

val receiver_kind_rect : 'a1 -> (address -> 'a1) -> receiver_kind -> 'a1

val receiver_kind_rec : 'a1 -> (address -> 'a1) -> receiver_kind -> 'a1

type ledger = (address * int) list

val ledger_get : ledger -> address -> int

val ledger_set : ledger -> address -> int -> ledger

val ledger_sum : ledger -> int

type token_error =
| InsufficientBalance of address * int * int
| NegativeAmount

val token_error_rect :
  (address -> int -> int -> 'a1) -> 'a1 -> token_error -> 'a1

val token_error_rec :
  (address -> int -> int -> 'a1) -> 'a1 -> token_error -> 'a1

type 'a tres = (token_error, 'a) tres_result

val tok_ok : 'a1 -> 'a1 tres

val tok_err : token_error -> 'a1 tres

val tok_bind : 'a1 tres -> ('a1 -> 'a2 tres) -> 'a2 tres

type token_state = { balances : ledger; total_supply : int }

val balances : token_state -> ledger

val total_supply : token_state -> int

val empty_state : token_state

val do_mint : token_state -> address -> int -> token_state tres

val do_burn : token_state -> address -> int -> token_state tres

val do_move : token_state -> address -> address -> int -> token_state tres

val transfer :
  token_state -> giver_kind -> receiver_kind -> int -> token_state tres

val do_spend : token_state -> address -> int -> token_state tres

val do_credit : token_state -> address -> int -> token_state tres

val spend_fold :
  token_state -> (address * int) list -> (token_state * int) tres

val do_transfer_n :
  token_state -> (address * int) list -> address -> token_state tres
