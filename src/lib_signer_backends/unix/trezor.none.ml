(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

type error += NoTrezorSupport

let () =
  register_error_kind
    `Permanent
    ~id:"signer.trezor"
    ~title:"No Trezor support"
    ~description:
      "This client has been compiled without support for Trezor hardware \
       wallets"
    ~pp:(fun ppf () ->
      Format.fprintf
        ppf
        "This client has been compiled without support for Trezor hardware \
         wallets")
    Data_encoding.empty
    (function NoTrezorSupport -> Some () | _ -> None)
    (fun () -> NoTrezorSupport)

module Signer_implementation : Client_keys.SIGNER = struct
  include Client_keys.Signature_type

  let scheme = "no_trezor"

  let title = "Fake signer when Trezor hardware wallet support is disabled"

  let description =
    "In order to use a Trezor hardware wallet, recompile with the hidapi-lwt \
     library installed"

  let neuterize _sk = Lwt_result_syntax.tzfail NoTrezorSupport

  let public_key _sk_uri = Lwt_result_syntax.tzfail NoTrezorSupport

  let public_key_hash _sk_uri = Lwt_result_syntax.tzfail NoTrezorSupport

  let import_secret_key ~io:_ _pk_uri = Lwt_result_syntax.tzfail NoTrezorSupport

  let sign ?version:_ ?watermark:_ _sk_uri _msg =
    Lwt_result_syntax.tzfail NoTrezorSupport

  let deterministic_nonce _sk_uri _msg =
    Lwt_result_syntax.tzfail NoTrezorSupport

  let deterministic_nonce_hash _sk_uri _msg =
    Lwt_result_syntax.tzfail NoTrezorSupport

  let supports_deterministic_nonces _ = Lwt_result_syntax.return_false

  let list_known_keys _ = Lwt_result_syntax.tzfail NoTrezorSupport

  let bls_prove_possession ?override_pk:_ _ =
    Lwt_result_syntax.tzfail NoTrezorSupport
end

let list_connected _ = Lwt_result_syntax.tzfail NoTrezorSupport

let commands () = []
