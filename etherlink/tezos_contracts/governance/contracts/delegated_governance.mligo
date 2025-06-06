#import "common/utils/converters.mligo" "Converters"
#import "common/validation.mligo" "Validation"

module DelegateContract = struct
type voter_info = bool * (address set) option
type storage =
     {  voting_delegations : (address, (address, voter_info) map) big_map;
        proposals : (address * address, voter_info) big_map }

[@entry]
let propose_delegation
    (voting_key, is_voting_key, opt_addresses : address * bool * (address set) option)
    (storage : storage) 
    : operation list * storage =
  let _ = Validation.assert_no_tez_in_transaction () in
  let sender = Tezos.get_sender () in
  let voter_info : voter_info option =
    match opt_addresses, is_voting_key with
      | None, false -> None
      | None, true -> Some (is_voting_key, None)
      | Some addresses, is_voting_key -> Some (is_voting_key, Some addresses)
  in
  let updated_storage =
        { storage with
           proposals =
             (Big_map.update
             (voting_key, sender)
             (voter_info)
              storage.proposals)} in
  ([], updated_storage)

[@view]
let is_voting_key_of
  (voting_key, baker, contract : address * address * address option)
  (storage : storage)
  : bool =
  match Big_map.find_opt voting_key storage.voting_delegations with
  | None -> false
  | Some voting_key_map ->
        ( match contract, Map.find_opt baker voting_key_map with
          | _ , None  -> False
          | None, Some _ -> True
          | Some _, Some (_,None) -> True
          | Some c, Some (True,Some whitelist) -> Set.mem c whitelist
          | Some c, Some (False,Some blacklist) -> not Set.mem c blacklist)

[@view]
let list_voters
    (voter, contract : address* address option)
    (storage : storage)
    : address list =
  match contract, Big_map.find_opt voter storage.voting_delegations with
  | _,None -> []
  | None, Some voter_map ->
      Map.fold (fun ((l,(d,_)):address list * (address * voter_info)) :address list -> d::l) voter_map []
  | Some c, Some voter_map ->
      Map.fold (fun ((l,(d,(b,wbl))): address list * (address * voter_info)) :address list ->
         match b,wbl with
         | _, None -> d::l
         | True, Some wl -> if Set.mem c wl then d::l else l
         | False, Some bl -> if Set.mem c bl then l else d::l
      ) voter_map []
end
