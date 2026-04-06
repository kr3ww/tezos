
type address = int

type giver_kind =
| GiverSource
| GiverContainer of address

(** val giver_kind_rect : 'a1 -> (address -> 'a1) -> giver_kind -> 'a1 **)

let giver_kind_rect f f0 = function
| GiverSource -> f
| GiverContainer c -> f0 c

(** val giver_kind_rec : 'a1 -> (address -> 'a1) -> giver_kind -> 'a1 **)

let giver_kind_rec f f0 = function
| GiverSource -> f
| GiverContainer c -> f0 c

type receiver_kind =
| ReceiverSink
| ReceiverContainer of address

(** val receiver_kind_rect :
    'a1 -> (address -> 'a1) -> receiver_kind -> 'a1 **)

let receiver_kind_rect f f0 = function
| ReceiverSink -> f
| ReceiverContainer c -> f0 c

(** val receiver_kind_rec :
    'a1 -> (address -> 'a1) -> receiver_kind -> 'a1 **)

let receiver_kind_rec f f0 = function
| ReceiverSink -> f
| ReceiverContainer c -> f0 c

type ledger = (address * int) list

(** val ledger_get : ledger -> address -> int **)

let rec ledger_get l a =
  match l with
  | [] -> 0
  | p :: t -> let (k, v) = p in if (=) k a then v else ledger_get t a

(** val ledger_set : ledger -> address -> int -> ledger **)

let ledger_set l a v =
  (a, v) :: (List.filter (fun p -> (not) ((=) (fst p) a)) l)

(** val ledger_sum : ledger -> int **)

let ledger_sum l =
  (fun f a l -> List.fold_right f l a) (fun p acc -> (+) (snd p) acc) 0 l

type token_error =
| InsufficientBalance of address * int * int
| NegativeAmount

(** val token_error_rect :
    (address -> int -> int -> 'a1) -> 'a1 -> token_error -> 'a1 **)

let token_error_rect f f0 = function
| InsufficientBalance (a, bal, amount) -> f a bal amount
| NegativeAmount -> f0

(** val token_error_rec :
    (address -> int -> int -> 'a1) -> 'a1 -> token_error -> 'a1 **)

let token_error_rec f f0 = function
| InsufficientBalance (a, bal, amount) -> f a bal amount
| NegativeAmount -> f0

type 'a tres = (token_error, 'a) tres_result

(** val tok_ok : 'a1 -> 'a1 tres **)

let tok_ok x =
  Val x

(** val tok_err : token_error -> 'a1 tres **)

let tok_err e =
  Err e

(** val tok_bind : 'a1 tres -> ('a1 -> 'a2 tres) -> 'a2 tres **)

let tok_bind x f =
  match x with
  | Err e -> Err e
  | Val v -> f v

type token_state = { balances : ledger; total_supply : int }

(** val balances : token_state -> ledger **)

let balances t =
  t.balances

(** val total_supply : token_state -> int **)

let total_supply t =
  t.total_supply

(** val empty_state : token_state **)

let empty_state =
  { balances = []; total_supply = 0 }

(** val do_mint : token_state -> address -> int -> token_state tres **)

let do_mint st c amount =
  if (<) amount 0
  then tok_err NegativeAmount
  else tok_ok { balances =
         (ledger_set st.balances c ((+) (ledger_get st.balances c) amount));
         total_supply = ((+) st.total_supply amount) }

(** val do_burn : token_state -> address -> int -> token_state tres **)

let do_burn st c amount =
  if (<) amount 0
  then tok_err NegativeAmount
  else let bal = ledger_get st.balances c in
       if (<) bal amount
       then tok_err (InsufficientBalance (c, bal, amount))
       else tok_ok { balances = (ledger_set st.balances c ((-) bal amount));
              total_supply = ((-) st.total_supply amount) }

(** val do_move :
    token_state -> address -> address -> int -> token_state tres **)

let do_move st src dst amount =
  if (<) amount 0
  then tok_err NegativeAmount
  else let src_bal = ledger_get st.balances src in
       if (<) src_bal amount
       then tok_err (InsufficientBalance (src, src_bal, amount))
       else let l1 = ledger_set st.balances src ((-) src_bal amount) in
            let dst1 = ledger_get l1 dst in
            tok_ok { balances = (ledger_set l1 dst ((+) dst1 amount));
              total_supply = st.total_supply }

(** val transfer :
    token_state -> giver_kind -> receiver_kind -> int -> token_state tres **)

let transfer st g r amount =
  match g with
  | GiverSource ->
    (match r with
     | ReceiverSink ->
       if (<) amount 0 then tok_err NegativeAmount else tok_ok st
     | ReceiverContainer c -> do_mint st c amount)
  | GiverContainer s ->
    (match r with
     | ReceiverSink -> do_burn st s amount
     | ReceiverContainer d -> do_move st s d amount)

(** val do_spend : token_state -> address -> int -> token_state tres **)

let do_spend st c amount =
  if (<) amount 0
  then tok_err NegativeAmount
  else let bal = ledger_get st.balances c in
       if (<) bal amount
       then tok_err (InsufficientBalance (c, bal, amount))
       else tok_ok { balances = (ledger_set st.balances c ((-) bal amount));
              total_supply = st.total_supply }

(** val do_credit : token_state -> address -> int -> token_state tres **)

let do_credit st c amount =
  if (<) amount 0
  then tok_err NegativeAmount
  else tok_ok { balances =
         (ledger_set st.balances c ((+) (ledger_get st.balances c) amount));
         total_supply = st.total_supply }

(** val spend_fold :
    token_state -> (address * int) list -> (token_state * int) tres **)

let rec spend_fold st = function
| [] -> tok_ok (st, 0)
| p :: rest ->
  let (c, amt) = p in
  tok_bind (do_spend st c amt) (fun st1 ->
    tok_bind (spend_fold st1 rest) (fun pat ->
      let (st2, total) = pat in tok_ok (st2, ((+) amt total))))

(** val do_transfer_n :
    token_state -> (address * int) list -> address -> token_state tres **)

let do_transfer_n st givers receiver =
  let givers' = List.filter (fun p -> (not) ((=) (snd p) 0)) givers in
  (match givers' with
   | [] -> tok_ok st
   | _ :: _ ->
     tok_bind (spend_fold st givers') (fun pat ->
       let (st1, total) = pat in do_credit st1 receiver total))
