(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

(** Trezor hardware wallet signer backend.

    Supports Trezor One, Model T, Safe 3, and Safe 5 via USB HID.

    URI format: [trezor://<name>/<curve>[/<path>]]
    where [<name>] is the four-word device identifier from
    [octez-client list connected trezors], [<curve>] is one of
    [ed25519], [secp256k1], or [secp256r1], and [<path>] is a sequence
    of hardened BIP-32 components relative to [m/44'/1729'].

    Example: [trezor://calculating-meerkat-straight-beetle/ed25519/0h]

    Note: Transaction signing is not yet implemented. *)

open Client_keys

(* ---- BIP-32 path utilities ---------------------------------------------- *)

module Bip32_path = struct
  let hard = Int32.logor 0x8000_0000l

  let unhard = Int32.logand 0x7fff_ffffl

  let is_hard n = Int32.logand 0x8000_0000l n <> 0l

  (* Tezos BIP-44 root: m/44'/1729' *)
  let tezos_root = [hard 44l; hard 1729l]

  let pp_node ppf node =
    match is_hard node with
    | true -> Fmt.pf ppf "%ldh" (unhard node)
    | false -> Fmt.pf ppf "%ld" node

  let pp_path = Fmt.(list ~sep:(const char '/') pp_node)

  let string_of_path = Fmt.to_to_string pp_path
end

(* ---- Error types -------------------------------------------------------- *)

type error +=
  | Trezor_error of string
  | Trezor_device_not_found of string
  | Trezor_signing_not_implemented
  | Trezor_unexpected_message of int
  | Trezor_pin_required

let () =
  register_error_kind
    `Permanent
    ~id:"signer.trezor.error"
    ~title:"Trezor error"
    ~description:"Error communicating with a Trezor hardware wallet"
    ~pp:(fun ppf msg -> Format.fprintf ppf "Trezor error: %s" msg)
    Data_encoding.(obj1 (req "message" string))
    (function Trezor_error s -> Some s | _ -> None)
    (fun s -> Trezor_error s)

let () =
  register_error_kind
    `Permanent
    ~id:"signer.trezor.not_found"
    ~title:"Trezor device not found"
    ~description:"No matching Trezor device was found"
    ~pp:(fun ppf s -> Format.fprintf ppf "Trezor device not found: %s" s)
    Data_encoding.(obj1 (req "detail" string))
    (function Trezor_device_not_found s -> Some s | _ -> None)
    (fun s -> Trezor_device_not_found s)

let () =
  let desc = "Trezor transaction signing is not yet implemented" in
  register_error_kind
    `Permanent
    ~id:"signer.trezor.signing_not_implemented"
    ~title:"Trezor signing not implemented"
    ~description:desc
    ~pp:(fun ppf () -> Format.pp_print_string ppf desc)
    Data_encoding.empty
    (function Trezor_signing_not_implemented -> Some () | _ -> None)
    (fun () -> Trezor_signing_not_implemented)

let () =
  register_error_kind
    `Permanent
    ~id:"signer.trezor.unexpected_message"
    ~title:"Unexpected Trezor message"
    ~description:"Received an unexpected message type from the Trezor device"
    ~pp:(fun ppf t ->
      Format.fprintf ppf "Unexpected Trezor message type: %d" t)
    Data_encoding.(obj1 (req "message_type" int31))
    (function Trezor_unexpected_message t -> Some t | _ -> None)
    (fun t -> Trezor_unexpected_message t)

let () =
  let desc =
    "Trezor requires PIN entry but no interactive context is available. \
     Use `octez-client import secret key` to set up the key first."
  in
  register_error_kind
    `Permanent
    ~id:"signer.trezor.pin_required"
    ~title:"Trezor PIN required"
    ~description:desc
    ~pp:(fun ppf () -> Format.pp_print_string ppf desc)
    Data_encoding.empty
    (function Trezor_pin_required -> Some () | _ -> None)
    (fun () -> Trezor_pin_required)

(* ---- Curve type --------------------------------------------------------- *)

type curve = Ed25519 | Secp256k1 | Secp256r1

let curve_to_int = function Ed25519 -> 0 | Secp256k1 -> 1 | Secp256r1 -> 2

let curve_of_string = function
  | "ed25519" -> Ok Ed25519
  | "secp256k1" -> Ok Secp256k1
  | "secp256r1" -> Ok Secp256r1
  | s -> Error (Printf.sprintf "Unknown curve '%s' (expected ed25519, secp256k1, or secp256r1)" s)

let _curve_to_string = function
  | Ed25519 -> "ed25519"
  | Secp256k1 -> "secp256k1"
  | Secp256r1 -> "secp256r1"

(* ---- Trezor message type constants -------------------------------------- *)

module Msg_type = struct
  let initialize = 0
  let _success = 2
  let failure = 3
  let features = 17
  let pin_matrix_request = 18
  let pin_matrix_ack = 19
  let button_request = 26
  let button_ack = 27
  let passphrase_request = 41
  let passphrase_ack = 42
  let tezos_get_public_key = 150
  let tezos_public_key = 151
end

(* ---- USB HID device identification -------------------------------------- *)

let is_trezor (di : Hidapi_lwt.device_info) =
  (* Old Trezor One *)
  (di.vendor_id = 0x534c && di.product_id = 0x0001)
  (* New Trezor One, Model T, Safe 3, Safe 5 *)
  || (di.vendor_id = 0x1209
     && List.exists (fun p -> di.product_id = p) [0x53c0; 0x53c1; 0x53c3; 0x53c5])

(* ---- USB HID transport -------------------------------------------------- *)

(** Each HID report is 64 bytes. When writing we prepend a 1-byte report ID
    (0x00) giving 65 bytes total. When reading we receive 64 bytes (macOS does
    not include the report ID in read results). *)
module Transport = struct
  let chunk_size = 64

  let enumerate () =
    let open Lwt_syntax in
    let* devs = Hidapi_lwt.enumerate () in
    return (List.filter is_trezor devs)

  let wrap_write hid buf =
    let open Lwt_result_syntax in
    let*! res = Hidapi_lwt.write hid buf in
    match res with
    | Error s -> tzfail (Trezor_error ("HID write error: " ^ s))
    | Ok _ -> return_unit

  let wrap_read hid buf n =
    let open Lwt_result_syntax in
    let*! res = Hidapi_lwt.read ~timeout:30_000 hid buf n in
    match res with
    | Error s -> tzfail (Trezor_error ("HID read error: " ^ s))
    | Ok n -> return n

  (* Write continuation chunks (after the first). Each is 64 bytes:
     [report_id=0, '?', data(63 bytes, zero-padded]. *)
  let rec write_continuations hid data offset data_len =
    let open Lwt_result_syntax in
    if offset >= data_len then return_unit
    else
      let buf = Bigstring.make (chunk_size + 1) '\x00' in
      Bigstring.set buf 1 '?' ;
      let n = min 63 (data_len - offset) in
      Bigstring.blit_of_bytes data offset buf 2 n ;
      let* () = wrap_write hid buf in
      write_continuations hid data (offset + n) data_len

  (** [write_msg hid ~msg_type data] sends a complete Trezor message.
      The first HID report carries the [?##] header plus message type and
      length; subsequent reports carry the remaining payload. *)
  let write_msg hid ~msg_type data =
    let open Lwt_result_syntax in
    let data_len = Bytes.length data in
    (* First report: [0x00, '?', '#', '#', type(2BE), len(4BE), data(55)] *)
    let buf = Bigstring.make (chunk_size + 1) '\x00' in
    Bigstring.set buf 1 '?' ;
    Bigstring.set buf 2 '#' ;
    Bigstring.set buf 3 '#' ;
    Bigstring.set buf 4 (Char.chr ((msg_type lsr 8) land 0xff)) ;
    Bigstring.set buf 5 (Char.chr (msg_type land 0xff)) ;
    Bigstring.set buf 6 (Char.chr ((data_len lsr 24) land 0xff)) ;
    Bigstring.set buf 7 (Char.chr ((data_len lsr 16) land 0xff)) ;
    Bigstring.set buf 8 (Char.chr ((data_len lsr 8) land 0xff)) ;
    Bigstring.set buf 9 (Char.chr (data_len land 0xff)) ;
    let first_n = min 55 data_len in
    Bigstring.blit_of_bytes data 0 buf 10 first_n ;
    let* () = wrap_write hid buf in
    write_continuations hid data first_n data_len

  (* Read continuation chunks until [msg_len] bytes are filled. *)
  let rec read_continuations hid result offset msg_len =
    let open Lwt_result_syntax in
    if offset >= msg_len then return_unit
    else
      let buf = Bigstring.make chunk_size '\x00' in
      let* _n = wrap_read hid buf chunk_size in
      (* Some platforms prepend a 0x00 report ID byte. *)
      let start = if Bigstring.get buf 0 = '\x00' then 1 else 0 in
      let* () =
        if Bigstring.get buf start <> '?' then
          tzfail (Trezor_error "Missing '?' in continuation chunk")
        else return_unit
      in
      let data_off = start + 1 in
      let n = min (chunk_size - data_off) (msg_len - offset) in
      Bigstring.blit_to_bytes buf data_off result offset n ;
      read_continuations hid result (offset + n) msg_len

  (** [read_msg hid] reads a complete Trezor message, returning
      [(message_type, payload_bytes)]. *)
  let read_msg hid =
    let open Lwt_result_syntax in
    let buf = Bigstring.make chunk_size '\x00' in
    let* _n = wrap_read hid buf chunk_size in
    let start = if Bigstring.get buf 0 = '\x00' then 1 else 0 in
    let* () =
      if
        Bigstring.get buf start <> '?'
        || Bigstring.get buf (start + 1) <> '#'
        || Bigstring.get buf (start + 2) <> '#'
      then tzfail (Trezor_error "Missing '?##' magic bytes in response")
      else return_unit
    in
    let msg_type =
      (Char.code (Bigstring.get buf (start + 3)) lsl 8)
      lor Char.code (Bigstring.get buf (start + 4))
    in
    let msg_len =
      (Char.code (Bigstring.get buf (start + 5)) lsl 24)
      lor (Char.code (Bigstring.get buf (start + 6)) lsl 16)
      lor (Char.code (Bigstring.get buf (start + 7)) lsl 8)
      lor Char.code (Bigstring.get buf (start + 8))
    in
    let result = Bytes.make msg_len '\x00' in
    let hdr_end = start + 9 in
    let first_n = min (chunk_size - hdr_end) msg_len in
    Bigstring.blit_to_bytes buf hdr_end result 0 first_n ;
    let* () = read_continuations hid result first_n msg_len in
    return (msg_type, result)
end

(* ---- Features / device identity ---------------------------------------- *)

type trezor_features = {
  device_id : string;
  label : string option;
  model : string option;
  vendor : string option;
}

let parse_features data =
  let fields = Trezor_proto.parse_fields data in
  {
    device_id =
      Trezor_proto.find_string fields 6 |> Option.value ~default:"";
    label = Trezor_proto.find_string fields 10;
    model = Trezor_proto.find_string fields 22;
    vendor = Trezor_proto.find_string fields 1;
  }

module Trezor_id = struct
  type t = {
    features : trezor_features;
    name : Trezor_names.t;
    device_path : string;
  }

  let of_features device_path features =
    {
      features;
      name = Trezor_names.identify_device features.device_id;
      device_path;
    }

  let pp ppf {name; _} = Trezor_names.pp ppf name

  let to_name_string id = Format.asprintf "%a" pp id

  let matches_name id s = String.equal (to_name_string id) s
end

(* ---- URI parsing -------------------------------------------------------- *)

module Trezor_uri = struct
  type t =
    | Any_trezor
    | Named_trezor of string
    | Full_account of {name : string; curve : curve; path : int32 list}

  let parse_path_component s =
    let len = String.length s in
    if len = 0 then error_with "Empty BIP-32 path component"
    else
      let last = s.[len - 1] in
      let hardened = last = 'h' || last = '\'' in
      let num_str =
        if hardened then String.sub s 0 (len - 1) else s
      in
      match int_of_string_opt num_str with
      | None -> error_with "Invalid BIP-32 path component: %s" s
      | Some n ->
          let v = Int32.of_int n in
          Ok (if hardened then Bip32_path.hard v else v)

  let parse uri =
    match Uri.scheme uri with
    | Some "trezor" ->
        let name = Uri.host uri |> Option.value ~default:"" in
        let path_str = Uri.path uri in
        if String.equal name "" then Ok Any_trezor
        else
          let parts =
            String.split_on_char '/' path_str
            |> List.filter (fun s -> not (String.equal s ""))
          in
          (match parts with
          | [] -> Ok (Named_trezor name)
          | curve_str :: path_parts -> (
              match curve_of_string curve_str with
              | Error msg -> error_with "%s" msg
              | Ok curve ->
                  let path_r =
                    List.fold_left
                      (fun acc s ->
                        match acc with
                        | Error _ as e -> e
                        | Ok acc_list -> (
                            match parse_path_component s with
                            | Error _ as e -> e
                            | Ok v -> Ok (acc_list @ [v])))
                      (Ok [])
                      path_parts
                  in
                  Result.map
                    (fun path -> Full_account {name; curve; path})
                    path_r))
    | _ -> error_with "Expected a trezor:// URI"
end

(* ---- Device session ----------------------------------------------------- *)

(** Open [device_path], send [Initialize], wait for [Features], then run [f].
    Closes the handle afterwards even if [f] raises. *)
let with_trezor device_path f =
  let open Lwt_result_syntax in
  let*! hid_opt = Hidapi_lwt.open_path device_path in
  match hid_opt with
  | None -> tzfail (Trezor_device_not_found device_path)
  | Some hid ->
      Lwt.finalize
        (fun () ->
          let* () =
            Transport.write_msg hid ~msg_type:Msg_type.initialize Bytes.empty
          in
          let rec wait_features () =
            let* mtype, data = Transport.read_msg hid in
            if mtype = Msg_type.features then
              let features = parse_features data in
              let trezor_id =
                Trezor_id.of_features device_path features
              in
              f hid trezor_id
            else wait_features ()
          in
          wait_features ())
        (fun () -> Hidapi_lwt.close hid)

(* ---- Message exchange loop for public-key retrieval --------------------- *)

(** [exchange_for_pk hid ~cctxt_opt] drives the Trezor message exchange
    after a [TezosGetPublicKey] request has been sent, handling button
    confirmations, PIN entry, and passphrase entry.  Returns the public key
    on success. *)
let rec exchange_for_pk hid ~(cctxt_opt : Client_context.io_wallet option) =
  let open Lwt_result_syntax in
  let* mtype, data = Transport.read_msg hid in
  if mtype = Msg_type.tezos_public_key then
    (* Field 1 contains the Tezos base58check-encoded public key as bytes. *)
    let fields = Trezor_proto.parse_fields data in
    match Trezor_proto.find_bytes fields 1 with
    | None -> tzfail (Trezor_error "TezosPublicKey: missing field 1")
    | Some pk_bytes ->
        let pk_str = Bytes.to_string pk_bytes in
        (match Signature.Public_key.of_b58check_opt pk_str with
        | None ->
            tzfail
              (Trezor_error
                 (Printf.sprintf
                    "TezosPublicKey: invalid base58 key %S"
                    pk_str))
        | Some pk -> return pk)
  else if mtype = Msg_type.button_request then (
    let*! () =
      match cctxt_opt with
      | Some cctxt -> cctxt#message "Please confirm on your Trezor device"
      | None -> Lwt_io.eprintf "Please confirm on your Trezor device\n"
    in
    let* () =
      Transport.write_msg hid ~msg_type:Msg_type.button_ack Bytes.empty
    in
    exchange_for_pk hid ~cctxt_opt)
  else if mtype = Msg_type.pin_matrix_request then (
    match cctxt_opt with
    | None -> tzfail Trezor_pin_required
    | Some cctxt ->
        let*! () =
          cctxt#message
            "Your Trezor is requesting a PIN.@ Enter the digits \
             corresponding to the positions shown on the device display \
             (1=bottom-left ... 9=top-right)."
        in
        let* pin_bytes =
          cctxt#prompt_password "Trezor PIN: "
        in
        let pin = Bytes.to_string pin_bytes in
        let ack = Trezor_proto.encode_pin_matrix_ack ~pin in
        let* () =
          Transport.write_msg hid ~msg_type:Msg_type.pin_matrix_ack ack
        in
        exchange_for_pk hid ~cctxt_opt)
  else if mtype = Msg_type.passphrase_request then (
    (* If on_device = true the Trezor accepts the passphrase on its own
       screen; we just acknowledge with an empty body.  Otherwise we send
       an empty passphrase (no BIP-39 passphrase). *)
    let fields = Trezor_proto.parse_fields data in
    let on_device =
      Trezor_proto.find_varint fields 1
      |> Option.map (fun v -> v <> 0)
      |> Option.value ~default:false
    in
    let passphrase =
      if on_device then ""
      else
        match cctxt_opt with
        | None -> ""
        | Some _cctxt ->
            (* TODO: prompt for passphrase when needed *)
            ""
    in
    let ack = Trezor_proto.encode_passphrase_ack ~passphrase in
    let* () =
      Transport.write_msg hid ~msg_type:Msg_type.passphrase_ack ack
    in
    exchange_for_pk hid ~cctxt_opt)
  else if mtype = Msg_type.failure then
    let fields = Trezor_proto.parse_fields data in
    let msg =
      Trezor_proto.find_string fields 2
      |> Option.value ~default:"unknown error"
    in
    tzfail (Trezor_error msg)
  else tzfail (Trezor_unexpected_message mtype)

(** Send [TezosGetPublicKey] and drive the exchange until a public key is
    returned. [path] is relative to [tezos_root]. *)
let get_public_key hid ~cctxt_opt ~curve ~path =
  let open Lwt_result_syntax in
  let full_path = Bip32_path.tezos_root @ path in
  let show_display = Option.is_some cctxt_opt in
  let req =
    Trezor_proto.encode_tezos_get_public_key
      ~address_n:full_path
      ~show_display
      ~curve:(curve_to_int curve)
  in
  let* () =
    Transport.write_msg hid ~msg_type:Msg_type.tezos_get_public_key req
  in
  exchange_for_pk hid ~cctxt_opt

(* ---- Device discovery and selection ------------------------------------ *)

(** Enumerate connected Trezors, open each one, and run [f hid trezor_id].
    Returns the first [Some v] result from [f], or fails when all devices
    are exhausted. [cctxt_opt] is passed informatively so callers can capture
    it in the closure passed as [f]. *)
let use_trezor_or_fail ~(trezor_uri : Trezor_uri.t) f =
  let open Lwt_result_syntax in
  let*! devs = Transport.enumerate () in
  match devs with
  | [] ->
      tzfail
        (Trezor_device_not_found
           "No Trezor devices found. Is the device connected and unlocked?")
  | _ ->
      let required_name =
        match trezor_uri with
        | Trezor_uri.Any_trezor -> None
        | Trezor_uri.Named_trezor n -> Some n
        | Trezor_uri.Full_account {name; _} -> Some name
      in
      let rec loop = function
        | [] ->
            tzfail
              (Trezor_device_not_found
                 (match required_name with
                 | None -> "No usable Trezor device found"
                 | Some n ->
                     Printf.sprintf "No Trezor with name '%s' found" n))
        | (dev : Hidapi_lwt.device_info) :: rest -> (
            let*! result =
              with_trezor dev.path (fun hid trezor_id ->
                  let name_ok =
                    match required_name with
                    | None -> true
                    | Some n -> Trezor_id.matches_name trezor_id n
                  in
                  if name_ok then f hid trezor_id else return_none)
            in
            match result with
            | Ok (Some v) -> return v
            | Ok None -> loop rest
            | Error _ -> loop rest)
      in
      loop devs

(* ---- Public-key cache -------------------------------------------------- *)

module Global_cache = struct
  let cache :
      (Signature.Public_key_hash.t * Signature.Public_key.t)
      Client_keys.Pk_uri_hashtbl.t =
    Client_keys.Pk_uri_hashtbl.create 7

  let record pk_uri ~pkh ~pk =
    Client_keys.Pk_uri_hashtbl.replace cache pk_uri (pkh, pk)

  let get pk_uri = Client_keys.Pk_uri_hashtbl.find cache pk_uri
end

(* ---- Helpers ----------------------------------------------------------- *)

let pkh_of_pk = Signature.Public_key.hash

let get_pk_from_uri ~(cctxt_opt : Client_context.io_wallet option) (pk_uri : pk_uri) =
  let open Lwt_result_syntax in
  let* uri_t = Trezor_uri.parse (pk_uri :> Uri.t) |> Lwt.return in
  match uri_t with
  | Trezor_uri.Full_account {name = _; curve; path} ->
      use_trezor_or_fail ~trezor_uri:uri_t (fun hid _id ->
          let* pk = get_public_key hid ~cctxt_opt ~curve ~path in
          return_some pk)
  | _ ->
      tzfail
        (Trezor_error
           "Trezor URI must include a curve and derivation path to \
            retrieve the public key")

(* ---- Signer implementation --------------------------------------------- *)

module Signer_implementation : Client_keys.SIGNER = struct
  include Client_keys.Signature_type

  let scheme = "trezor"

  let title = "Built-in signer using a Trezor hardware wallet."

  let description =
    Printf.sprintf
      "Valid URIs are of the form\n\
      \  trezor://<name>/<curve>[/<path>]\n\
       where:\n\
      \  <name> is the four-word device identifier shown by\n\
      \         `octez-client list connected trezors`\n\
      \  <curve> is one of: ed25519, secp256k1, secp256r1\n\
      \  <path> is a BIP-32 path relative to m/%s\n\
       Example: trezor://calculating-meerkat-straight-beetle/ed25519/0h"
      Bip32_path.(string_of_path tezos_root)

  let neuterize (sk : sk_uri) =
    let open Lwt_result_syntax in
    let*? v = make_pk_uri (sk :> Uri.t) in
    return v

  let public_key pk_uri =
    let open Lwt_result_syntax in
    match Global_cache.get pk_uri with
    | Some (_, pk) -> return pk
    | None -> (
        let*! r = get_pk_from_uri ~cctxt_opt:None pk_uri in
        match r with
        | Error err -> failwith "%a" pp_print_trace err
        | Ok pk ->
            let pkh = pkh_of_pk pk in
            Global_cache.record pk_uri ~pkh ~pk ;
            return pk)

  let public_key_hash pk_uri =
    let open Lwt_result_syntax in
    match Global_cache.get pk_uri with
    | Some (pkh, pk) -> return (pkh, Some pk)
    | None ->
        let* pk = public_key pk_uri in
        return (pkh_of_pk pk, Some pk)

  let import_secret_key ~io pk_uri =
    let open Lwt_result_syntax in
    let*! r = get_pk_from_uri ~cctxt_opt:(Some (io :> Client_context.io_wallet)) pk_uri in
    match r with
    | Error err -> Lwt.return (Error err)
    | Ok pk ->
        let pkh = pkh_of_pk pk in
        Global_cache.record pk_uri ~pkh ~pk ;
        return (pkh, Some pk)

  let sign ?version:_ ?watermark:_ _sk_uri _msg =
    Lwt_result_syntax.tzfail Trezor_signing_not_implemented

  let deterministic_nonce _sk_uri _msg =
    Lwt_result_syntax.tzfail Trezor_signing_not_implemented

  let deterministic_nonce_hash _sk_uri _msg =
    Lwt_result_syntax.tzfail Trezor_signing_not_implemented

  let supports_deterministic_nonces _ = Lwt_result_syntax.return_false

  let list_known_keys _ =
    failwith "list_known_keys is not supported for Trezor devices"

  let bls_prove_possession ?override_pk:_ _sk_uri =
    Lwt_result_syntax.tzfail Trezor_signing_not_implemented
end

(* ---- CLI commands ------------------------------------------------------- *)

let group =
  {Tezos_clic.name = "trezor"; title = "Commands for Trezor hardware wallets"}

let commands () =
  let open Tezos_clic in
  let open Lwt_result_syntax in
  [
    command
      ~group
      ~desc:"List connected Trezor devices."
      no_options
      (fixed ["list"; "connected"; "trezors"])
      (fun () (cctxt : Client_context.full) ->
        let*! devs = Transport.enumerate () in
        match devs with
        | [] ->
            let*! () =
              cctxt#message "No Trezor devices found."
            in
            return_unit
        | _ ->
            let*! () =
              cctxt#message
                "Found %d Trezor device(s):"
                (List.length devs)
            in
            List.iter_es
              (fun (dev : Hidapi_lwt.device_info) ->
                let*! result =
                  with_trezor dev.path (fun _hid trezor_id ->
                      let*! () =
                        cctxt#message
                          "  %a  (model: %s, label: %s, path: %s)"
                          Trezor_id.pp
                          trezor_id
                          (trezor_id.features.model
                          |> Option.value ~default:"unknown")
                          (trezor_id.features.label
                          |> Option.value ~default:"(none)")
                          dev.path
                      in
                      let*! () =
                        cctxt#message
                          "    To use a key on this device, try:"
                      in
                      let*! () =
                        cctxt#message
                          "      octez-client import secret key my_trezor_key \
                           \"trezor://%a/ed25519/0h\""
                          Trezor_id.pp
                          trezor_id
                      in
                      return_some ())
                in
                match result with
                | Ok _ -> return_unit
                | Error err ->
                    let*! () =
                      cctxt#warning
                        "Could not read device at %s: %a"
                        dev.path
                        pp_print_trace
                        err
                    in
                    return_unit)
              devs);
  ]
