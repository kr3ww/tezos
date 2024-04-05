(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>                *)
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

(* We re-export {!Tezos_context_disk} under the name [Tezos_context] so that
   it is the default implementation one gets when opening this module. *)


open Tezos_event_logging

module Context_events = struct

   include Internal_event.Simple

let section = ["context";]

let checkout =
  declare_0
    ~section
    ~name:"checkout"
    ~msg:"checkout"
    ~level:Debug
    ()
let commit_genesis =
  declare_0
    ~section
    ~name:"commit_genesis"
    ~msg:"commit genesis"
    ~level:Debug
    ()

let commit =
   declare_0
      ~section
      ~name:"commit"
      ~msg:"commit"
      ~level:Debug
      ()

let hash =
   declare_0
      ~section
      ~name:"hash"
      ~msg:"hash"
      ~level:Debug
      ()

let init =
   declare_0
      ~section
      ~name:"init"
      ~msg:"init"
      ~level:Debug
      ()


end


include Tezos_context_disk

module Context = struct
   include Tezos_context_disk.Context
let checkout index key =
   let open Lwt.Syntax in
   let* () = Context_events.(emit checkout) () in
   Tezos_context_disk.Context.checkout index key

let commit ~time ?message context =
   let open Lwt.Syntax in
   let* () = Context_events.(emit commit) () in
   Tezos_context_disk.Context.commit ~time ?message context

let hash ~time ?message context =
   Tezos_context_disk.Context.hash ~time ?message context


let commit_genesis =
Tezos_context_disk.Context.commit_genesis

let init ?patch_context ?readonly ?index_log_size:tbl_log_size root =
   let open Lwt.Syntax in
   let* () = Context_events.(emit init) () in
Tezos_context_disk.Context.init ?patch_context ?readonly ?index_log_size:tbl_log_size root

end