(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Signature = struct
  module Bls = Tezos_crypto__.Bls
  module Ed25519 = Tezos_crypto__.Ed25519
  module P256 = Tezos_crypto__.P256
  module Secp256k1 = Tezos_crypto__.Secp256k1
  include Tezos_crypto__.Signature_v1
end
