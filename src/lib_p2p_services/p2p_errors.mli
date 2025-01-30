(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2020 Nomadic Labs <contact@nomadic-labs.com>                *)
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

(* P2P IO scheduler *)

type error += Connection_closed

type error += Connection_error

(* P2P socket *)

type error += Decipher_error

type error += Invalid_message_size

type error += Invalid_incoming_ciphertext_size

type error += Rejected_socket_connection

type error +=
  | Rejected_by_nack of {
      motive : P2p_rejection.t;
      alternative_points : P2p_point.Id.t list option;
    }

type error += Rejected_no_common_protocol of {announced : Network_version.t}

type error += Myself of P2p_connection.Id.t

type error += Not_enough_proof_of_work of P2p_peer.Id.t

type error += Invalid_auth

type error += Invalid_chunks_size of {value : int; min : int; max : int}

(* P2P conn *)

type error += Peer_discovery_disabled

(* P2P pool *)

type error += Pending_connection

type error += Connected

type error += Connection_failed

type error += Rejected of {peer : P2p_peer.Id.t; motive : P2p_rejection.t}

type error += Too_many_connections

type error += Private_mode

type error += Point_banned of P2p_point.Id.t

type error += Peer_banned of P2p_peer.Id.t

type error += P2p_layer_disabled

type error +=
  | Identity_check_failure of {
      point : P2p_point.Id.t;
      expected_peer_id : P2p_peer.Id.t;
      received_peer_id : P2p_peer.Id.t;
    }

(* P2P maintenance *)

type error += Maintenance_disabled

module Next : sig
  (** This module contains a different way for handling errors in the
     P2P library to avoid [tzresult]. Issues with [tzresult] are two folds:

     1. It hides the errors that some functions can issue, in particular non-fatal errors.

     2. It leads to a poor UX: Errors being abstract, it is not easy
     to understand what had happened. Many causes are grouped into the
     same error.

     This module introduces a pattern based on polymorphic variants
     that should make the code more extensible and leads to a better
     UX while being able to pattern-match exhaustively on errors.

      We still implement tztrace conversion functions for compatibility.
  *)

  (** Error raised by [P2p_io_scheduler]. *)
  type connection_error =
    [ `Pipe_closed  (** Alias for [Exn Lwt_pipe.Closed] *)
    | `Connection_lost of exn  (** Alias for [Connection_closed] *)
    | `Connection_closed_by_peer  (** Alias for [Connection_closed] *)
    | `Connection_locally_closed  (** Alias for [Connection_closed] *)
    | `Unexpected_error of exn ]
  (** Alias for [Exn exn] *)

  (** [tztrace_of_connection_error connection] returns a tztrace from a connection error. *)
  val tztrace_of_connection_error : connection_error -> tztrace

  (** This error is here to make the code defensive. It should be
      raised only if there is a logic error in the way the buffer is
      read. *)
  type buffer_reader_error =
    [ `Invalid_request of
      (* Object is here just to get named record without using records
         because this is unsupported with polymorphic variant. *)
      < expected : string
      ; pos : int64
      ; length_to_copy : int64
      ; buflen : int64 > ]

  type error +=
    | Invalid_read_request of {
        expected : string;
        pos : int64;
        length_to_copy : int64;
        buflen : int64;
      }

  (** [tztrace_of_buffer_reader_error buffer_reader_error] returns a
      tztrace from a buffer reader error. *)
  val tztrace_of_buffer_reader_error : buffer_reader_error -> tztrace

  (** This error is raised by P2p_socket. *)
  type encoding_error =
    [ `Decoding_error of Data_encoding.Binary.read_error
      (** Alias for [Tezos_base.Data_encoding_wrapper.Decoding_error]. *)
    | `Unexpected_size_of_decoded_buffer
      (** Alias for [Tezos_base.Data_encoding_wrapper.Unexpected_size_of_decoded_buffer]. *)
    | `Encoding_error of Data_encoding.Binary.write_error
      (** Alias for [Tezos_base.Data_encoding_wrapper.Encoding_error] *)
    | `Unexpected_size_of_encoded_value
      (** Alias for [Tezos_base.Data_encoding_wrapper.Unexpected_size_of_encoded_value]. *)
    ]

  (** [tztrace_of_encoding_error error] returns a tztrace from an
      encoding error. *)
  val tztrace_of_encoding_error : encoding_error -> tztrace
end
