(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                               *)
(*                                                                           *)
(*****************************************************************************)

(** Ephemeral X25519MLKEM768 key agreement.

    Key shares and shared secrets use the ML-KEM-first ordering of RFC 10024.
    This is a key agreement primitive, not TLS or peer authentication: callers
    must authenticate the shares and bind the handshake transcript to the
    derived channel key. *)

type initiator

(** A 64-byte hybrid secret, with no public serialization. *)
type shared_secret

val initiator_share_size : int

val responder_share_size : int

(** [initiate ()] generates fresh X25519 and ML-KEM-768 keys and returns the
    initiator state and its 1216-byte public share. Call [destroy] when the
    handshake finishes or is cancelled. *)
val initiate : unit -> (initiator * bytes, string) result

(** [respond share] validates the initiator's share and generates an ephemeral
    X25519 key and an ML-KEM encapsulation. Returns a 1120-byte reply and the
    hybrid secret. Rejects malformed shares and low-order X25519 points. *)
val respond : bytes -> (bytes * shared_secret, string) result

(** [complete state share] consumes the initiator state and returns the hybrid
    secret. The state is erased on success and failure. A correctly sized
    invalid ML-KEM ciphertext produces an unrelated secret (implicit rejection);
    callers must confirm the derived key before accepting a connection. *)
val complete : initiator -> bytes -> (shared_secret, string) result

(** Erase ephemeral secret keys. Safe to call more than once. *)
val destroy : initiator -> unit

(** [derive_channel_key secret ~transcript] consumes and erases [secret].
    Derives an XSalsa20-Poly1305 key with HKDF-SHA256, a hash of the complete
    transcript as salt, and an Octez P2P version 2 domain separator.
    [transcript] must be unambiguously encoded in initiator/responder order,
    including the version negotiation, identities, and both hybrid shares. *)
val derive_channel_key :
  shared_secret ->
  transcript:bytes list ->
  (Crypto_box.channel_key, string) result
