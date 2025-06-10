(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Protocol
open Alpha_context

module Key_id = struct
  type t = Signature.Public_key_hash.t

  let to_pkh pkh = pkh

  let compare = Signature.Public_key_hash.compare

  let equal = Signature.Public_key_hash.equal

  let encoding = Signature.Public_key_hash.encoding

  let pp = Signature.Public_key_hash.pp

  module Set = Set.Make (struct
    type nonrec t = t

    let compare = compare
  end)

  module Map = Map.Make (struct
    type nonrec t = t

    let compare = compare
  end)

  module Table = Signature.Public_key_hash.Table
end

module Key = struct
  (** A consensus key (aka, a validator) is identified by its alias name, its
    public key, its public key hash, and its secret key. *)
  type t = {
    alias : string;
    id : Key_id.t;
    public_key : Signature.Public_key.t;
    secret_key_uri : Client_keys.sk_uri;
  }

  let key_id t = t.id

  let pkh t = Key_id.to_pkh (key_id t)

  let make ~alias ~public_key ~public_key_hash ~secret_key_uri =
    {alias; public_key; id = public_key_hash; secret_key_uri}

  let encoding_for_event_logging__cannot_decode =
    let open Data_encoding in
    conv
      (fun {alias; public_key; id; _} -> (alias, public_key, id))
      (fun (_alias, _public_key, _id) ->
        Stdlib.failwith
          (Format.sprintf
             "This event should only be used to encode events; decoding is \
              impossible: %s"
             __LOC__))
      (obj3
         (req "alias" string)
         (req "public_key" Signature.Public_key.encoding)
         (req "public_key_hash" Signature.Public_key_hash.encoding))

  let pp fmt {alias; id; _} =
    Format.fprintf fmt "'%s' (%a)" alias Signature.Public_key_hash.pp id

  module Set = struct
    include Set.Make (struct
      type nonrec t = t

      let compare {id; _} {id = id'; _} = Key_id.compare id id'
    end)

    let find_pkh pkh s =
      let exception Found of elt in
      try
        iter
          (fun ({id; _} as delegate) ->
            if Signature.Public_key_hash.equal pkh (Key_id.to_pkh id) then
              raise (Found delegate)
            else ())
          s ;
        None
      with Found d -> Some d

    (* This is not very efficient, but the wallet shouldn't have that many keys. *)
    let remove_key_id key_id s =
      filter (fun {id; _} -> not (Key_id.equal id key_id)) s
  end
end

module Maybe_known_key = struct
  type t = Known_key of Key.t | Id_only of Key_id.t

  let pp fmt = function
    | Known_key key -> Key.pp fmt key
    | Id_only id ->
        Format.fprintf fmt "%a (key not provided to the baker)" Key_id.pp id

  let encoding_for_event_logging__cannot_decode =
    let open Data_encoding in
    conv
      (function
        | Known_key {alias; public_key; id; _} ->
            (Some alias, Some public_key, id)
        | Id_only pkh -> (None, None, pkh))
      (fun _ ->
        Stdlib.failwith
          (Format.sprintf
             "This event should only be used to encode events; decoding is \
              impossible: %s"
             __LOC__))
      (obj3
         (opt "alias" string)
         (opt "public_key" Signature.Public_key.encoding)
         (req "public_key_hash" Signature.Public_key_hash.encoding))

  let key_id = function Known_key key -> key.id | Id_only id -> id

  let of_key key = Known_key key

  let pp_alias_or_pkh fmt = function
    | Known_key key -> Format.pp_print_string fmt key.alias
    | Id_only id -> Signature.Public_key_hash.pp fmt (Key_id.to_pkh id)

  let make ~known_keys pkh =
    match Key.Set.find_pkh pkh known_keys with
    | None -> Id_only pkh
    | Some key -> Known_key key

  module Map = Map.Make (struct
    type nonrec t = t

    let compare t1 t2 = Key_id.compare (key_id t1) (key_id t2)
  end)
end

type maybe_known_key = Maybe_known_key.t

module Delegate_id = Key_id

module Delegate = struct
  type manager_key = Maybe_known_key.t

  type t = {
    manager_key : manager_key;
    consensus_key : Key.t;
    companion_key : Key.t option;
  }

  let delegate_id t = Maybe_known_key.key_id t.manager_key

  let encoding_for_event_logging__cannot_decode =
    let open Data_encoding in
    conv
      (fun {manager_key; consensus_key; companion_key} ->
        (manager_key, consensus_key, companion_key))
      (fun (manager_key, consensus_key, companion_key) ->
        {manager_key; consensus_key; companion_key})
      (obj3
         (req
            "manager_key"
            Maybe_known_key.encoding_for_event_logging__cannot_decode)
         (req "consensus_key" Key.encoding_for_event_logging__cannot_decode)
         (opt "companion_key" Key.encoding_for_event_logging__cannot_decode))

  let pp fmt {manager_key; consensus_key; companion_key} =
    Format.fprintf
      fmt
      "delegate %a@ with consensus key@ %a"
      Maybe_known_key.pp
      manager_key
      Key.pp
      consensus_key ;
    match companion_key with
    | None -> ()
    | Some companion_key ->
        Format.fprintf fmt "@ and companion key@ %a" Key.pp companion_key

  let companion_key_is_not_in_wallet =
    let open Internal_event.Simple in
    declare_2
      ~section:[Protocol.name; "baker"; "delegates"]
      ~name:"companion_key_is_not_in_wallet"
      ~level:Error
      ~msg:
        "Companion key {companion_key} for {delegate} is absent from the \
         client wallet. The baker will only be able to issue attestations \
         without DAL for this delegate, and the delegate will lose DAL \
         rewards."
      ("delegate", encoding_for_event_logging__cannot_decode)
      ("companion_key", Environment.Bls.Public_key_hash.encoding)

  let of_validator ~known_keys
      {
        Plugin.RPC.Validators.consensus_key = consensus_pkh;
        companion_key = companion_bls_pkh_opt;
        delegate = manager_pkh;
        slots = _;
        level = _;
      } =
    let open Lwt_syntax in
    match Key.Set.find_pkh consensus_pkh known_keys with
    | None -> return_none
    | Some consensus_key -> (
        let manager_key = Maybe_known_key.make ~known_keys manager_pkh in
        match companion_bls_pkh_opt with
        | Some companion_bls_pkh
          when Signature.Public_key_hash.is_bls consensus_pkh
               (* The companion key is only relevant when the consensus key is a BLS key. *)
          ->
            let companion_key =
              Key.Set.find_pkh (Bls companion_bls_pkh) known_keys
            in
            let delegate = {manager_key; consensus_key; companion_key} in
            let* () =
              if Option.is_none companion_key then
                Events.(
                  emit
                    companion_key_is_not_in_wallet
                    (delegate, companion_bls_pkh))
              else return_unit
            in
            return_some delegate
        | Some _ | None ->
            return_some {manager_key; consensus_key; companion_key = None})

  let remove_companion_key t = {t with companion_key = None}

  module Set = Set.Make (struct
    type nonrec t = t

    let compare t1 t2 = Key_id.compare (delegate_id t1) (delegate_id t2)
  end)
end

module Relevant_delegate = struct
  type t = {
    manager_key : maybe_known_key;
    consensus_key : maybe_known_key;
    companion_key : maybe_known_key option;
  }

  let pp fmt {manager_key; consensus_key; companion_key} =
    Format.fprintf
      fmt
      "%a@ with consensus key %a"
      Maybe_known_key.pp
      manager_key
      Maybe_known_key.pp
      consensus_key ;
    match companion_key with
    | None -> ()
    | Some companion_key ->
        Format.fprintf
          fmt
          "@ and companion_key %a"
          Maybe_known_key.pp
          companion_key

  let pp_manager_key fmt t = Maybe_known_key.pp fmt t.manager_key

  let pp_manager_alias_or_pkh fmt t =
    Maybe_known_key.pp_alias_or_pkh fmt t.manager_key

  let encoding_for_event_logging__cannot_decode =
    let open Data_encoding in
    conv
      (fun {manager_key; consensus_key; companion_key} ->
        (manager_key, consensus_key, companion_key))
      (fun (manager_key, consensus_key, companion_key) ->
        {manager_key; consensus_key; companion_key})
      (obj3
         (req
            "manager_key"
            Maybe_known_key.encoding_for_event_logging__cannot_decode)
         (req
            "consensus_key"
            Maybe_known_key.encoding_for_event_logging__cannot_decode)
         (opt
            "companion_key"
            Maybe_known_key.encoding_for_event_logging__cannot_decode))

  let of_delegate {Delegate.manager_key; consensus_key; companion_key} =
    {
      manager_key;
      consensus_key = Maybe_known_key.of_key consensus_key;
      companion_key = Option.map Maybe_known_key.of_key companion_key;
    }
end

type relevant_delegate = Relevant_delegate.t

module Secondary_key_kind = struct
  type t = Operation_repr.consensus_key_kind = Consensus | Companion

  let pp = Operation_repr.pp_consensus_key_kind

  let encoding =
    Data_encoding.string_enum
      [("consensus_key", Consensus); ("companion_key", Companion)]
end

module Future_cycle = struct
  type t = {
    cycle : Cycle.t;
    first_level : int32 option;
    minimal_timestamp : Timestamp.t option;
  }

  let pp_timestamp fmt timestamp =
    let {Unix.tm_sec; tm_min; tm_hour; tm_mday; tm_mon; _} =
      Unix.localtime (Int64.to_float (Timestamp.to_seconds timestamp))
    in
    let asc_mon =
      match tm_mon with
      | 0 -> "Jan"
      | 1 -> "Feb"
      | 2 -> "Mar"
      | 3 -> "Apr"
      | 4 -> "May"
      | 5 -> "Jun"
      | 6 -> "Jul"
      | 7 -> "Aug"
      | 8 -> "Sep"
      | 9 -> "Oct"
      | 10 -> "Nov"
      | 11 -> "Dec"
      | _ -> Format.sprintf "(invalid month '%d' at %s)" tm_mon __LOC__
    in
    Format.fprintf
      fmt
      "%s %2d at %02d:%02d:%02d"
      asc_mon
      tm_mday
      tm_hour
      tm_min
      tm_sec

  let pp_duration fmt period =
    let open Int64 in
    let seconds = Period.to_seconds period in
    let minutes, seconds = (div seconds 60L, rem seconds 60L) in
    let hours, minutes = (div minutes 60L, rem minutes 60L) in
    let days, hours = (div hours 24L, rem hours 24L) in
    if days > 0L then
      Format.fprintf
        fmt
        "around %Ld day%s and %Ld hour%s"
        days
        (if days = 1L then "" else "s")
        hours
        (if hours = 1L then "" else "s")
    else if hours > 0L then
      Format.fprintf
        fmt
        "around %Ld hour%s and %Ld minute%s"
        hours
        (if hours = 1L then "" else "s")
        minutes
        (if minutes = 1L then "" else "s")
    else (
      if minutes > 0L then
        Format.fprintf
          fmt
          "%Ld minute%s and "
          minutes
          (if minutes = 1L then "" else "s") ;
      Format.fprintf
        fmt
        "%Ld second%s"
        seconds
        (if seconds = 1L then "" else "s"))

  let pp fmt {cycle; first_level; minimal_timestamp} =
    Format.fprintf fmt "%a" Cycle.pp cycle ;
    let pp_minimal_timestamp fmt minimal_timestamp =
      Format.fprintf fmt "at the earliest@ on %a" pp_timestamp minimal_timestamp ;
      let now = Time.System.(to_protocol (now ())) in
      match Timestamp.(minimal_timestamp -? now) with
      | Ok from_now -> Format.fprintf fmt "@ in %a" pp_duration from_now
      | Error _ -> ()
    in
    match (first_level, minimal_timestamp) with
    | None, None -> ()
    | Some first_level, None ->
        Format.fprintf fmt "@ (at level %ld)" first_level
    | None, Some minimal_timestamp ->
        Format.fprintf fmt "@ (%a)" pp_minimal_timestamp minimal_timestamp
    | Some first_level, Some minimal_timestamp ->
        Format.fprintf
          fmt
          "@ (at level %ld,@ %a)"
          first_level
          pp_minimal_timestamp
          minimal_timestamp

  let encoding =
    let open Data_encoding in
    conv
      (fun {cycle; first_level; minimal_timestamp} ->
        (cycle, first_level, minimal_timestamp))
      (fun (cycle, first_level, minimal_timestamp) ->
        {cycle; first_level; minimal_timestamp})
      (obj3
         (req "cycle" Cycle.encoding)
         (opt "first_level" int32)
         (opt "minimal_timestamp" Timestamp.encoding))

  let make cycle ~(constants_res : (Constants.t, _) result)
      ~(new_level : Level.t) ~new_level_proposal_timestamp =
    match constants_res with
    | Error _ -> {cycle; first_level = None; minimal_timestamp = None}
    | Ok constants ->
        let blocks_per_cycle = constants.parametric.blocks_per_cycle in
        let minimal_block_delay = constants.parametric.minimal_block_delay in
        let proposal_level = Raw_level.to_int32 new_level.level in
        let proposal_cycle = new_level.cycle in
        let proposal_cycle_first_level =
          Int32.sub proposal_level new_level.cycle_position
        in
        let cycle_first_level =
          Int32.(
            add
              proposal_cycle_first_level
              (mul
                 blocks_per_cycle
                 (sub (Cycle.to_int32 cycle) (Cycle.to_int32 proposal_cycle))))
        in
        let minimal_timestamp =
          (* We compute minimal_timestamp as if the known proposal block
             were at round 0. But even if it's not the case, we are still
             providing an under-approximation of the actual timestamp of
             first_level so it's ok. *)
          (let open Result_syntax in
           let* span_to_add =
             Period.mult
               (Int32.sub cycle_first_level proposal_level)
               minimal_block_delay
           in
           Timestamp.(new_level_proposal_timestamp +? span_to_add))
          |> Result.to_option
        in
        {cycle; first_level = Some cycle_first_level; minimal_timestamp}
end

type committees_by_cycle = {
  current_cycle_committee : Delegate_id.Set.t;
  future_cycles_committees :
    (Protocol.Alpha_context.Cycle.t * Delegate_id.Set.t) list;
}

let compute_committees_by_cycle cctxt chain ~current_cycle =
  let open Lwt_syntax in
  let get_committee cycle =
    let* res =
      (Plugin.RPC.Context_raw_json.cycle_selected_stake_distribution
         cctxt
         (chain, `Head 0)
         cycle
       [@profiler.record_s
         {verbosity = Debug} "RPC: get selected_stake_distribution"])
    in
    match res with
    | Error err ->
        Stdlib.failwith
          (Format.asprintf "%s: %a" __LOC__ Error_monad.pp_print_trace err)
    (* return_none *)
    | Ok current_selected_stake_distribution ->
        return_some
          (Delegate_id.Set.of_list
             (List.map fst current_selected_stake_distribution))
  in
  let* current_cycle_committee_opt = get_committee current_cycle in
  match current_cycle_committee_opt with
  | None -> return_none
  | Some current_cycle_committee ->
      let* future_cycles_committees =
        let* constants_res =
          (Plugin.Constants_services.all
             cctxt
             (chain, `Head 0)
           [@profiler.record_s {verbosity = Debug} "RPC: get constants"])
        in
        match constants_res with
        | Error err ->
            (* return_nil *)
            Stdlib.failwith
              (Format.asprintf "%s: %a" __LOC__ Error_monad.pp_print_trace err)
        | Ok constants ->
            let future_cycles_with_computed_rights =
              Cycle.(
                succ current_cycle
                ---> add
                       current_cycle
                       constants.parametric.consensus_rights_delay)
            in
            List.filter_map_s
              (fun cycle ->
                let* committee_opt = get_committee cycle in
                return
                  (Option.map
                     (fun committee -> (cycle, committee))
                     committee_opt))
              future_cycles_with_computed_rights
      in
      return_some {current_cycle_committee; future_cycles_committees}

module Delegates_status = struct
  (* All delegates for which the baker knowns that it hold at least
     one of: the manager key, the active consensus/companion key, or
     any pending consensus/companion key *)
  (* type relevant_delegate_ids = Delegate_id.Set.t *)

  module Events = struct
    let section = [Protocol.name; "baker"; "key_management"]

    (** More explicit than {!Level.pp_full} about [cycle_position], and
      omits [level_position] which is not relevant to the baker. *)
    let pp_level fmt
        {
          Level.level;
          level_position = _;
          cycle;
          cycle_position;
          expected_commitment = _;
        } =
      Format.fprintf
        fmt
        "%a (cycle %a, position %ld in cycle)"
        Raw_level.pp
        level
        Cycle.pp
        cycle
        cycle_position

    let relevant_attesters_encoding_for_event_logging__cannot_decode =
      let open Data_encoding in
      obj2
        (req
           "delegate"
           Relevant_delegate.encoding_for_event_logging__cannot_decode)
        (req
           "attesting_power"
           int16 (* This is at most 7000 slots so int16 is enough. *))

    let attesting_rights =
      let open Data_encoding in
      let pp_relevant_attester fmt (relevant_delegate, slots) =
        Format.fprintf
          fmt
          "@[<hov 2>%d attesting slots for@ delegate %a@]"
          slots
          Relevant_delegate.pp
          relevant_delegate
      in
      let pp2 fmt relevant_attesters =
        if List.is_empty relevant_attesters then
          Format.fprintf
            fmt
            "@,\
            \  No provided delegates have attesting rights in the current cycle"
        else
          Format.fprintf
            fmt
            "@,@[<v 2>  %a@]"
            (Format.pp_print_list pp_relevant_attester)
            relevant_attesters
      in
      Event.declare_2
        ~section
        ~name:"attesting_rights"
        ~level:Notice
        ~msg:
          "Attesting rights at level {level}:{delegates_with_attesting_power}"
        ("level", Level.encoding)
        ~pp1:pp_level
        ( "delegates_with_attesting_power",
          list relevant_attesters_encoding_for_event_logging__cannot_decode )
        ~pp2

    let no_rights_this_cycle =
      let open Data_encoding in
      let pp_delegate_and_maybe_future_cycle fmt
          (relevant_delegate, future_cycle_opt) =
        Format.fprintf
          fmt
          "@[<hov 2>Delegate %a"
          Relevant_delegate.pp
          relevant_delegate ;
        (match future_cycle_opt with
        | Some future_cycle ->
            Format.fprintf
              fmt
              "@ will join the consensus committee in cycle %a"
              Future_cycle.pp
              future_cycle
        | None ->
            Format.fprintf
              fmt
              "@ is not part of@ the consensus committee for@ any future \
               cycles for which@ rights have already been computed") ;
        Format.fprintf fmt "@]"
      in
      Event.declare_1
        ~section
        ~name:"no_rights_this_cycle"
        ~level:Notice
        ~msg:
          (Format.sprintf
             "The following delegates are have no rights in the current \
              cycle:@[<v 2>  {delegates}@]")
        ( "delegates",
          list
            (obj2
               (req
                  "delegate"
                  Relevant_delegate.encoding_for_event_logging__cannot_decode)
               (req "first_cycle_with_rights" (option Future_cycle.encoding)))
        )
        ~pp1:(Format.pp_print_list pp_delegate_and_maybe_future_cycle)

    let pending_key_updates =
      let open Data_encoding in
      let pp_pending_key_update fmt
          (relevant_delegate, maybe_known_key, secondary_key_kind, future_cycle)
          =
        Format.fprintf
          fmt
          "@[<hov 2>%a@ will activate in@ cycle %a@ as the new %a key@ for \
           delegate %a@]"
          Maybe_known_key.pp
          maybe_known_key
          Future_cycle.pp
          future_cycle
          Secondary_key_kind.pp
          secondary_key_kind
          Relevant_delegate.pp
          relevant_delegate
      in
      let pp1 fmt unused_keys =
        Format.fprintf
          fmt
          "Pending key updates:@,@[<v 2>  %a@]"
          (Format.pp_print_list pp_pending_key_update)
          unused_keys
      in
      Event.declare_1
        ~section
        ~name:"pending_key_updates"
        ~level:Notice
        ~msg:"{pending_key_updates}"
        ( "pending_key_updates",
          list
            (obj4
               (req
                  "delegate"
                  Relevant_delegate.encoding_for_event_logging__cannot_decode)
               (req
                  "pending_key"
                  Maybe_known_key.encoding_for_event_logging__cannot_decode)
               (req "pending_key_kind" Secondary_key_kind.encoding)
               (req "key_activation_cycle" Future_cycle.encoding)) )
        ~pp1

    let warning_deactivated_delegate =
      let pp1 fmt relevant_delegate =
        Format.fprintf
          fmt
          "@[<hov 2>Deactivated delegate:@ delegate@ %a@ will@ not receive@ \
           any rights@ for@ future cycles.@ You may reactivate it@ with the \
           client command@ 'octez-client --base-dir <dir> register key %a as \
           delegate'@]"
          Relevant_delegate.pp
          relevant_delegate
          Relevant_delegate.pp_manager_alias_or_pkh
          relevant_delegate
      in
      Event.declare_1
        ~section
        ~name:"deactivated_delegate"
        ~level:Warning
        ~msg:"{deactivated_delegate}"
        ( "deactivated_delegate",
          Relevant_delegate.encoding_for_event_logging__cannot_decode )
        ~pp1

    type minimal_stake_requirements_not_met = {
      relevant_delegate : relevant_delegate;
      current_own_staked : Tez.t;
      current_baking_power : Tez.t;
      minimal_own_staked : Tez.t;
      minimal_baking_power : Tez.t;
    }

    let warning_minimal_stake_requirements_not_met =
      let pp1 fmt
          {
            relevant_delegate;
            current_own_staked;
            current_baking_power;
            minimal_own_staked;
            minimal_baking_power;
          } =
        Format.fprintf
          fmt
          "@[<hov 2>Minimal stake requirements not met@ by delegate@ %a.@ \
           Minimal requirements@ to receive@ baking rights@ are:@ delegate's \
           own staked >= %atz@ and total baking power >= %atz@ (see@ \
           https://octez.tezos.com/docs/alpha/baking_power.html).@ This \
           delegate@ currently@ has:@ own staked = %atz@ and total baking \
           power = %a.@ You may@ stake@ more tez@ with the client command@ \
           'octez-client --base-dir <dir> stake <amount_in_tez> for %a'.@]"
          Relevant_delegate.pp
          relevant_delegate
          Tez.pp
          minimal_own_staked
          Tez.pp
          minimal_baking_power
          Tez.pp
          current_own_staked
          Tez.pp
          current_baking_power
          Relevant_delegate.pp_manager_alias_or_pkh
          relevant_delegate
      in
      Event.declare_1
        ~section
        ~name:"minimal_stake_requirements_not_met"
        ~level:Warning
        ~msg:"{minimal_stake_requirements_not_met}"
        ~pp1
        ( "minimal_stake_requirements_not_met",
          let open Data_encoding in
          conv
            (fun {
                   relevant_delegate;
                   current_own_staked;
                   current_baking_power;
                   minimal_own_staked;
                   minimal_baking_power;
                 } ->
              ( relevant_delegate,
                current_own_staked,
                current_baking_power,
                minimal_own_staked,
                minimal_baking_power ))
            (fun ( relevant_delegate,
                   current_own_staked,
                   current_baking_power,
                   minimal_own_staked,
                   minimal_baking_power ) ->
              {
                relevant_delegate;
                current_own_staked;
                current_baking_power;
                minimal_own_staked;
                minimal_baking_power;
              })
            (obj5
               (req
                  "delegate"
                  Relevant_delegate.encoding_for_event_logging__cannot_decode)
               (req "current_own_staked" Tez.encoding)
               (req "current_baking_power" Tez.encoding)
               (req "minimal_own_staked" Tez.encoding)
               (req "minimal_baking_power" Tez.encoding)) )

    let missing_consensus_keys =
      let open Data_encoding in
      let missing_consensus_key_encoding =
        conv
          (function
            | relevant_delegate, key_id, `Active ->
                (relevant_delegate, key_id, `Active, None)
            | relevant_delegate, key_id, `Pending future_cycle ->
                (relevant_delegate, key_id, `Pending, Some future_cycle))
          (fun _ ->
            Stdlib.failwith
              (Format.sprintf
                 "This event should only be used to encode events; decoding is \
                  impossible: %s"
                 __LOC__))
          (obj4
             (req
                "delegate"
                Relevant_delegate.encoding_for_event_logging__cannot_decode)
             (req "missing_consensus_key" Key_id.encoding)
             (req
                "missing_consensus_key_status"
                (string_enum [("active", `Active); ("pending", `Pending)]))
             (opt
                "missing_consensus_key_activation_cycle"
                Future_cycle.encoding))
      in
      let pp_missing_consensus_key fmt (relevant_delegate, key_id, key_status) =
        match key_status with
        | `Active ->
            Format.fprintf
              fmt
              "@[<hov 2>Active consensus key %a for delegate %a has not been \
               provided to the baker. The baker cannot bake or attest on \
               behalf of this delegate.@]"
              Key_id.pp
              key_id
              Relevant_delegate.pp_manager_key
              relevant_delegate
        | `Pending future_cycle ->
            Format.fprintf
              fmt
              "@[<hov 2>Pending consensus key %a for delegate %a has not been \
               provided to the baker. The baker will not be able bake or \
               attest on behalf of this delegate when the key activates in \
               cycle %a.@]"
              Key_id.pp
              key_id
              Relevant_delegate.pp_manager_key
              relevant_delegate
              Future_cycle.pp
              future_cycle
      in
      let pp1 fmt missing_consensus_keys =
        Format.fprintf
          fmt
          "@[<v 0>%a@]"
          (Format.pp_print_list pp_missing_consensus_key)
          missing_consensus_keys
      in
      Event.declare_1
        ~section
        ~name:"missing_consensus_keys"
        ~level:Warning
        ~msg:"{missing_consensus_keys}"
        ("missing_consensus_keys", list missing_consensus_key_encoding)
        ~pp1

    let unused_keys =
      let open Data_encoding in
      let pp1 fmt unused_keys =
        Format.fprintf
          fmt
          "The following keys@ are unused@ (or possibly,@ they are a consensus \
           key or@ companion key for a delegate whose manager key@ has not \
           been provided to the baker,@ and which has had@ no attesting rights \
           yet in the current cycle):@,\
           @[<v 2>  %a@]"
          (Format.pp_print_list Key.pp)
          unused_keys
      in
      Event.declare_1
        ~section
        ~name:"unused_keys"
        ~level:Warning
        ~msg:"{unused_keys}"
        ("unused_keys", list Key.encoding_for_event_logging__cannot_decode)
        ~pp1
  end

  type acc = {
    all_relevant_delegate_ids : Delegate_id.Set.t;
    all_pending_key_updates :
      (relevant_delegate
      * maybe_known_key
      * Secondary_key_kind.t
      * Future_cycle.t)
      list;
    all_missing_consensus_keys :
      (relevant_delegate * Key_id.t * [`Active | `Pending of Future_cycle.t])
      list;
    all_used_keys : Key_id.Set.t;
    have_rights_this_cycle : relevant_delegate Delegate_id.Map.t;
    have_no_rights_this_cycle : (relevant_delegate * Future_cycle.t option) list;
  }

  let handle_key_id cctxt ~chain ~constants_res ~(new_level : Level.t)
      ~new_level_proposal_timestamp ~known_keys ~committees_by_cycle acc key_id
      =
    let open Lwt_syntax in
    if Delegate_id.Set.mem key_id acc.all_relevant_delegate_ids then return acc
    else
      let* delegate_info_res =
        (* We look at the context as of the predecessor block, because
           the context at the last block of cycle n has already been
           updated with new active secondary keys for cycle n+1. *)
        (Plugin.Delegate_services.new_info
           cctxt
           (chain, `Level (Int32.pred (Raw_level.to_int32 new_level.level)))
           key_id
         [@profiler.record_s {verbosity = Debug} "RPC: get delegate info"])
      in
      match delegate_info_res with
      | Error _ ->
          (* [key_id] is not the manager key of a delegate. It may be
             a consensus or companion key, in which case we will index
             it from the corresponding manager key if the manager key
             is also known to the baker or if we see it appear in
             validators RPC. *)
          return acc
      | Ok delegate_info ->
          (* [key_id] is the manager key of a delegate *)
          let all_relevant_delegate_ids =
            Delegate_id.Set.add key_id acc.all_relevant_delegate_ids
          in
          let manager_key = Maybe_known_key.make ~known_keys key_id in
          let consensus_key =
            Maybe_known_key.make
              ~known_keys
              delegate_info.consensus_key.active.consensus_key_pkh
          in
          let companion_key =
            Option.map
              (fun {Plugin.Delegate_services.companion_key_pkh; _} ->
                Maybe_known_key.make ~known_keys (Bls companion_key_pkh))
              delegate_info.companion_key.active_companion_key
          in
          let relevant_delegate =
            {Relevant_delegate.manager_key; consensus_key; companion_key}
          in
          let* () =
            if delegate_info.deactivated then
              Event.emit Events.warning_deactivated_delegate relevant_delegate
            else return_unit
          in
          let* () =
            match constants_res with
            | Error _ -> return_unit
            | Ok (constants : Constants.t) ->
                let minimal_own_staked =
                  constants.parametric.minimal_frozen_stake
                in
                let minimal_baking_power = constants.parametric.minimal_stake in
                let current_own_staked = delegate_info.own_staked in
                let current_baking_power =
                  Option.value
                    (Tez.of_mutez delegate_info.baking_power)
                    ~default:Tez.zero
                in
                if
                  Tez.(
                    current_own_staked >= minimal_own_staked
                    && current_baking_power >= minimal_baking_power)
                then return_unit
                else
                  Event.emit
                    Events.warning_minimal_stake_requirements_not_met
                    {
                      relevant_delegate;
                      current_own_staked;
                      current_baking_power;
                      minimal_own_staked;
                      minimal_baking_power;
                    }
          in
          let pending_key_updates =
            List.map
              (fun (cycle, {Delegate_services.consensus_key_pkh; _}) ->
                ( relevant_delegate,
                  Maybe_known_key.make ~known_keys consensus_key_pkh,
                  Operation_repr.Consensus,
                  Future_cycle.make
                    cycle
                    ~constants_res
                    ~new_level
                    ~new_level_proposal_timestamp ))
              delegate_info.consensus_key.pendings
            @ List.map
                (fun (cycle, {Delegate_services.companion_key_pkh; _}) ->
                  ( relevant_delegate,
                    Maybe_known_key.make ~known_keys (Bls companion_key_pkh),
                    Operation_repr.Companion,
                    Future_cycle.make
                      cycle
                      ~constants_res
                      ~new_level
                      ~new_level_proposal_timestamp ))
                delegate_info.companion_key.pending_companion_keys
          in
          let all_pending_key_updates =
            pending_key_updates @ acc.all_pending_key_updates
          in
          let all_used_keys =
            let all_used_keys = Key_id.Set.add key_id acc.all_used_keys in
            let all_used_keys =
              Key_id.Set.add
                (Maybe_known_key.key_id consensus_key)
                all_used_keys
            in
            let all_used_keys =
              match companion_key with
              | None -> all_used_keys
              | Some companion_key ->
                  Key_id.Set.add
                    (Maybe_known_key.key_id companion_key)
                    all_used_keys
            in
            List.fold_left
              (fun all_used_keys (_, maybe_known_key, _, _) ->
                Key_id.Set.add
                  (Maybe_known_key.key_id maybe_known_key)
                  all_used_keys)
              all_used_keys
              pending_key_updates
          in
          let earliest_cycle_with_rights =
            let manager_key_id = Maybe_known_key.key_id manager_key in
            match committees_by_cycle with
            | None -> `Unknown
            | Some {current_cycle_committee; future_cycles_committees} -> (
                if Key_id.Set.mem manager_key_id current_cycle_committee then
                  `Current_cycle
                else
                  match
                    List.find_map
                      (fun (cycle, committee) ->
                        if Key_id.Set.mem manager_key_id committee then
                          Some cycle
                        else None)
                      future_cycles_committees
                  with
                  | Some cycle -> `Future_cycle cycle
                  | None -> `No_computed_cycle)
          in
          let needed_consensus_keys =
            (*TODO: only if rights?*)
            (consensus_key, `Active)
            :: List.filter_map
                 (function
                   | ( (_ : relevant_delegate),
                       future_consensus_key,
                       Operation_repr.Consensus,
                       (future_cycle : Future_cycle.t) ) ->
                       Some (future_consensus_key, `Pending future_cycle)
                   | _, _, Companion, _ -> None)
                 pending_key_updates
          in
          let missing_consensus_keys =
            List.filter_map
              (fun (maybe_known_key, key_status) ->
                match maybe_known_key with
                | Maybe_known_key.Known_key _ -> None
                | Id_only key_id -> Some (relevant_delegate, key_id, key_status))
              needed_consensus_keys
          in
          let all_missing_consensus_keys =
            missing_consensus_keys @ acc.all_missing_consensus_keys
          in
          let have_rights_this_cycle, have_no_rights_this_cycle =
            match earliest_cycle_with_rights with
            | `Current_cycle ->
                ( Delegate_id.Map.add
                    key_id
                    relevant_delegate
                    acc.have_rights_this_cycle,
                  acc.have_no_rights_this_cycle )
            | (`Future_cycle _ | `No_computed_cycle | `Unknown) as
              earliest_cycle_with_rights ->
                let future_cycle_opt =
                  match earliest_cycle_with_rights with
                  | `Future_cycle cycle ->
                      Some
                        (Future_cycle.make
                           cycle
                           ~constants_res
                           ~new_level
                           ~new_level_proposal_timestamp)
                  | `No_computed_cycle | `Unknown -> None
                in
                ( acc.have_rights_this_cycle,
                  (relevant_delegate, future_cycle_opt)
                  :: acc.have_no_rights_this_cycle )
          in
          return
            {
              all_relevant_delegate_ids;
              all_pending_key_updates;
              all_missing_consensus_keys;
              all_used_keys;
              have_rights_this_cycle;
              have_no_rights_this_cycle;
            }

  let update_relevant_delegate_ids_and_emit_key_management_events cctxt chain
      ~(new_level : Level.t) ~new_level_proposal_timestamp ~known_keys
      ~committees_by_cycle ~own_delegate_slots_at_new_level
      ~previous_relevant_delegate_ids =
    let open Lwt_syntax in
    let* constants_res =
      (Plugin.Constants_services.all
         cctxt
         (chain, `Head 0)
       [@profiler.record_s {verbosity = Debug} "RPC: get constants"])
    in
    let acc =
      {
        all_relevant_delegate_ids = Delegate_id.Set.empty;
        all_pending_key_updates = [];
        all_missing_consensus_keys = [];
        all_used_keys = Key_id.Set.empty;
        have_rights_this_cycle = Delegate_id.Map.empty;
        have_no_rights_this_cycle = [];
      }
    in
    let* acc =
      Key.Set.fold_s
        (fun key acc ->
          handle_key_id
            cctxt
            ~chain
            ~constants_res
            ~new_level
            ~new_level_proposal_timestamp
            ~known_keys
            ~committees_by_cycle
            acc
            (Key.key_id key))
        known_keys
        acc
    in
    let* acc =
      match previous_relevant_delegate_ids with
      | None -> return acc
      | Some previous_relevant_delegate_ids ->
          Delegate_id.Set.fold_s
            (fun delegate_id acc ->
              handle_key_id
                cctxt
                ~chain
                ~constants_res
                ~new_level
                ~new_level_proposal_timestamp
                ~known_keys
                ~committees_by_cycle
                acc
                delegate_id)
            previous_relevant_delegate_ids
            acc
    in
    let* acc =
      List.fold_left_s
        (fun acc (delegate, (_attesting_power : int)) ->
          handle_key_id
            cctxt
            ~chain
            ~constants_res
            ~new_level
            ~new_level_proposal_timestamp
            ~known_keys
            ~committees_by_cycle
            acc
            (Delegate.delegate_id delegate))
        acc
        own_delegate_slots_at_new_level
    in
    let* () =
      (* Emit event: attesting rights at new_level *)
      let have_rights_this_cycle_but_not_this_level =
        List.fold_left
          (fun have_rights_this_cycle_but_not_this_level
               (delegate, (_attesting_power : int)) ->
            Delegate_id.Map.remove
              (Delegate.delegate_id delegate)
              have_rights_this_cycle_but_not_this_level)
          acc.have_rights_this_cycle
          own_delegate_slots_at_new_level
      in
      let relevant_attesters_with_positive_power =
        List.map
          (fun (delegate, attesting_power) ->
            (Relevant_delegate.of_delegate delegate, attesting_power))
          own_delegate_slots_at_new_level
      in
      (* Delegates with rights this cycle but not this level are
         appended with attesting power 0 at the end of
         the list. *)
      let relevant_attesters =
        Delegate_id.Map.fold
          (fun _ relevant_delegate relevant_attesters ->
            (relevant_delegate, 0) :: relevant_attesters)
          have_rights_this_cycle_but_not_this_level
          (List.rev relevant_attesters_with_positive_power)
        |> List.rev
      in
      Event.emit Events.attesting_rights (new_level, relevant_attesters)
    in
    let* () =
      (* Emit event: no rights this cycle *)
      if not (List.is_empty acc.have_no_rights_this_cycle) then
        Event.emit Events.no_rights_this_cycle acc.have_no_rights_this_cycle
      else return_unit
    in
    let* () =
      (* Emit event: pending key updates *)
      if not (List.is_empty acc.all_pending_key_updates) then
        Event.emit Events.pending_key_updates acc.all_pending_key_updates
      else return_unit
    in
    let* () =
      (* Emit event: missing consensus keys *)
      if not (List.is_empty acc.all_missing_consensus_keys) then
        Event.emit Events.missing_consensus_keys acc.all_missing_consensus_keys
      else return_unit
    in
    let* () =
      (* Emit event: unused keys *)
      let unused_keys =
        Key_id.Set.fold
          (fun key_id ununsed_keys -> Key.Set.remove_key_id key_id ununsed_keys)
          acc.all_used_keys
          known_keys
      in
      if not (Key.Set.is_empty unused_keys) then
        Event.emit Events.unused_keys (Key.Set.elements unused_keys)
      else return_unit
    in
    return acc.all_relevant_delegate_ids
end

let update_relevant_delegate_ids_and_emit_key_management_events =
  Delegates_status.update_relevant_delegate_ids_and_emit_key_management_events
