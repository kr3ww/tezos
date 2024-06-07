(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Map = Map.Make (struct
  type t = int

  let compare = Int.compare
end)

(* The [state] contains bakers indexes that have been disconnected associated
   with the level at which they have been disconnected
   Each [frequency] number of levels, a baker, chosen in a round-robin
   fashion, is disconnected.
   A disconnected baker reconnects after [reconnection_delay] levels.
   The next baker to disconnect is stored in [next_to_disconnect];
   it is 0 when no baker has been disconnected yet *)
type t = {
  disconnected_bakers : int Map.t;
  frequency : int;
  reconnection_delay : int;
  next_to_disconnect : int;
}

let init (frequency, reconnection_delay) =
  {
    disconnected_bakers = Map.empty;
    frequency;
    reconnection_delay;
    next_to_disconnect = 0;
  }

(* When a relevant level is reached, [disconnect t level f] put the baker of
   index [t.next_to_disconnect] in [t.disconnected_bakers] and applies [f] to
   this baker. If it is already disconnected, the function does nothing and
   returns [t] unchanged *)
let disconnect t level f =
  (* let open Lwt_syntax in *)
  if level mod t.frequency <> 0 then Lwt.return t
  else
    match Map.find_opt t.next_to_disconnect t.disconnected_bakers with
    | Some _ ->
        Log.info
          "disconnect: all bakers have been disconnected, waiting for next \
           baker to reconnect." ;
        Lwt.return t
    | None ->
        let* () = f t.next_to_disconnect in
        Lwt.return
          {
            t with
            disconnected_bakers =
              Map.add t.next_to_disconnect level t.disconnected_bakers;
            next_to_disconnect = t.next_to_disconnect + 1;
          }

(* Applies [f] on the bakers that have been disconnected for long enough *)
let reconnect t level f =
  let bakers_to_reconnect, bakers_to_keep_disconnected =
    Map.partition
      (fun _ disco_level -> level >= disco_level + t.reconnection_delay)
      t.disconnected_bakers
  in
  let* () =
    Map.to_seq bakers_to_reconnect
    |> List.of_seq
    |> Lwt_list.iter_p (fun (b, _) -> f b)
  in
  Lwt.return {t with disconnected_bakers = bakers_to_keep_disconnected}
