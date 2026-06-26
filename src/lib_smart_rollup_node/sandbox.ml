(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type params = {
  block_time : int64;
  genesis_timestamp : Time.Protocol.t;
  constants : Rollup_constants.protocol_constants;
}

type t = {
  params : params;
  mutable pending_messages : string list;  (** Stored in reverse order. *)
  forge_lock : Lwt_mutex.t;
  data_dir : string;
  mutable last_timestamp : Time.Protocol.t option;
}

let state_file ~data_dir = Filename.concat data_dir "sandbox_state.json"

let persisted_encoding =
  Data_encoding.(obj1 (req "last_timestamp" Time.Protocol.encoding))

let default_constants =
  {
    Rollup_constants.minimal_block_delay = 1L;
    delay_increment_per_round = 1L;
    sc_rollup =
      {
        challenge_window_in_blocks = 40;
        commitment_period_in_blocks = 20;
        reveal_activation_level =
          Some
            {
              blake2B = 0l;
              metadata = 0l;
              dal_page = 0l;
              dal_parameters = 0l;
              dal_attested_slots_validity_lag = 0l;
            };
        max_number_of_stored_cemented_commitments = 5;
        max_active_outbox_levels = 40;
        (* Inert in sandbox (Observer) mode, which never publishes commitments;
           kept comfortably above the commitment window. *)
        max_lookahead_in_blocks = 30_000l;
      };
    dal =
      {
        feature_enable = false;
        attestation_lag = 8;
        attestation_lags = [];
        dynamic_lag_enable = false;
        number_of_slots = 0;
        cryptobox_parameters =
          {
            redundancy_factor = 1;
            page_size = 4096;
            slot_size = 32768;
            number_of_shards = 1;
          };
      };
  }

let create ~data_dir params =
  let open Lwt_result_syntax in
  let file = state_file ~data_dir in
  let*! exists = Lwt_unix.file_exists file in
  let* last_timestamp =
    if not exists then return_none
    else
      let* json = Lwt_utils_unix.Json.read_file file in
      (* [destruct] raises on malformed or incompatible JSON; [catch] turns that
         into a [tzresult] (it never intercepts [Stack_overflow] /
         [Out_of_memory]) so a corrupt state file surfaces as a clean startup
         error instead of an uncaught exception. *)
      let*? timestamp =
        record_trace_eval
          (fun () -> error_of_fmt "Corrupt sandbox state file %s" file)
          (catch (fun () -> Data_encoding.Json.destruct persisted_encoding json))
      in
      return_some timestamp
  in
  return
    {
      params;
      pending_messages = [];
      forge_lock = Lwt_mutex.create ();
      data_dir;
      last_timestamp;
    }

let params t = t.params

let last_timestamp t = t.last_timestamp

let set_last_timestamp t timestamp =
  t.last_timestamp <- Some timestamp ;
  let json = Data_encoding.Json.construct persisted_encoding timestamp in
  Lwt_utils_unix.Json.write_file (state_file ~data_dir:t.data_dir) json

let add_messages t messages =
  t.pending_messages <- List.rev_append messages t.pending_messages

let take_messages t =
  let messages = List.rev t.pending_messages in
  t.pending_messages <- [] ;
  messages

let pending_count t = List.length t.pending_messages

let with_forge_lock t f = Lwt_mutex.with_lock t.forge_lock f

let make_shell ~level ~proto_level ~predecessor ~timestamp =
  {
    Block_header.level;
    proto_level;
    predecessor;
    timestamp;
    validation_passes = 4;
    operations_hash = Operation_list_list_hash.zero;
    fitness = [];
    context = Context_hash.zero;
  }

let make_header ~level ~proto_level ~predecessor ~timestamp =
  let shell = make_shell ~level ~proto_level ~predecessor ~timestamp in
  let hash =
    Block_hash.hash_bytes
      [
        Data_encoding.Binary.to_bytes_exn
          Block_header.shell_header_encoding
          shell;
      ]
  in
  {Layer1.hash; level; header = shell}

let genesis_header ~timestamp ~proto_level =
  make_header ~level:0l ~proto_level ~predecessor:Block_hash.zero ~timestamp

let synthetic_header ~(predecessor : Layer1.header) ~timestamp ~proto_level =
  make_header
    ~level:(Int32.succ predecessor.level)
    ~proto_level
    ~predecessor:predecessor.hash
    ~timestamp
