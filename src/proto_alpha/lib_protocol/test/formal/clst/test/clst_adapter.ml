(** Clst_adapter — Bridge between extracted model types and proto_alpha types.

    Provides bidirectional conversion between the Rocq-extracted model
    and the proto_alpha CLST implementation types. *)

(** Address registry: bidirectional map between model [int] identifiers
    and concrete account names (for test display). *)

module AddrRegistry = struct
  let accounts = Hashtbl.create 16
  let reverse = Hashtbl.create 16
  let next_id = ref 0

  let register name =
    let id = !next_id in
    incr next_id ;
    Hashtbl.replace accounts id name ;
    Hashtbl.replace reverse name id ;
    id

  let name_of id =
    try Hashtbl.find accounts id with Not_found -> Printf.sprintf "addr_%d" id

  let reset () =
    Hashtbl.clear accounts ;
    Hashtbl.clear reverse ;
    next_id := 0
end

(** Model state snapshot for comparison. *)
type state_snapshot = {
  balances : (int * int64) list ;
  total_supply : int64 ;
}

(** Extract a snapshot from model storage. *)
let snapshot_of_model (st : Clst_model.storage) : state_snapshot =
  let ledger = st.st_ledger in
  let balances =
    Clst_model.AddrMap.fold
      (fun k v acc -> (k, v) :: acc)
      ledger
      []
    |> List.sort (fun (a, _) (b, _) -> compare a b)
  in
  { balances ; total_supply = st.st_total_supply }

(** Pretty-print a state snapshot. *)
let pp_snapshot fmt snap =
  Format.fprintf fmt "@[<v>total_supply: %Ld@," snap.total_supply ;
  Format.fprintf fmt "balances:@," ;
  List.iter
    (fun (addr, bal) ->
      Format.fprintf
        fmt
        "  %s -> %Ld@,"
        (AddrRegistry.name_of addr)
        bal)
    snap.balances ;
  Format.fprintf fmt "@]"

(** Compare two snapshots for equality. *)
let snapshots_equal s1 s2 =
  s1.total_supply = s2.total_supply
  && List.length s1.balances = List.length s2.balances
  && List.for_all2
       (fun (a1, b1) (a2, b2) -> a1 = a2 && b1 = b2)
       s1.balances
       s2.balances

(** Error name for display. *)
let error_name = function
  | Clst_model.ErrEmptyTransfer -> "ErrEmptyTransfer"
  | Clst_model.ErrNonEmptyTransfer -> "ErrNonEmptyTransfer"
  | Clst_model.ErrNonImplicitContract -> "ErrNonImplicitContract"
  | Clst_model.ErrBalanceTooLow -> "ErrBalanceTooLow"
  | Clst_model.ErrAmountTooLarge -> "ErrAmountTooLarge"
  | Clst_model.ErrFA2TokenUndefined -> "ErrFA2TokenUndefined"
  | Clst_model.ErrFA2NotOperator -> "ErrFA2NotOperator"
  | Clst_model.ErrFA2InsufficientBalance -> "ErrFA2InsufficientBalance"
  | Clst_model.ErrFA2InsufficientAllowance -> "ErrFA2InsufficientAllowance"
  | Clst_model.ErrTotalSupplyUnderflow -> "ErrTotalSupplyUnderflow"
