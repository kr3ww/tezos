(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

open Pvm_plugin_sig
module Level_map = Map.Make (Int32)

let etherlink_ghostnet =
  Address.of_b58check_exn "sr18wx6ezkeRjt1SZSeZ2UQzQN3Uc3YLMLqg"

(* Patches for Etherlink PVM on Ghostnet *)
let etherlink_ghostnet_patches =
  (* TODO: Dummy example value *)
  [(999_999_999l, Increase_max_nb_ticks 110_000_000_000L)]

let patches_list = [(etherlink_ghostnet, etherlink_ghostnet_patches)]

let patches =
  List.fold_left
    (fun patches_map (rollup_address, patches) ->
      let rollup_patches =
        Address.Map.find rollup_address patches_map
        |> Option.value ~default:Level_map.empty
      in
      let rollup_patches =
        List.fold_left
          (fun rollup_patches (level, patch) ->
            let level_patches =
              Level_map.find level rollup_patches |> Option.value ~default:[]
            in
            Level_map.add level (patch :: level_patches) rollup_patches)
          rollup_patches
          patches
      in
      Address.Map.add rollup_address rollup_patches patches_map)
    Address.Map.empty
    patches_list

let get rollup_address ~level =
  match Address.Map.find rollup_address patches with
  | None -> []
  | Some rollup_patches ->
      Level_map.find level rollup_patches |> Option.value ~default:[]
