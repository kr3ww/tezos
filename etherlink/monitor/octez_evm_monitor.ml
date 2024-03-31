(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2023 Functori <contact@functori.com>                        *)
(* Copyright (c) 2023 Marigold <contact@marigold.dev>                        *)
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

type head = {level : Z.t; timestamp : Tezos_base.Time.Protocol.t}

type monitor = {rollup : head; sequencer : head}

let monitor_encoding =
  let open Data_encoding in
  conv
    (fun {rollup; sequencer} ->
      (rollup.level, rollup.timestamp, sequencer.level, sequencer.timestamp))
    (fun (rollup_level, rollup_timestamp, sequencer_level, sequencer_timestamp) ->
      {
        rollup = {level = rollup_level; timestamp = rollup_timestamp};
        sequencer = {level = sequencer_level; timestamp = sequencer_timestamp};
      })
    (obj4
       (req "rollup_level" z)
       (req "rollup_timestamp" Tezos_base.Time.Protocol.encoding)
       (req "sequencer_level" z)
       (req "sequencer_timestamp" Tezos_base.Time.Protocol.encoding))

let dummy_head () =
  {level = Z.of_int 1000; timestamp = Evm_node_lib_dev.Helpers.now ()}

let dummy_monitor () = {rollup = dummy_head (); sequencer = dummy_head ()}

let monitor_to_string monitor =
  Data_encoding.Json.construct monitor_encoding monitor
  |> Data_encoding.Json.to_string

let () =
  Dream.run ~port:8555 @@ Dream.logger
  @@ Dream.router
       [
         Dream.get "/" (fun _ ->
             let monitor = dummy_monitor () |> monitor_to_string in
             Dream.json monitor);
       ]
