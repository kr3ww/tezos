(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Functori, <contact@functori.com>                       *)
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

open Injector_sigs

module Make (I : Injector_sigs.S) = struct
  open I

  let name = "injector"

  type parameters = {
    base_dir : string;
    endpoint : Uri.t;
    data_dir : string;
    retention_period : int option;
    allowed_attempts : int option;
    injection_ttl : int option;
    signers : Signature.public_key_hash list;
    strategy : injection_strategy;
    tags : Parameters.Tag.t list;
    internal_events : Tezos_base.Internal_event_config.t;
    state : Parameters.state;
  }

  type never = |

  type _ request =
    | Add_operation : Parameters.Operation.t -> Inj_operation.Id.t request
    | Inject : unit request
    | Operation_status : Inj_operation.Id.t -> status option request
    | Shutdown : never request
    | Reconfigure_event_logging :
        Tezos_base_unix.Internal_event_unix.Configuration.t
        -> unit request

  type packed_request = Erequest : _ request -> packed_request

  let request_pp : type a. Format.formatter -> a request -> unit =
   fun ppf -> function
    | Add_operation o ->
        Format.fprintf ppf "add operation %a" Parameters.Operation.pp o
    | Inject -> Format.fprintf ppf "inject"
    | Operation_status h ->
        Format.fprintf ppf "operation status of %a" Inj_operation.Id.pp h
    | Shutdown -> Format.fprintf ppf "shutdown external injector"
    | Reconfigure_event_logging _ ->
        Format.fprintf ppf "reconfigure event logging"

  let strategy_encoding : injection_strategy Data_encoding.t =
    let open Data_encoding in
    union
      [
        case
          ~title:"each_block"
          (Tag 0)
          (constant "each_block")
          (function `Each_block -> Some () | _ -> None)
          (fun () -> `Each_block);
        case
          ~title:"delay_block"
          (Tag 1)
          (obj1 (req "delay_block" float))
          (function `Delay_block f -> Some f | _ -> None)
          (fun f -> `Delay_block f);
      ]

  let status_encoding : status Data_encoding.t =
    let open Data_encoding in
    union
      [
        case
          (Tag 0)
          ~title:"pending"
          ~description:"The message queued and pending injection."
          (obj2
             (req "status" (constant "pending"))
             (req "operation" Parameters.Operation.encoding))
          (function Pending op -> Some ((), op) | _ -> None)
          (fun ((), op) -> Pending op);
        case
          (Tag 1)
          ~title:"injected"
          ~description:
            "The message is injected as part of an L1 operation but it is not \
             included in a block."
          (obj3
             (req "status" (constant "injected"))
             (req "operation" Inj_operation.encoding)
             (req
                "layer1"
                (obj2
                   (req "operation_hash" Operation_hash.encoding)
                   (req "operation_index" int31))))
          (function
            | Injected {op; oph; op_index} -> Some ((), op, (oph, op_index))
            | _ -> None)
          (fun ((), op, (oph, op_index)) -> Injected {op; oph; op_index});
        case
          (Tag 2)
          ~title:"included"
          ~description:"The message is included in an inbox in an L1 block."
          (obj3
             (req "status" (constant "included"))
             (req "operation" Inj_operation.encoding)
             (req
                "layer1"
                (obj4
                   (req "operation_hash" Operation_hash.encoding)
                   (req "operation_index" int31)
                   (req "block_hash" Block_hash.encoding)
                   (req "level" int32))))
          (function
            | Included {op; oph; op_index; l1_block; l1_level} ->
                Some ((), op, (oph, op_index, l1_block, l1_level))
            | _ -> None)
          (fun ((), op, (oph, op_index, l1_block, l1_level)) ->
            Included {op; oph; op_index; l1_block; l1_level});
      ]

  let parameters_encoding =
    let open Data_encoding in
    conv
      (fun {
             base_dir;
             endpoint;
             data_dir;
             retention_period;
             allowed_attempts;
             injection_ttl;
             signers;
             strategy;
             tags;
             internal_events;
             state;
           } ->
        ( ( base_dir,
            endpoint,
            data_dir,
            retention_period,
            allowed_attempts,
            injection_ttl,
            signers,
            strategy,
            tags,
            internal_events ),
          state ))
      (fun ( ( base_dir,
               endpoint,
               data_dir,
               retention_period,
               allowed_attempts,
               injection_ttl,
               signers,
               strategy,
               tags,
               internal_events ),
             state ) ->
        {
          base_dir;
          endpoint;
          data_dir;
          retention_period;
          allowed_attempts;
          injection_ttl;
          signers;
          strategy;
          tags;
          internal_events;
          state;
        })
    @@ merge_objs
         (obj10
            (req "base_dir" string)
            (req "endpoint" Tezos_rpc.Encoding.uri_encoding)
            (req "data_dir" string)
            (opt "retention_period" int31)
            (opt "allowed_attempts" int31)
            (opt "injection_ttl" int31)
            (req "signers" (list Signature.Public_key_hash.encoding))
            (req "strategy" strategy_encoding)
            (req "tags" (list Parameters.Tag.encoding))
            (req "internal_events" Tezos_base.Internal_event_config.encoding))
         Parameters.state_encoding

  let request_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"add_operation"
          (Tag 0)
          (obj1 (req "add_operation" Parameters.Operation.encoding))
          (function Erequest (Add_operation o) -> Some o | _ -> None)
          (fun o -> Erequest (Add_operation o));
        case
          ~title:"inject"
          (Tag 1)
          (constant "inject")
          (function Erequest Inject -> Some () | _ -> None)
          (fun () -> Erequest Inject);
        case
          ~title:"operation_status"
          (Tag 2)
          (obj1 (req "operation_status" Inj_operation.Id.encoding))
          (function Erequest (Operation_status h) -> Some h | _ -> None)
          (fun h -> Erequest (Operation_status h));
        case
          ~title:"shutdown"
          (Tag 3)
          (constant "shutdown")
          (function Erequest Shutdown -> Some () | _ -> None)
          (fun () -> Erequest Shutdown);
        case
          (Tag 4)
          ~title:"reconfigure_event_logging"
          Tezos_base_unix.Internal_event_unix.Configuration.encoding
          (function
            | Erequest (Reconfigure_event_logging c) -> Some c | _ -> None)
          (fun c -> Erequest (Reconfigure_event_logging c));
      ]

  let result_encoding : type a. a request -> a Data_encoding.t = function
    | Add_operation _ -> Inj_operation.Id.encoding
    | Inject -> Data_encoding.unit
    | Operation_status _ -> Data_encoding.option status_encoding
    | Shutdown -> assert false
    | Reconfigure_event_logging _ -> Data_encoding.unit

  let magic = Bytes.of_string "OCTEZ_INJECTOR_MAGIC_0"

  let socket_path_prefix = "octez-injector-socket-"

  let socket_path ~socket_dir ~pid =
    let filename = Format.sprintf "%s%d" socket_path_prefix pid in
    Filename.concat socket_dir filename

  let internal_events {internal_events; _} = internal_events

  let reconfigure_event_logging_request config =
    Reconfigure_event_logging config

  let terminate_request = Erequest Shutdown

  let command_line_args _parameters ~socket_dir =
    (Some "octez-injector", ["--socket-dir"; socket_dir])
end
