(* open Tezos_crypto *)
(* open Tezos_base *)
(* open TzPervasives *)

let _reg_server_msg =
  {|{
  "options": {
    "challenge": "yaE3_cYSPxRfrbpvCbKfeXBg7mglF0wz7eDm8lcO3oo",
    "rp": {
      "name": "mc-wallet",
      "id": "dev.umamiwallet.com"
    },
    "user": {
      "id": "ZWU0YzM4ODgtMmRkYS00MDQxLTlhMGQtMmZlMzQ2Yjg4MjY1",
      "name": "ee4c3888-2dda-4041-9a0d-2fe346b88265",
      "displayName": ""
    },
    "pubKeyCredParams": [
      {
        "alg": -7,
        "type": "public-key"
      },
      {
        "alg": -257,
        "type": "public-key"
      },
      {
        "alg": -8,
        "type": "public-key"
      }
    ],
    "timeout": 60000,
    "attestation": "none",
    "excludeCredentials": [],
    "authenticatorSelection": {
      "residentKey": "preferred",
      "userVerification": "preferred",
      "authenticatorAttachment": "platform",
      "requireResidentKey": false
    },
    "extensions": {
      "credProps": true
    },
    "hints": []
  }
}|}

let _reg_client_answer =
  {|{
  "userId": "ee4c3888-2dda-4041-9a0d-2fe346b88265",
  "registrationResponse": {
    "id": "-Xhl_Ky1Se3PMZTXvFnbHQNM2KA",
    "rawId": "-Xhl_Ky1Se3PMZTXvFnbHQNM2KA",
    "response": {
      "attestationObject": "o2NmbXRkbm9uZWdhdHRTdG10oGhhdXRoRGF0YViYEMJBX8PvdYVfqUT8PiyDv-k_ZUREv5jnjoEz5MM7sOJdAAAAAPv8MAcVTk7MjAtuAgVX170AFPl4ZfystUntzzGU17xZ2x0DTNigpQECAyYgASFYILgq_qGCVk80ux3ElQAzdbA6k4hItiskVcWxkB2jKC_nIlgg64syTgVsFqpltditaexWwnVEiTXlHSmzgERdTGdTur0",
      "clientDataJSON": "eyJ0eXBlIjoid2ViYXV0aG4uY3JlYXRlIiwiY2hhbGxlbmdlIjoieWFFM19jWVNQeFJmcmJwdkNiS2ZlWEJnN21nbEYwd3o3ZURtOGxjTzNvbyIsIm9yaWdpbiI6Imh0dHBzOi8vZGV2LnVtYW1pd2FsbGV0LmNvbSIsImNyb3NzT3JpZ2luIjpmYWxzZX0",
      "transports": [
        "hybrid",
        "internal"
      ],
      "publicKeyAlgorithm": -7,
      "publicKey": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEuCr-oYJWTzS7HcSVADN1sDqTiEi2KyRVxbGQHaMoL-frizJOBWwWqmW12K1p7FbCdUSJNeUdKbOARF1MZ1O6vQ",
      "authenticatorData": "EMJBX8PvdYVfqUT8PiyDv-k_ZUREv5jnjoEz5MM7sOJdAAAAAPv8MAcVTk7MjAtuAgVX170AFPl4ZfystUntzzGU17xZ2x0DTNigpQECAyYgASFYILgq_qGCVk80ux3ElQAzdbA6k4hItiskVcWxkB2jKC_nIlgg64syTgVsFqpltditaexWwnVEiTXlHSmzgERdTGdTur0"
    },
    "type": "public-key",
    "clientExtensionResults": {
      "credProps": {
        "rk": true
      }
    },
    "authenticatorAttachment": "platform"
  }
}|}

let _auth_server_msg =
  {|{
  "options": {
    "rpId": "dev.umamiwallet.com",
    "challenge": "dVF4X6WMqV0sN6MEYhsW1Agn5PGJh3zl7OG7dhqvRJ8",
    "allowCredentials": [
      {
        "id": "_HZvSSm1YyGrqeQpNPtwKctVoyM",
        "transports": [
          "hybrid",
          "internal"
        ],
        "type": "public-key"
      }
    ],
    "timeout": 60000,
    "userVerification": "preferred"
  }
}
|}

let auth_client_answer =
  {|{
  "userId": "af84989d-2b02-4e22-abf5-6abcbff3a1ac",
  "authenticationResponse": {
    "id": "_HZvSSm1YyGrqeQpNPtwKctVoyM",
    "rawId": "_HZvSSm1YyGrqeQpNPtwKctVoyM",
    "response": {
      "authenticatorData": "EMJBX8PvdYVfqUT8PiyDv-k_ZUREv5jnjoEz5MM7sOIdAAAAAA",
      "clientDataJSON": "eyJ0eXBlIjoid2ViYXV0aG4uZ2V0IiwiY2hhbGxlbmdlIjoiZFZGNFg2V01xVjBzTjZNRVloc1cxQWduNVBHSmgzemw3T0c3ZGhxdlJKOCIsIm9yaWdpbiI6Imh0dHBzOi8vZGV2LnVtYW1pd2FsbGV0LmNvbSIsImNyb3NzT3JpZ2luIjpmYWxzZX0",
      "signature": "MEUCIQDfUDo-QxRBDXL9IE90PrhVGN90Eb8zsHXjxyI40vxa4QIgYCqfukzNNrwD0mrsl_sSEW1necJ98VuJzqGx0lWqRlg",
      "userHandle": "YWY4NDk4OWQtMmIwMi00ZTIyLWFiZjUtNmFiY2JmZjNhMWFj"
    },
    "type": "public-key",
    "clientExtensionResults": {},
    "authenticatorAttachment": "platform"
  }
}
|}

let () = Format.eprintf "%s@." auth_client_answer
