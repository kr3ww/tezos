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

    Supports signing of reveal, plain tez transfer, and delegation operations.
    Contract calls with parameters and baking operations are not yet supported. *)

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
  | Trezor_unsupported_operation of string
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
  let desc =
    "Trezor does not support this signing type; baking operations and \
     non-standard requests are not implemented"
  in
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
    ~id:"signer.trezor.unsupported_operation"
    ~title:"Unsupported Trezor operation"
    ~description:"This operation type is not supported for Trezor signing"
    ~pp:(fun ppf s -> Format.fprintf ppf "Unsupported Trezor operation: %s" s)
    Data_encoding.(obj1 (req "detail" string))
    (function Trezor_unsupported_operation s -> Some s | _ -> None)
    (fun s -> Trezor_unsupported_operation s)

let () =
  register_error_kind
    `Permanent
    ~id:"signer.trezor.unexpected_message"
    ~title:"Unexpected Trezor message"
    ~description:"Received an unexpected message type from the Trezor device"
    ~pp:(fun ppf t -> Format.fprintf ppf "Unexpected Trezor message type: %d" t)
    Data_encoding.(obj1 (req "message_type" int31))
    (function Trezor_unexpected_message t -> Some t | _ -> None)
    (fun t -> Trezor_unexpected_message t)

let () =
  let desc =
    "Trezor requires PIN entry but no interactive context is available. Use \
     `octez-client import secret key` to set up the key first."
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
  | s ->
      Error
        (Printf.sprintf
           "Unknown curve '%s' (expected ed25519, secp256k1, or secp256r1)"
           s)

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

  let tezos_sign_tx = 152

  let tezos_signed_tx = 153
end

(* ---- USB HID device identification -------------------------------------- *)

let is_trezor (di : Hidapi_lwt.device_info) =
  (* Old Trezor One *)
  (di.vendor_id = 0x534c && di.product_id = 0x0001)
  (* New Trezor One, Model T, Safe 3, Safe 5 *)
  || di.vendor_id = 0x1209
     && List.exists
          (fun p -> di.product_id = p)
          [0x53c0; 0x53c1; 0x53c3; 0x53c5]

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

  (* On macOS, hid_read_timeout can return 0 bytes immediately if the IOKit
     input-report callback has not yet fired after the preceding write — a
     race condition in the hidapi worker-thread model.  We therefore poll with
     short (200 ms) timeouts and retry on empty reads, giving the device up to
     30 seconds in total to respond. *)
  let wrap_read hid buf n =
    let open Lwt_result_syntax in
    let rec loop remaining_ms =
      if remaining_ms <= 0 then
        tzfail
          (Trezor_error
             "HID read timed out: device did not respond within 30 seconds")
      else
        let timeout_ms = min 200 remaining_ms in
        let*! res = Hidapi_lwt.read ~timeout:timeout_ms hid buf n in
        match res with
        | Error s -> tzfail (Trezor_error ("HID read error: " ^ s))
        | Ok 0 -> loop (remaining_ms - timeout_ms)
        | Ok cnt -> return cnt
    in
    loop 30_000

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
      then
        tzfail
          (Trezor_error
             (Printf.sprintf
                "Missing '?##' magic bytes in response (start=%d, got %02x \
                 %02x %02x %02x %02x)"
                start
                (Char.code (Bigstring.get buf start))
                (Char.code (Bigstring.get buf (start + 1)))
                (Char.code (Bigstring.get buf (start + 2)))
                (Char.code (Bigstring.get buf (start + 3)))
                (Char.code (Bigstring.get buf (start + 4)))))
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

  (** CTAPHID transport for devices accessible only via the FIDO HID interface
      (usage_page=0xF1D0).

      The Trezor FIDO interface passes CTAPHID_MSG payload bytes directly to
      its native HID handler.  Therefore the payload of each CTAPHID_MSG must
      be one or more complete native HID reports (64 bytes each) using the
      standard [?##] framing — the same bytes the device would receive on its
      native HID interface.  CTAPHID is purely a channel-management layer. *)
  module Ctaphid = struct
    let ctaphid_init_cmd = 0x06
    let ctaphid_msg_cmd = 0x03
    let ctaphid_error_cmd = 0x3f

    (** Allocate a CTAPHID channel on [hid]; returns the 4-byte channel ID. *)
    let get_channel hid =
      let open Lwt_result_syntax in
      (* Send CTAPHID_INIT to broadcast CID 0xFFFFFFFF *)
      let buf = Bigstring.make (chunk_size + 1) '\x00' in
      Bigstring.set buf 1 '\xff' ;
      Bigstring.set buf 2 '\xff' ;
      Bigstring.set buf 3 '\xff' ;
      Bigstring.set buf 4 '\xff' ;
      Bigstring.set buf 5 (Char.chr (ctaphid_init_cmd lor 0x80)) ;
      (* BCNTH=0x00 already zero; BCNTL=8 (nonce length) *)
      Bigstring.set buf 7 '\x08' ;
      String.iteri
        (fun i c -> Bigstring.set buf (8 + i) c)
        "\xde\xad\xbe\xef\x01\x02\x03\x04" ;
      let* () = wrap_write hid buf in
      let rbuf = Bigstring.make chunk_size '\x00' in
      let* _ = wrap_read hid rbuf chunk_size in
      let start = if Bigstring.get rbuf 0 = '\x00' then 1 else 0 in
      let cmd = Char.code (Bigstring.get rbuf (start + 4)) in
      if cmd land 0x7F <> ctaphid_init_cmd then
        tzfail
          (Trezor_error
             (Printf.sprintf
                "CTAPHID_INIT: unexpected response cmd 0x%02x"
                (cmd land 0x7F)))
      else
        (* Response payload: nonce(8) + new_cid(4) + ...
           data_start = start + 7;  new_cid is 8 bytes into the payload *)
        let new_cid =
          Bytes.init 4 (fun i -> Bigstring.get rbuf (start + 15 + i))
        in
        return new_cid

    (** Build native HID frames (64 bytes each, no 0x00 report-ID prefix)
        for a Trezor message.  These are the bytes the native HID interface
        would carry, and are used verbatim as the CTAPHID_MSG payload. *)
    let build_hid_payload ~msg_type data =
      let data_len = Bytes.length data in
      let n_cont =
        if data_len <= 55 then 0 else (data_len - 55 + 62) / 63
      in
      let payload = Bytes.make ((1 + n_cont) * chunk_size) '\x00' in
      (* First frame: [?, #, #, type(2BE), len(4BE), data(55)] *)
      Bytes.set payload 0 '?' ;
      Bytes.set payload 1 '#' ;
      Bytes.set payload 2 '#' ;
      Bytes.set payload 3 (Char.chr ((msg_type lsr 8) land 0xFF)) ;
      Bytes.set payload 4 (Char.chr (msg_type land 0xFF)) ;
      Bytes.set payload 5 (Char.chr ((data_len lsr 24) land 0xFF)) ;
      Bytes.set payload 6 (Char.chr ((data_len lsr 16) land 0xFF)) ;
      Bytes.set payload 7 (Char.chr ((data_len lsr 8) land 0xFF)) ;
      Bytes.set payload 8 (Char.chr (data_len land 0xFF)) ;
      let first_n = min 55 data_len in
      if first_n > 0 then Bytes.blit data 0 payload 9 first_n ;
      (* Continuation frames: each is [?, data(63)] at offset i*64 *)
      let rec fill_cont src_off frame_i =
        if src_off >= data_len then ()
        else
          let dst = frame_i * chunk_size in
          Bytes.set payload dst '?' ;
          let n = min 63 (data_len - src_off) in
          Bytes.blit data src_off payload (dst + 1) n ;
          fill_cont (src_off + n) (frame_i + 1)
      in
      fill_cont first_n 1 ;
      payload

    (** Parse native HID frames (64-byte blocks) received in a CTAPHID_MSG
        payload.  Returns [(msg_type, data)]. *)
    let parse_hid_payload payload =
      let payload_len = Bytes.length payload in
      if payload_len < 9 then
        error_with
          "CTAPHID_MSG: native HID payload too short (%d bytes)"
          payload_len
      else if
        Bytes.get payload 0 <> '?'
        || Bytes.get payload 1 <> '#'
        || Bytes.get payload 2 <> '#'
      then
        error_with
          "CTAPHID_MSG: missing ?## header (got %02x %02x %02x)"
          (Char.code (Bytes.get payload 0))
          (Char.code (Bytes.get payload 1))
          (Char.code (Bytes.get payload 2))
      else
        let msg_type =
          (Char.code (Bytes.get payload 3) lsl 8)
          lor Char.code (Bytes.get payload 4)
        in
        let msg_len =
          (Char.code (Bytes.get payload 5) lsl 24)
          lor (Char.code (Bytes.get payload 6) lsl 16)
          lor (Char.code (Bytes.get payload 7) lsl 8)
          lor Char.code (Bytes.get payload 8)
        in
        let msg_data = Bytes.make msg_len '\x00' in
        let first_n = min 55 msg_len in
        if first_n > 0 then Bytes.blit payload 9 msg_data 0 first_n ;
        (* Each continuation frame starts at frame_i*64 and begins with '?' *)
        let rec fill_cont frame_i dst_off =
          if dst_off >= msg_len then ()
          else
            let src = frame_i * chunk_size in
            let n = min 63 (msg_len - dst_off) in
            Bytes.blit payload (src + 1) msg_data dst_off n ;
            fill_cont (frame_i + 1) (dst_off + n)
        in
        fill_cont 1 first_n ;
        Ok (msg_type, msg_data)

    (** Send a raw [payload] (bytes) via CTAPHID_MSG init + continuation
        frames on channel [cid]. *)
    let send_ctaphid_msg hid ~cid payload =
      let open Lwt_result_syntax in
      let payload_len = Bytes.length payload in
      let frame = Bigstring.make (chunk_size + 1) '\x00' in
      Bytes.iteri (fun i c -> Bigstring.set frame (1 + i) c) cid ;
      Bigstring.set frame 5 (Char.chr (ctaphid_msg_cmd lor 0x80)) ;
      Bigstring.set frame 6 (Char.chr ((payload_len lsr 8) land 0xFF)) ;
      Bigstring.set frame 7 (Char.chr (payload_len land 0xFF)) ;
      let first_n = min 57 payload_len in
      Bigstring.blit_of_bytes payload 0 frame 8 first_n ;
      let* () = wrap_write hid frame in
      let rec send_cont offset seq =
        if offset >= payload_len then return_unit
        else
          let cont = Bigstring.make (chunk_size + 1) '\x00' in
          Bytes.iteri (fun i c -> Bigstring.set cont (1 + i) c) cid ;
          Bigstring.set cont 5 (Char.chr (seq land 0xFF)) ;
          let n = min 59 (payload_len - offset) in
          Bigstring.blit_of_bytes payload offset cont 6 n ;
          let* () = wrap_write hid cont in
          send_cont (offset + n) (seq + 1)
      in
      send_cont first_n 0

    (** Receive a CTAPHID_MSG and return its raw payload bytes. *)
    let recv_ctaphid_msg hid ~cid =
      let open Lwt_result_syntax in
      let buf = Bigstring.make chunk_size '\x00' in
      let* _ = wrap_read hid buf chunk_size in
      let start = if Bigstring.get buf 0 = '\x00' then 1 else 0 in
      let frame_cid = Bytes.init 4 (fun i -> Bigstring.get buf (start + i)) in
      if Bytes.compare frame_cid cid <> 0 then
        tzfail (Trezor_error "CTAPHID: CID mismatch in response")
      else
        let cmd = Char.code (Bigstring.get buf (start + 4)) in
        if cmd land 0x80 = 0 then
          tzfail (Trezor_error "CTAPHID: expected init frame in response")
        else
          let inner_cmd = cmd land 0x7F in
          if inner_cmd = ctaphid_error_cmd then
            let code = Char.code (Bigstring.get buf (start + 7)) in
            tzfail
              (Trezor_error (Printf.sprintf "CTAPHID error code 0x%02x" code))
          else if inner_cmd <> ctaphid_msg_cmd then
            tzfail
              (Trezor_error
                 (Printf.sprintf "CTAPHID: unexpected command 0x%02x" inner_cmd))
          else
            let total_len =
              (Char.code (Bigstring.get buf (start + 5)) lsl 8)
              lor Char.code (Bigstring.get buf (start + 6))
            in
            let payload = Bytes.make (max total_len 9) '\x00' in
            let data_start = start + 7 in
            let first_n = min (chunk_size - data_start) total_len in
            Bigstring.blit_to_bytes buf data_start payload 0 first_n ;
            let rec read_cont offset =
              if offset >= total_len then return_unit
              else
                let rbuf = Bigstring.make chunk_size '\x00' in
                let* _ = wrap_read hid rbuf chunk_size in
                let s = if Bigstring.get rbuf 0 = '\x00' then 1 else 0 in
                let n = min (chunk_size - s - 5) (total_len - offset) in
                Bigstring.blit_to_bytes rbuf (s + 5) payload offset n ;
                read_cont (offset + n)
            in
            let* () = read_cont first_n in
            return payload

    (** Send a Trezor message via CTAPHID_MSG using native HID framing. *)
    let write_msg hid ~cid ~msg_type data =
      send_ctaphid_msg hid ~cid (build_hid_payload ~msg_type data)

    (** Receive a Trezor message via CTAPHID_MSG using native HID framing. *)
    let read_msg hid ~cid =
      let open Lwt_result_syntax in
      let* payload = recv_ctaphid_msg hid ~cid in
      let*? result = parse_hid_payload payload in
      return result
  end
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
    device_id = Trezor_proto.find_string fields 6 |> Option.value ~default:"";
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
      let num_str = if hardened then String.sub s 0 (len - 1) else s in
      match int_of_string_opt num_str with
      | None -> error_with "Invalid BIP-32 path component: %s" s
      | Some n ->
          let v = Int32.of_int n in
          Ok (if hardened then Bip32_path.hard v else v)

  let parse uri =
    match Uri.scheme uri with
    | Some "trezor" -> (
        let name = Uri.host uri |> Option.value ~default:"" in
        let path_str = Uri.path uri in
        if String.equal name "" then Ok Any_trezor
        else
          let parts =
            String.split_on_char '/' path_str
            |> List.filter (fun s -> not (String.equal s ""))
          in
          match parts with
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

(* ---- Transport abstraction ---------------------------------------------- *)

(** Abstracts over native HID and CTAPHID transports.  Both [write_msg] and
    [read_msg] close over the [Hidapi_lwt.t] handle so callers need not carry
    it separately. *)
type transport = {
  write_msg : msg_type:int -> bytes -> unit tzresult Lwt.t;
  read_msg : unit -> (int * bytes) tzresult Lwt.t;
}

(* ---- Device session ----------------------------------------------------- *)

(** Open [dev], detect the appropriate transport (native HID or CTAPHID),
    send [Initialize], wait for [Features], then run [f transport trezor_id].
    Closes the handle afterwards even if [f] raises. *)
let with_trezor (dev : Hidapi_lwt.device_info) f =
  let open Lwt_result_syntax in
  let*! hid_opt = Hidapi_lwt.open_path dev.path in
  match hid_opt with
  | None -> tzfail (Trezor_device_not_found dev.path)
  | Some hid ->
      Lwt.finalize
        (fun () ->
          (* On macOS Sequoia/Tahoe the native Trezor HID interface
             (usage_page=0xFF00) may not be enumerable.  When only the FIDO
             HID interface (0xF1D0) is visible, we use CTAPHID to tunnel
             Trezor messages. *)
          let* transport =
            if dev.usage_page = 0xf1d0 then
              let* cid = Transport.Ctaphid.get_channel hid in
              return
                {
                  write_msg =
                    (fun ~msg_type data ->
                      Transport.Ctaphid.write_msg hid ~cid ~msg_type data);
                  read_msg =
                    (fun () -> Transport.Ctaphid.read_msg hid ~cid);
                }
            else
              return
                {
                  write_msg = Transport.write_msg hid;
                  read_msg = (fun () -> Transport.read_msg hid);
                }
          in
          let* () =
            transport.write_msg ~msg_type:Msg_type.initialize Bytes.empty
          in
          let rec wait_features () =
            let* mtype, data = transport.read_msg () in
            if mtype = Msg_type.features then
              let features = parse_features data in
              let trezor_id = Trezor_id.of_features dev.path features in
              f transport trezor_id
            else wait_features ()
          in
          wait_features ())
        (fun () -> Hidapi_lwt.close hid)

(* ---- Message exchange loop for public-key retrieval --------------------- *)

(** [exchange_for_pk trp ~cctxt_opt] drives the Trezor message exchange
    after a [TezosGetPublicKey] request has been sent, handling button
    confirmations, PIN entry, and passphrase entry.  Returns the public key
    on success. *)
let rec exchange_for_pk (trp : transport) ~(cctxt_opt : Client_context.io_wallet option) =
  let open Lwt_result_syntax in
  let* mtype, data = trp.read_msg () in
  if mtype = Msg_type.tezos_public_key then
    (* Field 1 contains the Tezos base58check-encoded public key as bytes. *)
    let fields = Trezor_proto.parse_fields data in
    match Trezor_proto.find_bytes fields 1 with
    | None -> tzfail (Trezor_error "TezosPublicKey: missing field 1")
    | Some pk_bytes -> (
        let pk_str = Bytes.to_string pk_bytes in
        match Signature.Public_key.of_b58check_opt pk_str with
        | None ->
            tzfail
              (Trezor_error
                 (Printf.sprintf "TezosPublicKey: invalid base58 key %S" pk_str))
        | Some pk -> return pk)
  else if mtype = Msg_type.button_request then
    let*! () =
      match cctxt_opt with
      | Some cctxt -> cctxt#message "Please confirm on your Trezor device"
      | None -> Lwt_io.eprintf "Please confirm on your Trezor device\n"
    in
    let* () =
      trp.write_msg ~msg_type:Msg_type.button_ack Bytes.empty
    in
    exchange_for_pk trp ~cctxt_opt
  else if mtype = Msg_type.pin_matrix_request then
    match cctxt_opt with
    | None -> tzfail Trezor_pin_required
    | Some cctxt ->
        let*! () =
          cctxt#message
            "Your Trezor is requesting a PIN.@ Enter the digits corresponding \
             to the positions shown on the device display (1=bottom-left ... \
             9=top-right)."
        in
        let* pin_bytes = cctxt#prompt_password "Trezor PIN: " in
        let pin = Bytes.to_string pin_bytes in
        let ack = Trezor_proto.encode_pin_matrix_ack ~pin in
        let* () =
          trp.write_msg ~msg_type:Msg_type.pin_matrix_ack ack
        in
        exchange_for_pk trp ~cctxt_opt
  else if mtype = Msg_type.passphrase_request then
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
    let* () = trp.write_msg ~msg_type:Msg_type.passphrase_ack ack in
    exchange_for_pk trp ~cctxt_opt
  else if mtype = Msg_type.failure then
    let fields = Trezor_proto.parse_fields data in
    let msg =
      Trezor_proto.find_string fields 2 |> Option.value ~default:"unknown error"
    in
    tzfail (Trezor_error msg)
  else tzfail (Trezor_unexpected_message mtype)

(** Send [TezosGetPublicKey] and drive the exchange until a public key is
    returned. [path] is relative to [tezos_root]. *)
let get_public_key (trp : transport) ~cctxt_opt ~curve ~path =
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
    trp.write_msg ~msg_type:Msg_type.tezos_get_public_key req
  in
  exchange_for_pk trp ~cctxt_opt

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
                 | Some n -> Printf.sprintf "No Trezor with name '%s' found" n))
        | (dev : Hidapi_lwt.device_info) :: rest -> (
            let*! result =
              with_trezor dev (fun trp trezor_id ->
                  let name_ok =
                    match required_name with
                    | None -> true
                    | Some n -> Trezor_id.matches_name trezor_id n
                  in
                  if name_ok then f trp trezor_id else return_none)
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

let get_pk_from_uri ~(cctxt_opt : Client_context.io_wallet option)
    (pk_uri : pk_uri) =
  let open Lwt_result_syntax in
  let* uri_t = Trezor_uri.parse (pk_uri :> Uri.t) |> Lwt.return in
  match uri_t with
  | Trezor_uri.Full_account {name = _; curve; path} ->
      use_trezor_or_fail ~trezor_uri:uri_t (fun trp _id ->
          let* pk = get_public_key trp ~cctxt_opt ~curve ~path in
          return_some pk)
  | _ ->
      tzfail
        (Trezor_error
           "Trezor URI must include a curve and derivation path to retrieve \
            the public key")

(* ---- Tezos operation binary parser ------------------------------------- *)

(** Minimal parser for the Tezos binary operation format.

    Each parser function operates on a mutable [reader] that tracks the
    current position.  Functions return [tzresult] and use [error_with] for
    parse errors, making them composable via [Result_syntax]. *)
module Tezos_bin = struct
  type reader = {data : bytes; mutable pos : int}

  let make_reader data = {data; pos = 0}

  let remaining r = Bytes.length r.data - r.pos

  let read_byte r =
    if r.pos >= Bytes.length r.data then
      error_with "Unexpected end of operation data"
    else
      let b = Char.code (Bytes.get r.data r.pos) in
      r.pos <- r.pos + 1 ;
      Ok b

  let read_bytes r n =
    if r.pos + n > Bytes.length r.data then
      error_with
        "Unexpected end of operation data: need %d more bytes, have %d"
        n
        (remaining r)
    else
      let b = Bytes.sub r.data r.pos n in
      r.pos <- r.pos + n ;
      Ok b

  (* Tezos zarith uses the same encoding as protobuf varint. *)
  let read_zarith r =
    if r.pos >= Bytes.length r.data then
      error_with "Unexpected end of zarith data"
    else
      let v, p = Trezor_proto.decode_varint r.data r.pos in
      r.pos <- p ;
      Ok v

  (* Parse contract_id (always 22 bytes on the wire).
     Returns (trezor_contract_tag, trezor_hash) where
     trezor_contract_tag is 0=Implicit, 1=Originated, and trezor_hash is:
     - 21 bytes (curve_byte ++ 20-byte pkh) for Implicit
     - 20 bytes for Originated *)
  let read_contract_id r =
    let open Result_syntax in
    let* kind = read_byte r in
    match kind with
    | 0 ->
        let* hash = read_bytes r 21 in
        return (0, hash)
    | 1 ->
        let* hash = read_bytes r 20 in
        let* _ = read_byte r in
        return (1, hash)
    | n -> error_with "Unknown contract_id kind byte %d" n

  (* Parse tagged public_key bytes; returns the full tagged key. *)
  let read_public_key r =
    let open Result_syntax in
    let* curve = read_byte r in
    let* key_len =
      match curve with
      | 0 -> return 32
      | 1 | 2 -> return 33
      | 3 -> return 48
      | n -> error_with "Unknown curve tag %d in public key" n
    in
    let* key_body = read_bytes r key_len in
    let pk = Bytes.create (1 + key_len) in
    Bytes.set pk 0 (Char.chr curve) ;
    Bytes.blit key_body 0 pk 1 key_len ;
    return pk

  let read_manager_common r =
    let open Result_syntax in
    let* source_tag, source_hash = read_contract_id r in
    let* fee = read_zarith r in
    let* counter = read_zarith r in
    let* gas_limit = read_zarith r in
    let* storage_limit = read_zarith r in
    return (source_tag, source_hash, fee, counter, gas_limit, storage_limit)

  type manager_op =
    | Reveal of {
        source_tag : int;
        source_hash : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        public_key : bytes;
      }
    | Transaction of {
        source_tag : int;
        source_hash : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        amount : int;
        dest_tag : int;
        dest_hash : bytes;
      }
    | Delegation of {
        source_tag : int;
        source_hash : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        delegate : (int * bytes) option;
      }

  let read_reveal r =
    let open Result_syntax in
    let* source_tag, source_hash, fee, counter, gas_limit, storage_limit =
      read_manager_common r
    in
    let* public_key = read_public_key r in
    return
      (Reveal
         {
           source_tag;
           source_hash;
           fee;
           counter;
           gas_limit;
           storage_limit;
           public_key;
         })

  let read_transaction r =
    let open Result_syntax in
    let* source_tag, source_hash, fee, counter, gas_limit, storage_limit =
      read_manager_common r
    in
    let* amount = read_zarith r in
    let* dest_tag, dest_hash = read_contract_id r in
    let* has_params = read_byte r in
    if has_params <> 0 then
      error_with
        "Contract calls with parameters are not yet supported by the Trezor \
         signer; use the remote signer for contract interactions"
    else
      return
        (Transaction
           {
             source_tag;
             source_hash;
             fee;
             counter;
             gas_limit;
             storage_limit;
             amount;
             dest_tag;
             dest_hash;
           })

  let read_delegation r =
    let open Result_syntax in
    let* source_tag, source_hash, fee, counter, gas_limit, storage_limit =
      read_manager_common r
    in
    let* has_delegate = read_byte r in
    let* delegate =
      if has_delegate = 0 then return None
      else
        (* delegate is a public_key_hash: curve_byte (1) + pkh (20) = 21 bytes *)
        let* hash = read_bytes r 21 in
        return (Some (0, hash))
    in
    return
      (Delegation
         {
           source_tag;
           source_hash;
           fee;
           counter;
           gas_limit;
           storage_limit;
           delegate;
         })

  let read_one_op r =
    let open Result_syntax in
    let* tag = read_byte r in
    match tag with
    | 107 -> read_reveal r
    | 108 -> read_transaction r
    | 110 -> read_delegation r
    | t ->
        error_with
          "Unsupported manager operation tag %d; Trezor signing supports only \
           reveal (107), transaction (108), and delegation (110)"
          t

  (** Parse a Tezos generic operation batch.
      [msg] is the raw bytes WITHOUT the watermark prefix.
      Returns [(branch, ops)] where [branch] is 32 bytes and [ops] holds
      between one and two parsed manager operations. *)
  let parse_batch msg =
    let open Result_syntax in
    if Bytes.length msg < 32 then
      error_with "Operation too short (need at least 32 bytes for branch)"
    else
      let branch = Bytes.sub msg 0 32 in
      let r = make_reader (Bytes.sub msg 32 (Bytes.length msg - 32)) in
      let* op1 = read_one_op r in
      if remaining r = 0 then return (branch, [op1])
      else
        let* op2 = read_one_op r in
        if remaining r = 0 then return (branch, [op1; op2])
        else
          error_with
            "Operation batches with more than 2 operations are not yet \
             supported by the Trezor signer"
end

(* ---- Build TezosSignTx protobuf component bytes ------------------------- *)

(** Convert a parsed operation list to the three optional component byte
    strings expected by [Trezor_proto.encode_tezos_sign_tx].
    Returns [(reveal_op, transaction_op, delegation_op)]. *)
let build_sign_tx_bytes ops =
  let open Result_syntax in
  match ops with
  | [
   Tezos_bin.Reveal
     {
       source_tag;
       source_hash;
       fee;
       counter;
       gas_limit;
       storage_limit;
       public_key;
     };
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source_tag
          ~source_hash
          ~fee
          ~counter
          ~gas_limit
          ~storage_limit
          ~public_key
      in
      return (Some reveal, None, None)
  | [
   Tezos_bin.Transaction
     {
       source_tag;
       source_hash;
       fee;
       counter;
       gas_limit;
       storage_limit;
       amount;
       dest_tag;
       dest_hash;
     };
  ] ->
      let tx =
        Trezor_proto.encode_transaction_op
          ~source_tag
          ~source_hash
          ~fee
          ~counter
          ~gas_limit
          ~storage_limit
          ~amount
          ~dest_tag
          ~dest_hash
      in
      return (None, Some tx, None)
  | [
   Tezos_bin.Delegation
     {source_tag; source_hash; fee; counter; gas_limit; storage_limit; delegate};
  ] ->
      let del =
        Trezor_proto.encode_delegation_op
          ~source_tag
          ~source_hash
          ~fee
          ~counter
          ~gas_limit
          ~storage_limit
          ~delegate
      in
      return (None, None, Some del)
  | [
   Tezos_bin.Reveal
     {
       source_tag = rt;
       source_hash = rh;
       fee = rf;
       counter = rc;
       gas_limit = rg;
       storage_limit = rs;
       public_key;
     };
   Tezos_bin.Transaction
     {
       source_tag = tt;
       source_hash = th;
       fee = tf;
       counter = tc;
       gas_limit = tg;
       storage_limit = ts;
       amount;
       dest_tag;
       dest_hash;
     };
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source_tag:rt
          ~source_hash:rh
          ~fee:rf
          ~counter:rc
          ~gas_limit:rg
          ~storage_limit:rs
          ~public_key
      in
      let tx =
        Trezor_proto.encode_transaction_op
          ~source_tag:tt
          ~source_hash:th
          ~fee:tf
          ~counter:tc
          ~gas_limit:tg
          ~storage_limit:ts
          ~amount
          ~dest_tag
          ~dest_hash
      in
      return (Some reveal, Some tx, None)
  | [
   Tezos_bin.Reveal
     {
       source_tag = rt;
       source_hash = rh;
       fee = rf;
       counter = rc;
       gas_limit = rg;
       storage_limit = rs;
       public_key;
     };
   Tezos_bin.Delegation
     {
       source_tag = dt;
       source_hash = dh;
       fee = df;
       counter = dc;
       gas_limit = dg;
       storage_limit = ds;
       delegate;
     };
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source_tag:rt
          ~source_hash:rh
          ~fee:rf
          ~counter:rc
          ~gas_limit:rg
          ~storage_limit:rs
          ~public_key
      in
      let del =
        Trezor_proto.encode_delegation_op
          ~source_tag:dt
          ~source_hash:dh
          ~fee:df
          ~counter:dc
          ~gas_limit:dg
          ~storage_limit:ds
          ~delegate
      in
      return (Some reveal, None, Some del)
  | _ ->
      error_with
        "Unsupported Trezor operation batch; supported combinations are: \
         single reveal, single transaction, single delegation, \
         reveal+transaction, or reveal+delegation"

(* ---- Message exchange loop for signing ---------------------------------- *)

(** [exchange_for_sign trp ~cctxt_opt] drives the Trezor message exchange
    after a [TezosSignTx] request has been sent, handling button confirmations,
    PIN entry, and passphrase entry.  Returns the raw 64-byte signature on
    success. *)
let rec exchange_for_sign (trp : transport) ~(cctxt_opt : Client_context.io_wallet option) =
  let open Lwt_result_syntax in
  let* mtype, data = trp.read_msg () in
  if mtype = Msg_type.tezos_signed_tx then
    let fields = Trezor_proto.parse_fields data in
    match Trezor_proto.find_bytes fields 1 with
    | None ->
        tzfail (Trezor_error "TezosSignedTx: missing signature field (field 1)")
    | Some sig_bytes ->
        if Bytes.length sig_bytes <> 64 then
          tzfail
            (Trezor_error
               (Printf.sprintf
                  "TezosSignedTx: unexpected signature length %d (expected 64)"
                  (Bytes.length sig_bytes)))
        else return sig_bytes
  else if mtype = Msg_type.button_request then
    let*! () =
      match cctxt_opt with
      | Some cctxt -> cctxt#message "Please confirm on your Trezor device"
      | None -> Lwt_io.eprintf "Please confirm on your Trezor device\n"
    in
    let* () =
      trp.write_msg ~msg_type:Msg_type.button_ack Bytes.empty
    in
    exchange_for_sign trp ~cctxt_opt
  else if mtype = Msg_type.pin_matrix_request then
    match cctxt_opt with
    | None -> tzfail Trezor_pin_required
    | Some cctxt ->
        let*! () =
          cctxt#message
            "Your Trezor is requesting a PIN.@ Enter the digits corresponding \
             to the positions shown on the device display (1=bottom-left ... \
             9=top-right)."
        in
        let* pin_bytes = cctxt#prompt_password "Trezor PIN: " in
        let pin = Bytes.to_string pin_bytes in
        let ack = Trezor_proto.encode_pin_matrix_ack ~pin in
        let* () =
          trp.write_msg ~msg_type:Msg_type.pin_matrix_ack ack
        in
        exchange_for_sign trp ~cctxt_opt
  else if mtype = Msg_type.passphrase_request then
    let fields = Trezor_proto.parse_fields data in
    let on_device =
      Trezor_proto.find_varint fields 1
      |> Option.map (fun v -> v <> 0)
      |> Option.value ~default:false
    in
    let passphrase = if on_device then "" else "" in
    let ack = Trezor_proto.encode_passphrase_ack ~passphrase in
    let* () = trp.write_msg ~msg_type:Msg_type.passphrase_ack ack in
    exchange_for_sign trp ~cctxt_opt
  else if mtype = Msg_type.failure then
    let fields = Trezor_proto.parse_fields data in
    let msg =
      Trezor_proto.find_string fields 2 |> Option.value ~default:"unknown error"
    in
    tzfail (Trezor_error msg)
  else tzfail (Trezor_unexpected_message mtype)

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
    let*! r =
      get_pk_from_uri ~cctxt_opt:(Some (io :> Client_context.io_wallet)) pk_uri
    in
    match r with
    | Error err -> Lwt.return (Error err)
    | Ok pk ->
        let pkh = pkh_of_pk pk in
        Global_cache.record pk_uri ~pkh ~pk ;
        return (pkh, Some pk)

  let sign ?version:_ ?watermark (sk_uri : sk_uri) msg =
    let open Lwt_result_syntax in
    match watermark with
    | Some Signature.Generic_operation -> (
        let* trezor_uri = Trezor_uri.parse (sk_uri :> Uri.t) |> Lwt.return in
        match trezor_uri with
        | Trezor_uri.Full_account {curve; path; _} ->
            let* branch, ops = Tezos_bin.parse_batch msg |> Lwt.return in
            let* reveal_op, transaction_op, delegation_op =
              build_sign_tx_bytes ops |> Lwt.return
            in
            let full_path = Bip32_path.tezos_root @ path in
            let req =
              Trezor_proto.encode_tezos_sign_tx
                ~address_n:full_path
                ~branch
                ~reveal_op
                ~transaction_op
                ~delegation_op
            in
            use_trezor_or_fail ~trezor_uri (fun trp _id ->
                let* () =
                  trp.write_msg ~msg_type:Msg_type.tezos_sign_tx req
                in
                let* sig_bytes = exchange_for_sign trp ~cctxt_opt:None in
                let signature =
                  match curve with
                  | Ed25519 ->
                      Signature.of_ed25519
                        (Signature.Ed25519.of_bytes_exn sig_bytes)
                  | Secp256k1 ->
                      Signature.of_secp256k1
                        (Signature.Secp256k1.of_bytes_exn sig_bytes)
                  | Secp256r1 ->
                      Signature.of_p256 (Signature.P256.of_bytes_exn sig_bytes)
                in
                return_some signature)
        | _ ->
            tzfail
              (Trezor_error
                 "Trezor URI must include a curve and derivation path for \
                  signing"))
    | _ -> tzfail Trezor_signing_not_implemented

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

let list_connected (cctxt : Client_context.full) =
  let open Lwt_result_syntax in
  let*! devs = Transport.enumerate () in
  match devs with
  | [] ->
      let*! () = cctxt#message "No Trezor devices found." in
      return_unit
  | _ ->
      let*! () =
        cctxt#message "Found %d Trezor device(s):" (List.length devs)
      in
      List.iter_es
        (fun (dev : Hidapi_lwt.device_info) ->
          let*! () =
            cctxt#message
              "  Trying device: path=%s  usage_page=0x%04x  interface_number=%d"
              dev.path
              dev.usage_page
              dev.interface_number
          in
          let*! result =
            with_trezor dev (fun _trp trezor_id ->
                let*! () =
                  cctxt#message
                    "  %a  (model: %s, label: %s)"
                    Trezor_id.pp
                    trezor_id
                    (trezor_id.features.model |> Option.value ~default:"unknown")
                    (trezor_id.features.label |> Option.value ~default:"(none)")
                in
                let*! () =
                  cctxt#message "    To use a key on this device, try:"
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
        devs

let commands () =
  let open Tezos_clic in
  [
    command
      ~group
      ~desc:"List connected Trezor devices."
      no_options
      (fixed ["list"; "connected"; "trezors"])
      (fun () cctxt -> list_connected cctxt);
  ]
