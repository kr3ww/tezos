(** Clst_full_adapter — Bridge for the full whitepaper CLST model.

    Provides snapshot extraction, backend abstraction, and helpers
    for QCheck tests against the full model (variable R,
    frozen/finalize/release, reward, slash). *)

open Clst_full_model

(** ========== Operation type ========== *)

type full_op =
  | FOpDeposit of { sender : int ; amount : int64 }
  | FOpRedeem of { sender : int ; amount : int64 ; cycle : int }
  | FOpTransfer of { sender : int ; from_ : int ; to_ : int ; amount : int64 }
  | FOpReward of { amount : int64 }
  | FOpSlash of { p_num : int64 ; p_den : int64 }
  | FOpFinalize of { cycle : int }
  | FOpRelease of { amount : int64 }
  | FOpApprove of { owner : int ; spender : int ; is_increase : bool ; amount : int64 }
  | FOpUpdateOperator of { owner : int ; spender : int ; add : bool }
  | FOpExportTicket of { sender : int ; from_ : int ; amount : int64 }
  | FOpImportTicket of { to_ : int ; amount : int64 }
  | FOpRegisterDelegate
  | FOpUpdateDelegateParameters
  | FOpUnregisterDelegate
  | FOpImportTicketFromImplicit of { to_ : int ; amount : int64 }

let pp_full_op fmt = function
  | FOpDeposit { sender ; amount } ->
    Format.fprintf fmt "Deposit(sender=%d, amount=%Ld)" sender amount
  | FOpRedeem { sender ; amount ; cycle } ->
    Format.fprintf fmt "Redeem(sender=%d, amount=%Ld, cycle=%d)" sender amount
      cycle
  | FOpTransfer { sender ; from_ ; to_ ; amount } ->
    Format.fprintf fmt "Transfer(sender=%d, from=%d, to=%d, amount=%Ld)" sender
      from_ to_ amount
  | FOpReward { amount } ->
    Format.fprintf fmt "Reward(amount=%Ld)" amount
  | FOpSlash { p_num ; p_den } ->
    Format.fprintf fmt "Slash(%Ld/%Ld)" p_num p_den
  | FOpFinalize { cycle } ->
    Format.fprintf fmt "Finalize(cycle=%d)" cycle
  | FOpRelease { amount } ->
    Format.fprintf fmt "Release(amount=%Ld)" amount
  | FOpApprove { owner ; spender ; is_increase ; amount } ->
    Format.fprintf fmt "Approve(owner=%d, spender=%d, %s, amount=%Ld)"
      owner spender (if is_increase then "increase" else "decrease") amount
  | FOpUpdateOperator { owner ; spender ; add } ->
    Format.fprintf fmt "UpdateOperator(owner=%d, spender=%d, %s)"
      owner spender (if add then "add" else "remove")
  | FOpExportTicket { sender ; from_ ; amount } ->
    Format.fprintf fmt "ExportTicket(sender=%d, from=%d, amount=%Ld)" sender from_ amount
  | FOpImportTicket { to_ ; amount } ->
    Format.fprintf fmt "ImportTicket(to=%d, amount=%Ld)" to_ amount
  | FOpRegisterDelegate ->
    Format.fprintf fmt "RegisterDelegate"
  | FOpUpdateDelegateParameters ->
    Format.fprintf fmt "UpdateDelegateParameters"
  | FOpUnregisterDelegate ->
    Format.fprintf fmt "UnregisterDelegate"
  | FOpImportTicketFromImplicit { to_ ; amount } ->
    Format.fprintf fmt "ImportTicketFromImplicit(to=%d, amount=%Ld)" to_ amount

(** ========== Snapshot type ========== *)

(** Full model state snapshot for comparison. *)
type full_snapshot = {
  balances : (int * int64) list ;
  total_supply : int64 ;
  pool_tez : int64 ;
  frozen : (int * int64) list ;
  finalizable : int64 ;
  tickets : int64 ;
}

