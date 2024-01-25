(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs, <contact@nomadic-labs.com>               *)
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

external force_linking : unit -> unit = "%opaque"

let () =
  (* Zarith-related encodings *)
  let open Data_encoding in
  Registration.register
    ~pp:Z.pp_print
    (def "ground.Z" ~description:"Arbitrary precision integers" z) ;
  Registration.register
    ~pp:Z.pp_print
    (def "ground.N" ~description:"Arbitrary precision natural numbers" n)

let () =
  (* zero-length encodings *)
  let open Data_encoding in
  Registration.register (def "ground.unit" unit) ;
  Registration.register
    (def "ground.empty" ~description:"An empty (0-field) object or tuple" empty) ;
  Registration.register (def "ground.null" ~description:"A null value" null)

let () =
  (* integers of various sizes encodings *)
  let open Data_encoding in
  Registration.register
    (def "ground.uint8" ~description:"Unsigned 8 bit integers" uint8) ;
  Registration.register
    (def "ground.int8" ~description:"Signed 8 bit integers" int8) ;
  Registration.register
    (def "ground.uint16" ~description:"Unsigned 16 bit integers" uint16) ;
  Registration.register
    (def "ground.int16" ~description:"Signed 16 bit integers" int16) ;
  Registration.register
    (def "ground.int31" ~description:"Signed 31 bit integers" int31) ;
  Registration.register
    (def "ground.int32" ~description:"Signed 32 bit integers" int32) ;
  Registration.register
    (def "ground.int64" ~description:"Signed 64 bit integers" int64)

let () =
  (* string encodings *)
  let open Data_encoding in
  Registration.register (def "ground.string" string) ;
  Registration.register (def "ground.variable.string" Variable.string) ;
  Registration.register (def "ground.bytes" bytes) ;
  Registration.register (def "ground.variable.bytes" Variable.bytes)

let () =
  (* misc other ground encodings *)
  let open Data_encoding in
  Registration.register (def "ground.bool" ~description:"Boolean values" bool) ;
  Registration.register
    (def "ground.float" ~description:"Floating point numbers" float)

let () =
  Registration.register
    (def "ground.json" ~description:"JSON values" Data_encoding.json)

let () =
  let open Lwt.Syntax in
  Lwt_main.run
    (Lwt_utils_unix.with_tempdir "tezos_encoding_registration_" (fun dirname ->
         (* GENESIS from `docs/doc_gen/node_helpers.ml` *)
         let genesis : Genesis.t =
           {
             time = Time.Protocol.of_notation_exn "2018-04-17T11:46:23Z";
             block =
               Block_hash.of_b58check_exn
                 "BLockGenesisGenesisGenesisGenesisGenesisa52f8bUWPcg";
             protocol =
               Protocol_hash.of_b58check_exn
                 "ProtoGenesisGenesisGenesisGenesisGenesisGenesk612im";
           }
         in
         let node_config =
           {
             Tezos_shell.Node.genesis;
             chain_name =
               Distributed_db_version.Name.of_string
                 "OCTEZ_CODEC_ENCODING_REGISTRATION";
             sandboxed_chain_name =
               Distributed_db_version.Name.of_string
                 "SANDBOXED_OCTEZ_CODEC_ENCODING_REGISTRATION";
             user_activated_upgrades = [];
             user_activated_protocol_overrides = [];
             operation_metadata_size_limit = Unlimited;
             internal_events = Tezos_base.Internal_event_config.empty;
             data_dir = dirname;
             store_root = Filename.concat dirname "store";
             context_root = Filename.concat dirname "context";
             protocol_root = Filename.concat dirname "protocol";
             patch_context = None;
             p2p = None;
             target = None;
             disable_mempool = true;
             enable_testchain = false;
             dal_config = Tezos_crypto_dal.Cryptobox.Config.default;
           }
         in
         let* node =
           Tezos_shell.Node.create
             ~sandboxed:false
             ?sandbox_parameters:None
             ~singleprocess:true
             ~version:Tezos_version_value.Bin_version.version_string
             ~commit_info:
               {Tezos_version.Node_version.commit_hash = ""; commit_date = ""}
             node_config
             Tezos_shell_services.Shell_limits.default_peer_validator_limits
             Tezos_shell_services.Shell_limits.default_block_validator_limits
             Tezos_shell_services.Shell_limits.default_prevalidator_limits
             Tezos_shell_services.Shell_limits.default_chain_validator_limits
             (Some Tezos_shell_services.History_mode.default)
         in
         let node =
           match node with
           | Error trace ->
               Format.eprintf
                 "Node initialisation failure:\n%a\n%!"
                 Error_monad.pp_print_trace
                 trace ;
               exit 1
           | Ok node -> node
         in
         let dir = Octez_node_directory.Directory.dir node in
         Tezos_rpc.Directory.register_encodings_of_directory dir ;
         Lwt.return_unit))

(* TODO: also register protocol RPCs.
   See `docs/doc_gen/rpc_doc.ml`'s `make_index` (line 377) *)
