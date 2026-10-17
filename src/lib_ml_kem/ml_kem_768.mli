(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** ML-KEM-768 key encapsulation mechanism (FIPS 203).

    Secret keys are ephemeral: they cannot be serialised, and they are erased
    by {!decapsulate}, {!destroy}, or the garbage collector. A secret key must
    not be shared between domains, compared with polymorphic equality, or
    marshalled. *)

(** Type of an ephemeral decapsulation key. *)
type secret_key

(** The size of an encapsulation (public) key. *)
val public_key_size : int

(** The size of a ciphertext. *)
val ciphertext_size : int

(** The size of a shared secret. *)
val shared_secret_size : int

(** The size of a randomness value for key generation. *)
val key_gen_randomness_size : int

(** The size of a randomness value for encapsulation. *)
val encapsulation_randomness_size : int

(** [generate_key_pair ~seed] derives a decapsulation key and its
    [public_key_size] byte encapsulation key from [seed], which must be
    [key_gen_randomness_size] cryptographically random bytes. *)
val generate_key_pair : seed:bytes -> (secret_key * bytes, string) result

(** [encapsulate ~randomness public_key] validates [public_key] as required by
    FIPS 203 and returns a ciphertext and a shared secret. [randomness] must be
    [encapsulation_randomness_size] cryptographically random bytes. *)
val encapsulate : randomness:bytes -> bytes -> (bytes * bytes, string) result

(** [decapsulate secret_key ciphertext] returns the shared secret and erases
    [secret_key], whether or not it succeeds. A correctly sized but invalid
    ciphertext yields an unrelated secret (implicit rejection), so callers
    must confirm the derived key. *)
val decapsulate : secret_key -> bytes -> (bytes, string) result

(** [destroy secret_key] erases [secret_key]. Safe to call more than once. *)
val destroy : secret_key -> unit
