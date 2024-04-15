(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

module Level_map = Map.Make (Int32)

type unsafe_patch = Increase_max_nb_ticks of int64

type t = unsafe_patch list Level_map.t

let etherlink_ghostnet =
  Address.of_b58check_exn "sr18wx6ezkeRjt1SZSeZ2UQzQN3Uc3YLMLqg"

(* Patches for Etherlink PVM on Ghostnet *)
let etherlink_ghostnet_patches =
  (* TODO: Dummy example value *)
  [(999_999_999l, Increase_max_nb_ticks 110_000_000_000L)]

let hardcoded_patches_list = [(etherlink_ghostnet, etherlink_ghostnet_patches)]

let make rollup_address patches =
  let hardcoded_patches =
    List.assoc ~equal:Address.equal rollup_address hardcoded_patches_list
    |> Option.value ~default:[]
  in
  List.fold_left
    (fun rollup_patches (level, patch) ->
      let level_patches =
        Level_map.find level rollup_patches |> Option.value ~default:[]
      in
      Level_map.add level (patch :: level_patches) rollup_patches)
    Level_map.empty
    (patches @ hardcoded_patches)

let get ~level rollup_patches =
  Level_map.find level rollup_patches |> Option.value ~default:[]

let unsafe_patch_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"increase_max_nb_tick"
        (obj1 (req "increase_max_nb_tick" int64))
        (function Increase_max_nb_ticks ticks -> Some ticks)
        (fun ticks -> Increase_max_nb_ticks ticks);
    ]