(** Snapshot-based observers. *)
let snap_get_balance addr snap =
  match List.assoc_opt addr snap.balances with
  | Some bal -> bal
  | None -> 0L

let snap_get_frozen cycle snap =
  match List.assoc_opt cycle snap.frozen with
  | Some amt -> amt
  | None -> 0L

(** Extract a snapshot from full model storage. *)
let snapshot_of_full (st : full_storage) : full_snapshot =
  let balances =
    AddrMap.fold (fun k v acc -> (k, v) :: acc) st.fst_ledger []
    |> List.sort (fun (a, _) (b, _) -> compare a b)
  in
  let frozen =
    AddrMap.fold (fun k v acc -> (k, v) :: acc) st.fst_frozen []
    |> List.sort (fun (a, _) (b, _) -> compare a b)
  in
  {
    balances ;
    total_supply = st.fst_total_supply ;
    pool_tez = st.fst_pool_tez ;
    frozen ;
    finalizable = st.fst_finalizable ;
    tickets = st.fst_tickets ;
  }

(** Pretty-print a full snapshot. *)
let pp_full_snapshot fmt snap =
  Format.fprintf fmt "@[<v>pool_tez: %Ld@," snap.pool_tez ;
  Format.fprintf fmt "total_supply: %Ld@," snap.total_supply ;
  Format.fprintf fmt "finalizable: %Ld@," snap.finalizable ;
  Format.fprintf fmt "tickets: %Ld@," snap.tickets ;
  Format.fprintf fmt "balances:@," ;
  List.iter
    (fun (addr, bal) -> Format.fprintf fmt "  addr_%d -> %Ld@," addr bal)
    snap.balances ;
  Format.fprintf fmt "frozen:@," ;
  List.iter
    (fun (cycle, amt) -> Format.fprintf fmt "  cycle_%d -> %Ld@," cycle amt)
    snap.frozen ;
  Format.fprintf fmt "@]"

(** Compare two full snapshots for equality. *)
let full_snapshots_equal s1 s2 =
  s1.total_supply = s2.total_supply
  && s1.pool_tez = s2.pool_tez
  && s1.finalizable = s2.finalizable
  && s1.tickets = s2.tickets
  && List.length s1.balances = List.length s2.balances
  && List.for_all2
       (fun (a1, b1) (a2, b2) -> a1 = a2 && b1 = b2)
       s1.balances s2.balances
  && List.length s1.frozen = List.length s2.frozen
  && List.for_all2
       (fun (a1, b1) (a2, b2) -> a1 = a2 && b1 = b2)
       s1.frozen s2.frozen

(** Compute ledger_sum for runtime conservation check. *)
let compute_ledger_sum_full (st : full_storage) : int64 =
  AddrMap.fold (fun _ bal acc -> Int64.add acc bal) st.fst_ledger 0L

(** Compute sum of all frozen buckets. *)
let compute_frozen_sum (st : full_storage) : int64 =
  AddrMap.fold (fun _ v acc -> Int64.add acc v) st.fst_frozen 0L

(** Make an empty full_storage. *)
let empty_full_storage : full_storage =
  {
    fst_ledger = AddrMap.empty ;
    fst_total_supply = 0L ;
    fst_pool_tez = 0L ;
    fst_frozen = AddrMap.empty ;
    fst_finalizable = 0L ;
    fst_allowances = AddrMap.empty ;
    fst_tickets = 0L ;
  }

(** ========== Backend abstraction ========== *)

(** Backend abstraction for dual-mode testing. *)
module type BACKEND = sig
  type t
  val empty : t
  val apply : t -> full_op -> t option
  val snapshot : t -> full_snapshot
end

