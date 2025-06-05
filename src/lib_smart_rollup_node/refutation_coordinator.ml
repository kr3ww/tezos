(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Refutation_coordinator_types
module Pkh_map = Signature.Public_key_hash.Map
module Pkh_table = Signature.Public_key_hash.Table

type state = {
  interpreter : Interpreter_process.t;
  node_ctxt : Node_context.ro;
  pending_opponents : unit Pkh_table.t;
}

let untracked_conflicts opponents conflicts =
  List.filter
    (fun conflict ->
      not
      @@ List.mem
           ~equal:Signature.Public_key_hash.equal
           conflict.Game.other
           opponents)
    conflicts

(* Transform the list of ongoing games [(Game.t * pkh * pkh) list]
   into a mapping from opponents' pkhs to their corresponding game
   state.
*)
let make_game_map self ongoing_games =
  List.fold_left
    (fun acc (game, alice, bob) ->
      let opponent_pkh =
        if Signature.Public_key_hash.equal self alice then bob else alice
      in
      Pkh_map.add opponent_pkh game acc)
    Pkh_map.empty
    ongoing_games

let on_process Layer1.{level; _} {node_ctxt; interpreter; pending_opponents} =
  let open Lwt_result_syntax in
  let module Interp = (val interpreter) in
  let module Player = Interp.Refutation in
  let refute_signer = Node_context.get_operator node_ctxt Operating in
  match refute_signer with
  | None ->
      (* Not injecting refutations, don't play refutation games *)
      return_unit
  | Some (Single self) -> (
      let Node_context.{config; _} = node_ctxt in
      let* plugin = Protocol_plugins.last_proto_plugin_opt node_ctxt in
      match plugin with
      | None ->
          (* The rollup node has not registered any protocol info yet. This
             happens on startup when the refutation loop starts before the block
             processing. Protocol information will be available the next block. *)
          return_unit
      | Some plugin ->
          let module Plugin = (val plugin) in
          (* Current conflicts in L1 *)
          let* conflicts =
            Plugin.Refutation_game_helpers.get_conflicts
              node_ctxt.cctxt
              config.sc_rollup_address
              self
          in
          (* Map of opponents the node is playing against to the corresponding
             player worker *)
          let* opponents = Player.current_games () in
          (* Conflicts for which we need to start new refutation players.
             Some of these might be ongoing. *)
          let new_conflicts = untracked_conflicts opponents conflicts in
          (* L1 ongoing games *)
          let* ongoing_games =
            Plugin.Refutation_game_helpers.get_ongoing_games
              node_ctxt.cctxt
              config.sc_rollup_address
              self
          in
          Metrics.wrap (fun () ->
              Metrics.Refutation.set_number_of_conflict
                (List.length ongoing_games)) ;
          (* Map between opponents and their corresponding games *)
          let ongoing_game_map = make_game_map self ongoing_games in
          (* Launch new players for new conflicts, and play one step *)
          let* () =
            List.iter_ep
              (fun conflict ->
                let other = conflict.Octez_smart_rollup.Game.other in
                Pkh_table.replace pending_opponents other () ;
                let game = Pkh_map.find_opt other ongoing_game_map in
                Player.init_and_play ~self ~conflict ~game ~level)
              new_conflicts
          in
          (* Play one step of the refutation game in every remaining player *)
          List.iter_ep
            (fun opponent ->
              match Pkh_map.find opponent ongoing_game_map with
              | Some game ->
                  Pkh_table.remove pending_opponents opponent ;
                  Player.play opponent game ~level
              | None ->
                  (* Kill finished players: those who don't aren't
                     playing against pending opponents that don't have
                     ongoing games in the L1 *)
                  if not @@ Pkh_table.mem pending_opponents opponent then
                    Player.shutdown opponent
                  else return_unit)
            opponents)

module Types = struct
  type nonrec state = state

  type parameters = Interpreter_process.t
end

module Name = struct
  (* We only have a single coordinator in the node *)
  type t = unit

  let encoding = Data_encoding.unit

  let base =
    (* But we can have multiple instances in the unit tests. This is just to
       avoid conflicts in the events declarations. *)
    Refutation_game_event.Coordinator.section @ ["worker"]

  let pp _ _ = ()

  let equal () () = true
end

module Worker = Worker.MakeSingle (Name) (Request) (Types)

type worker = Worker.infinite Worker.queue Worker.t

module Handlers = struct
  type self = worker

  let on_request :
      type r request_error.
      worker -> (r, request_error) Request.t -> (r, request_error) result Lwt.t
      =
   fun w request ->
    let state = Worker.state w in
    match request with
    | Request.Process b -> protect @@ fun () -> on_process b state

  type launch_error = error trace

  let on_launch _w () (interpreter : Interpreter_process.t) =
    let module Interp = (val interpreter) in
    Lwt_result.return
      {
        interpreter;
        node_ctxt = Node_context.readonly Interp.node_ctxt;
        pending_opponents = Pkh_table.create 5;
      }

  let on_error (type a b) _w st (r : (a, b) Request.t) (errs : b) :
      [`Continue | `Shutdown] tzresult Lwt.t =
    let open Lwt_result_syntax in
    let request_view = Request.view r in
    let emit_and_return_errors errs =
      let*! () =
        Refutation_game_event.Coordinator.request_failed request_view st errs
      in
      return `Continue
    in
    match r with Request.Process _ -> emit_and_return_errors errs

  let on_completion _w r _ st =
    Refutation_game_event.Coordinator.request_completed (Request.view r) st

  let on_no_request _ = Lwt.return_unit

  let on_close _w = Lwt.return_unit
end

let table = Worker.create_table Queue

let worker_promise, worker_waker = Lwt.task ()

let start intepreter =
  let open Lwt_result_syntax in
  let*! () = Refutation_game_event.Coordinator.starting () in
  let+ worker = Worker.launch table () intepreter (module Handlers) in
  Lwt.wakeup worker_waker worker

let start_in_mode mode =
  let open Configuration in
  match mode with
  | Accuser | Bailout | Operator | Maintenance -> true
  | Observer | Batcher -> false
  | Custom ops -> purposes_matches_mode (Custom ops) [Operating]

let init (interpreter : Interpreter_process.t) =
  let open Lwt_result_syntax in
  match Lwt.state worker_promise with
  | Lwt.Return _ ->
      (* Worker already started, nothing to do. *)
      return_unit
  | Lwt.Fail exn ->
      (* Worker crashed, not recoverable. *)
      fail [Rollup_node_errors.No_refutation_coordinator; Exn exn]
  | Lwt.Sleep ->
      let module Interp = (val interpreter) in
      let mode = Interp.node_ctxt.config.mode in
      (* Never started, start it. *)
      if start_in_mode mode then start interpreter else return_unit

(* This is a refutation coordinator for a single scoru *)
let worker () =
  let open Result_syntax in
  match Lwt.state worker_promise with
  | Lwt.Return worker -> return worker
  | Lwt.Fail exn -> tzfail (Error_monad.error_of_exn exn)
  | Lwt.Sleep -> tzfail Rollup_node_errors.No_refutation_coordinator

let process b =
  let open Lwt_result_syntax in
  match worker () with
  | Ok w ->
      let*! (_pushed : bool) =
        Worker.Queue.push_request w (Request.Process b)
      in
      return_unit
  | Error (Rollup_node_errors.No_refutation_coordinator :: _) -> return_unit
  | Error e -> fail e

let shutdown () =
  let open Lwt_syntax in
  match worker () with
  | Error _ ->
      (* There is no refutation coordinator, nothing to do *)
      return_unit
  | Ok w ->
      (* Shut down all current refutation players *)
      let {interpreter = (module Interp); _} = Worker.state w in
      let* _ =
        let open Lwt_result_syntax in
        let* opponents = Interp.Refutation.current_games () in
        List.iter_es Interp.Refutation.shutdown opponents
      in
      Worker.shutdown w

let worker_status () =
  match Lwt.state worker_promise with
  | Lwt.Return _ -> `Running
  | Lwt.Fail exn -> `Crashed exn
  | Lwt.Sleep -> `Not_running