(** Model backend: uses the extracted Rocq full model directly. *)
module Model_backend : BACKEND with type t = full_storage = struct
  type t = full_storage

  let empty = empty_full_storage

  let apply (st : t) (op : full_op) : t option =
    match op with
    | FOpDeposit { sender ; amount } ->
      if amount <= 0L then None
      else Some (full_deposit sender amount st)
    | FOpRedeem { sender ; amount ; cycle } ->
      if amount <= 0L then None
      else if st.fst_total_supply <= 0L then None
      else
        let bal = get_balance sender st.fst_ledger in
        if bal < amount then None
        else Some (full_redeem sender amount cycle st)
    | FOpTransfer { sender ; from_ ; to_ ; amount } ->
      let dest = { txd_to = to_ ; txd_token_id = 0 ; txd_amount = amount } in
      let item = { txi_from = from_ ; txi_txs = [dest] } in
      (match full_transfer_batch sender [item] 0L st with
      | Inl st' -> Some st'
      | Inr _ -> None)
    | FOpReward { amount } ->
      if amount <= 0L then None
      else Some (full_reward amount st)
    | FOpSlash { p_num ; p_den } ->
      if p_den <= 0L then None
      else if p_num < 0L || p_num > p_den then None
      else Some (full_slash p_num p_den st)
    | FOpFinalize { cycle } -> Some (full_finalize cycle st)
    | FOpRelease { amount } ->
      if amount < 0L || amount > st.fst_finalizable then None
      else Some (full_release amount st)
    | FOpApprove { owner ; spender ; is_increase ; amount } ->
      let d = if is_increase then Increase amount else Decrease amount in
      (match full_approve owner spender d st with
      | Inl st' -> Some st'
      | Inr _ -> None)
    | FOpUpdateOperator { owner ; spender ; add } ->
      Some (full_update_operator owner spender add st)
    | FOpExportTicket { sender ; from_ ; amount } ->
      (match full_export_ticket sender from_ amount st with
      | Inl st' -> Some st'
      | Inr _ -> None)
    | FOpImportTicket { to_ ; amount } ->
      (match full_import_ticket to_ amount st with
      | Inl st' -> Some st'
      | Inr _ -> None)
    | FOpRegisterDelegate -> Some (full_register_delegate st)
    | FOpUpdateDelegateParameters -> Some (full_update_delegate_parameters st)
    | FOpUnregisterDelegate -> Some (full_unregister_delegate st)
    | FOpImportTicketFromImplicit { to_ ; amount } ->
      (match full_import_ticket_from_implicit to_ amount st with
      | Inl st' -> Some st'
      | Inr _ -> None)

  let snapshot = snapshot_of_full
end

(** Product backend: runs two backends in parallel, compares snapshots
    at every step. Fails immediately on divergence with a diagnostic
    showing which op caused the mismatch and both snapshots. *)
module Make_product (A : BACKEND) (B : BACKEND) :
  BACKEND with type t = A.t * B.t = struct
  type t = A.t * B.t

  let empty = (A.empty, B.empty)

  let apply (sa, sb) op =
    match (A.apply sa op, B.apply sb op) with
    | (Some sa', Some sb') ->
      let snap_a = A.snapshot sa' in
      let snap_b = B.snapshot sb' in
      if not (full_snapshots_equal snap_a snap_b) then
        QCheck.Test.fail_reportf
          "Product backend divergence after %a:@.Backend A:@.%a@.Backend B:@.%a"
          pp_full_op op pp_full_snapshot snap_a pp_full_snapshot snap_b ;
      Some (sa', sb')
    | (None, None) -> None
    | (Some sa', None) ->
      QCheck.Test.fail_reportf
        "Product backend: A succeeded but B failed on %a@.A state:@.%a"
        pp_full_op op pp_full_snapshot (A.snapshot sa')
    | (None, Some sb') ->
      QCheck.Test.fail_reportf
        "Product backend: A failed but B succeeded on %a@.B state:@.%a"
        pp_full_op op pp_full_snapshot (B.snapshot sb')

  let snapshot (sa, _sb) = A.snapshot sa
end
