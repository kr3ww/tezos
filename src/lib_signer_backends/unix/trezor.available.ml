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
  | Trezor_reveal_not_supported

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
    ~id:"signer.trezor.reveal_not_supported"
    ~title:"Trezor reveal not supported"
    ~description:
      "The current Trezor firmware does not support Reveal operations for the \
       current Tezos protocol: the firmware omits the proof field that was \
       added in the Paris protocol upgrade.  To use this account, reveal it \
       first via a Tezos web wallet that supports Trezor (such as Brisket), \
       then subsequent transfers and delegations will work normally."
    ~pp:(fun ppf () ->
      Format.pp_print_string
        ppf
        "Trezor firmware does not support Reveal operations for the current \
         Tezos protocol (proof field missing, added in Paris).  Reveal this \
         account first via a Tezos web wallet that supports Trezor.")
    Data_encoding.empty
    (function Trezor_reveal_not_supported -> Some () | _ -> None)
    (fun () -> Trezor_reveal_not_supported)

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

  let tezos_get_public_key = 154

  let tezos_public_key = 155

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
end

(** Trezor Bridge (trezord) HTTP API.

    On macOS Sequoia / Tahoe the native Trezor HID interface
    (usage_page=0xFF00) is blocked by IOKit; only the FIDO interface
    (usage_page=0xF1D0) is accessible via hidapi, and CTAPHID_MSG
    tunnelling does not work (the Trezor FIDO app treats it as U2F).

    When Trezor Suite is installed it ships [trezord-go], which runs as a
    local daemon and exposes an HTTP API on 127.0.0.1:21325.  The Bridge
    module speaks to that daemon using raw HTTP/1.0 over a TCP socket (no
    additional library required). *)
module Bridge = struct
  let host = "127.0.0.1"

  let port = 21325

  (** Make a raw HTTP/1.0 POST request.  Returns [(status_code, body)]. *)
  let http_post path request_body =
    let open Lwt_result_syntax in
    Lwt.catch
      (fun () ->
        let*! addrs =
          Lwt_unix.getaddrinfo
            host
            (string_of_int port)
            [Unix.AI_SOCKTYPE Unix.SOCK_STREAM]
        in
        match addrs with
        | [] ->
            tzfail
              (Trezor_error
                 (Printf.sprintf
                    "Trezor Bridge: cannot resolve %s:%d"
                    host
                    port))
        | {Unix.ai_family; ai_socktype; ai_protocol; ai_addr; _} :: _ ->
            let sock = Lwt_unix.socket ai_family ai_socktype ai_protocol in
            Lwt_unix.set_close_on_exec sock ;
            let*! () = Lwt_unix.connect sock ai_addr in
            let ic = Lwt_io.of_fd ~mode:Lwt_io.Input sock in
            let oc = Lwt_io.of_fd ~mode:Lwt_io.Output sock in
            let request =
              Printf.sprintf
                "POST %s HTTP/1.0\r\n\
                 Host: %s:%d\r\n\
                 Content-Type: application/json\r\n\
                 Content-Length: %d\r\n\
                 Origin: https://bridge.trezor.io\r\n\
                 \r\n\
                 %s"
                path
                host
                port
                (String.length request_body)
                request_body
            in
            let*! () = Lwt_io.write oc request in
            let*! () = Lwt_io.flush oc in
            let*! status_line = Lwt_io.read_line ic in
            let status_code =
              try int_of_string (String.sub status_line 9 3) with _ -> 0
            in
            let rec skip_headers () =
              let*! line = Lwt_io.read_line ic in
              if String.equal (String.trim line) "" then Lwt.return_unit
              else skip_headers ()
            in
            let*! () = skip_headers () in
            let*! body = Lwt_io.read ic in
            let*! () = Lwt_io.close ic in
            return (status_code, String.trim body))
      (fun exn ->
        tzfail
          (Trezor_error
             (Printf.sprintf
                "Trezor Bridge is not running at %s:%d (%s).\n\
                 On macOS, install and launch Trezor Suite \
                 (https://trezor.io/trezor-suite) to enable Trezor support, or \
                 start the standalone bridge: \
                 https://github.com/trezor/trezord-go/releases"
                host
                port
                (Printexc.to_string exn))))

  (** Extract all values for a string key from simple JSON, e.g. all
      ["path":"value"] occurrences.  Non-recursive; handles only flat objects
      and one-level arrays. *)
  let json_string_fields json key =
    let search = "\"" ^ key ^ "\":\"" in
    let slen = String.length search in
    let jlen = String.length json in
    let rec find i acc =
      if i + slen > jlen then List.rev acc
      else if String.sub json i slen = search then
        let start = i + slen in
        let rec end_of_value j =
          if j >= jlen || json.[j] = '"' then
            (j + 1, String.sub json start (j - start))
          else end_of_value (j + 1)
        in
        let next_i, v = end_of_value start in
        find next_i (v :: acc)
      else find (i + 1) acc
    in
    find 0 []

  (** Enumerate connected Trezor devices via the Bridge. Returns device paths. *)
  let enumerate () =
    let open Lwt_result_syntax in
    let* status, body = http_post "/enumerate" "" in
    if status <> 200 then
      tzfail
        (Trezor_error
           (Printf.sprintf "Trezor Bridge /enumerate returned %d" status))
    else return (json_string_fields body "path")

  (** Acquire an exclusive session for [device_path].  Pass ["null"] for
      [prev_session] when opening fresh. Returns the session token. *)
  let acquire device_path prev_session =
    let open Lwt_result_syntax in
    let enc = String.concat "%3A" (String.split_on_char ':' device_path) in
    let url = Printf.sprintf "/acquire/%s/%s" enc prev_session in
    let* status, body = http_post url "" in
    if status <> 200 then
      tzfail
        (Trezor_error
           (Printf.sprintf "Trezor Bridge /acquire returned %d: %s" status body))
    else
      match json_string_fields body "session" with
      | [] ->
          tzfail
            (Trezor_error
               (Printf.sprintf
                  "Trezor Bridge /acquire: no session in response: %s"
                  body))
      | session :: _ -> return session

  (** Send a Trezor message via [/call/{session}] and return the response. *)
  let call session ~msg_type data =
    let open Lwt_result_syntax in
    let data_len = Bytes.length data in
    let header = Bytes.create 6 in
    Bytes.set header 0 (Char.chr ((msg_type lsr 8) land 0xFF)) ;
    Bytes.set header 1 (Char.chr (msg_type land 0xFF)) ;
    Bytes.set header 2 (Char.chr ((data_len lsr 24) land 0xFF)) ;
    Bytes.set header 3 (Char.chr ((data_len lsr 16) land 0xFF)) ;
    Bytes.set header 4 (Char.chr ((data_len lsr 8) land 0xFF)) ;
    Bytes.set header 5 (Char.chr (data_len land 0xFF)) ;
    let msg = Bytes.cat header data in
    let hex_msg = Hex.show (Hex.of_bytes msg) in
    let url = Printf.sprintf "/call/%s" session in
    let* status, body = http_post url hex_msg in
    if status <> 200 then
      tzfail
        (Trezor_error
           (Printf.sprintf "Trezor Bridge /call returned %d: %s" status body))
    else
      let resp_bytes =
        Hex.to_bytes (`Hex body) |> Option.value ~default:Bytes.empty
      in
      let resp_len = Bytes.length resp_bytes in
      if resp_len < 6 then
        tzfail
          (Trezor_error
             (Printf.sprintf
                "Trezor Bridge /call: response too short (%d bytes)"
                resp_len))
      else
        let resp_type =
          (Char.code (Bytes.get resp_bytes 0) lsl 8)
          lor Char.code (Bytes.get resp_bytes 1)
        in
        let resp_data_len =
          (Char.code (Bytes.get resp_bytes 2) lsl 24)
          lor (Char.code (Bytes.get resp_bytes 3) lsl 16)
          lor (Char.code (Bytes.get resp_bytes 4) lsl 8)
          lor Char.code (Bytes.get resp_bytes 5)
        in
        let available = resp_len - 6 in
        let take = min resp_data_len available in
        return (resp_type, Bytes.sub resp_bytes 6 take)

  (** Release a Bridge session. Errors are ignored (best-effort cleanup). *)
  let release session =
    let url = Printf.sprintf "/release/%s" session in
    Lwt.map (fun _ -> ()) (Lwt_result.map (fun _ -> ()) (http_post url ""))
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

(** Initialize [transport], wait for [Features], then run [f transport
    trezor_id].  Used by both the native-HID and Bridge paths. *)
let initialize_and_run dev_path transport f =
  let open Lwt_result_syntax in
  let* () = transport.write_msg ~msg_type:Msg_type.initialize Bytes.empty in
  let rec wait_features () =
    let* mtype, data = transport.read_msg () in
    if mtype = Msg_type.features then
      let features = parse_features data in
      let trezor_id = Trezor_id.of_features dev_path features in
      f transport trezor_id
    else wait_features ()
  in
  wait_features ()

(** Open [dev] and run [f transport trezor_id].

    - For native HID devices (usage_page ≠ 0xF1D0) we open the HID handle
      directly and use the standard [?##]-framed transport.
    - For FIDO HID devices (usage_page = 0xF1D0, common on macOS Tahoe+)
      the native interface is inaccessible; we delegate to the Trezor Bridge
      daemon (trezord-go) via its HTTP API on 127.0.0.1:21325.

    Closes the handle / releases the session when [f] completes. *)
let with_trezor (dev : Hidapi_lwt.device_info) f =
  let open Lwt_result_syntax in
  if dev.usage_page = 0xf1d0 then
    (* FIDO HID only — route through Trezor Bridge *)
    let* bridge_paths = Bridge.enumerate () in
    match bridge_paths with
    | [] ->
        tzfail
          (Trezor_error
             "Native Trezor HID is inaccessible on this OS. Install Trezor \
              Suite (which includes the Trezor Bridge daemon) to use your \
              Trezor on macOS.")
    | bridge_path :: _ ->
        let* session = Bridge.acquire bridge_path "null" in
        Lwt.finalize
          (fun () ->
            let pending = ref None in
            let transport =
              {
                write_msg =
                  (fun ~msg_type data ->
                    pending := Some (msg_type, data) ;
                    return_unit);
                read_msg =
                  (fun () ->
                    match !pending with
                    | None ->
                        tzfail
                          (Trezor_error
                             "Bridge: read_msg called without a prior write_msg")
                    | Some (msg_type, data) ->
                        pending := None ;
                        Bridge.call session ~msg_type data);
              }
            in
            initialize_and_run dev.path transport f)
          (fun () -> Bridge.release session)
  else
    (* Native HID transport *)
    let*! hid_opt = Hidapi_lwt.open_path dev.path in
    match hid_opt with
    | None -> tzfail (Trezor_device_not_found dev.path)
    | Some hid ->
        Lwt.finalize
          (fun () ->
            let transport =
              {
                write_msg = Transport.write_msg hid;
                read_msg = (fun () -> Transport.read_msg hid);
              }
            in
            initialize_and_run dev.path transport f)
          (fun () -> Hidapi_lwt.close hid)

(* ---- Hex dump helper (also used in the proof-stripping section below) ---- *)

let hex_of_bytes b =
  let n = Bytes.length b in
  let buf = Buffer.create (n * 2) in
  for i = 0 to n - 1 do
    Buffer.add_string buf (Printf.sprintf "%02x" (Char.code (Bytes.get b i)))
  done ;
  Buffer.contents buf

(* ---- Message exchange loop for public-key retrieval --------------------- *)

(** [exchange_for_pk trp ~cctxt_opt] drives the Trezor message exchange
    after a [TezosGetPublicKey] request has been sent, handling button
    confirmations, PIN entry, and passphrase entry.  Returns the public key
    on success. *)
let rec exchange_for_pk (trp : transport)
    ~(cctxt_opt : Client_context.io_wallet option) =
  let open Lwt_result_syntax in
  let* mtype, data = trp.read_msg () in
  Printf.eprintf "[trezor] exchange_for_pk: mtype=%d\n%!" mtype ;
  if mtype = Msg_type.tezos_public_key then
    let fields = Trezor_proto.parse_fields data in
    (* Dump raw TezosPublicKey fields for diagnostics. *)
    List.iter
      (fun (n, v) ->
        match v with
        | Trezor_proto.Varint i ->
            Printf.eprintf
              "[trezor] TezosPublicKey field %d = varint(%d)\n%!"
              n
              i
        | Trezor_proto.Bytes b ->
            Printf.eprintf
              "[trezor] TezosPublicKey field %d = bytes(%d): %s\n%!"
              n
              (Bytes.length b)
              (hex_of_bytes b))
      fields ;
    (* Log field 1 as a PKH address if it decodes as tz1/tz2/tz3. *)
    (match Trezor_proto.find_bytes fields 1 with
    | Some b when Bytes.length b >= 3 ->
        let s = Bytes.to_string b in
        (match Signature.Public_key_hash.of_b58check_opt s with
        | Some pkh ->
            Printf.eprintf
              "[trezor] TezosPublicKey field 1 is PKH: %s\n%!"
              (Signature.Public_key_hash.to_b58check pkh)
        | None -> ())
    | _ -> ()) ;
    (* Try each field as base58-encoded key; also try raw 32-byte Ed25519. *)
    let try_b58 n =
      match Trezor_proto.find_bytes fields n with
      | None -> None
      | Some b -> Signature.Public_key.of_b58check_opt (Bytes.to_string b)
    in
    let try_raw_ed25519 n =
      match Trezor_proto.find_bytes fields n with
      | None -> None
      | Some b when Bytes.length b = 32 ->
          (* Some firmware sends the raw 32-byte Ed25519 key; round-trip via
             Ed25519.Public_key to get the standard Tezos base58 encoding. *)
          let ed_pk_opt =
            Signature.Ed25519.Public_key.of_bytes_without_validation b
          in
          let b58_opt =
            Option.map Signature.Ed25519.Public_key.to_b58check ed_pk_opt
          in
          Option.bind b58_opt Signature.Public_key.of_b58check_opt
      | _ -> None
    in
    let result =
      match (try_b58 1, try_b58 2, try_raw_ed25519 1, try_raw_ed25519 2) with
      | Some pk, _, _, _ ->
          Printf.eprintf "[trezor] TezosPublicKey: decoded via try_b58(1)\n%!" ;
          Some pk
      | _, Some pk, _, _ ->
          Printf.eprintf "[trezor] TezosPublicKey: decoded via try_b58(2)\n%!" ;
          Some pk
      | _, _, Some pk, _ ->
          Printf.eprintf
            "[trezor] TezosPublicKey: decoded via try_raw_ed25519(1)\n%!" ;
          Some pk
      | _, _, _, Some pk ->
          Printf.eprintf
            "[trezor] TezosPublicKey: decoded via try_raw_ed25519(2)\n%!" ;
          Some pk
      | None, None, None, None -> None
    in
    match result with
    | Some pk ->
        let pkh = Signature.Public_key.hash pk in
        Printf.eprintf
          "[trezor] TezosPublicKey result pkh: %s\n%!"
          (Signature.Public_key_hash.to_b58check pkh) ;
        return pk
    | None ->
        let detail =
          String.concat
            ", "
            (List.map
               (fun (n, v) ->
                 match v with
                 | Trezor_proto.Varint i -> Printf.sprintf "f%d=varint(%d)" n i
                 | Trezor_proto.Bytes b ->
                     Printf.sprintf "f%d=%S" n (Bytes.to_string b))
               fields)
        in
        tzfail
          (Trezor_error
             (Printf.sprintf
                "TezosPublicKey: no valid public key in response (%s)"
                detail))
  else if mtype = Msg_type.button_request then
    let*! () =
      match cctxt_opt with
      | Some cctxt -> cctxt#message "Please confirm on your Trezor device"
      | None -> Lwt_io.eprintf "Please confirm on your Trezor device\n"
    in
    let* () = trp.write_msg ~msg_type:Msg_type.button_ack Bytes.empty in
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
        let* () = trp.write_msg ~msg_type:Msg_type.pin_matrix_ack ack in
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
    Printf.eprintf
      "[trezor] exchange_for_pk: PassphraseRequest on_device=%b\n%!"
      on_device ;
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
  Printf.eprintf
    "[trezor] get_public_key: full_path=[%s]\n%!"
    (String.concat
       "; "
       (List.map (fun v -> Printf.sprintf "0x%lx" v) full_path)) ;
  let show_display = Option.is_some cctxt_opt in
  let req =
    Trezor_proto.encode_tezos_get_public_key
      ~address_n:full_path
      ~show_display
      ~curve:(curve_to_int curve)
  in
  Printf.eprintf
    "[trezor] get_public_key: req bytes=%s\n%!"
    (hex_of_bytes req) ;
  let* () = trp.write_msg ~msg_type:Msg_type.tezos_get_public_key req in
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
      let rec loop last_err = function
        | [] -> (
            match last_err with
            | Some err -> Lwt.return (Error err)
            | None ->
                tzfail
                  (Trezor_device_not_found
                     (match required_name with
                     | None -> "No usable Trezor device found"
                     | Some n ->
                         Printf.sprintf "No Trezor with name '%s' found" n)))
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
            | Ok None -> loop last_err rest
            | Error err -> loop (Some err) rest)
      in
      loop None devs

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
     Returns (trezor_contract_tag, trezor_hash) where:
     - Implicit: trezor_hash = 21 bytes (curve_byte ++ 20-byte pkh)
     - Originated: trezor_hash = 20 bytes (hash only; trailing padding skipped) *)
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

  (* The manager operation source is a public_key_hash (21 bytes: curve_tag +
     20-byte hash).  We return the full 21 bytes as raw bytes, which is
     what TezosRevealOp/TezosTransactionOp/TezosDelegationOp.source expects. *)
  let read_manager_source r = read_bytes r 21

  let read_manager_common r =
    let open Result_syntax in
    let* source = read_manager_source r in
    let* fee = read_zarith r in
    let* counter = read_zarith r in
    let* gas_limit = read_zarith r in
    let* storage_limit = read_zarith r in
    return (source, fee, counter, gas_limit, storage_limit)

  type manager_op =
    | Reveal of {
        source : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        public_key : bytes;
      }
    | Transaction of {
        source : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        amount : int;
        dest_tag : int;
        dest_hash : bytes;
      }
    | Delegation of {
        source : bytes;
        fee : int;
        counter : int;
        gas_limit : int;
        storage_limit : int;
        delegate : bytes option;
      }

  let read_reveal r =
    let open Result_syntax in
    let* source, fee, counter, gas_limit, storage_limit =
      read_manager_common r
    in
    let* public_key = read_public_key r in
    (* Reveal carries an opt "proof" (dynamic_size Bls.encoding) field.
       Dynamic opt binary: 0x00 = None, 0xFF = Some (4-byte length + proof).
       The proof byte may be absent when the bytes have been pre-stripped by
       strip_reveal_proof_bytes (the transformer registered for the trezor://
       scheme).  In that case the next byte is another op tag or end-of-buffer;
       we treat proof = None without consuming the byte. *)
    let* () =
      if r.pos >= Bytes.length r.data then return ()
      else
        let probe = Char.code (Bytes.get r.data r.pos) in
        if probe = 0 then (
          r.pos <- r.pos + 1 ;
          return ())
        else if probe = 0xFF then (
          r.pos <- r.pos + 1 ;
          let* len_bytes = read_bytes r 4 in
          let len =
            (Char.code (Bytes.get len_bytes 0) lsl 24)
            lor (Char.code (Bytes.get len_bytes 1) lsl 16)
            lor (Char.code (Bytes.get len_bytes 2) lsl 8)
            lor Char.code (Bytes.get len_bytes 3)
          in
          let* _ = read_bytes r len in
          return ())
        else return ()
      (* Anything else is the next operation's tag byte; leave it unconsumed. *)
    in
    return (Reveal {source; fee; counter; gas_limit; storage_limit; public_key})

  let read_transaction r =
    let open Result_syntax in
    let* source, fee, counter, gas_limit, storage_limit =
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
             source;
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
    let* source, fee, counter, gas_limit, storage_limit =
      read_manager_common r
    in
    let* has_delegate = read_byte r in
    let* delegate =
      if has_delegate = 0 then return None
      else
        (* delegate is a public_key_hash: curve_byte (1) + pkh (20) = 21 bytes *)
        let* hash = read_bytes r 21 in
        return (Some hash)
    in
    return
      (Delegation {source; fee; counter; gas_limit; storage_limit; delegate})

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

(* ---- Strip Reveal proof byte -------------------------------------------- *)

(** Trezor firmware re-serializes operations internally and omits the
    [proof_present] byte (0x00) that Paris+ appends after the public key in
    Reveal operations.  We strip that byte before signing so the bytes Trezor
    signs match the bytes the client verifies and injects.

    The proof field is encoded as [opt "proof" (dynamic_size Bls.encoding)]:
    - 0x00        → None  (one byte to strip)
    - 0xFF ++ u32 ++ <len bytes> → Some proof  (5 + len bytes to strip)

    A Reveal operation starts at tag byte 107 (0x6B) at offset 32 (after the
    32-byte branch).  We scan through all operations in the batch, stripping
    proof bytes from every Reveal we find. *)
let strip_reveal_proof_bytes buf =
  let len = Bytes.length buf in
  Printf.eprintf
    "[trezor] strip_reveal_proof_bytes called: len=%d bytes=%s\n%!"
    len
    (hex_of_bytes buf) ;
  if len < 33 then buf
  else
    let result = Buffer.create len in
    (* Copy branch verbatim *)
    Buffer.add_subbytes result buf 0 32 ;
    let pos = ref 32 in
    while !pos < len do
      let tag = Char.code (Bytes.get buf !pos) in
      Buffer.add_char result (Bytes.get buf !pos) ;
      incr pos ;
      if tag = 107 then (
        (* Reveal: source(21) + fee(zarith) + counter(zarith) +
           gas_limit(zarith) + storage_limit(zarith) + public_key(tagged) *)
        (* Copy source: 21 bytes *)
        let src_end = min (!pos + 21) len in
        Buffer.add_subbytes result buf !pos (src_end - !pos) ;
        pos := src_end ;
        (* Copy zarith fields: fee, counter, gas_limit, storage_limit *)
        for _ = 1 to 4 do
          let continue_ = ref true in
          while !continue_ && !pos < len do
            let b = Char.code (Bytes.get buf !pos) in
            Buffer.add_char result (Bytes.get buf !pos) ;
            incr pos ;
            if b < 0x80 then continue_ := false
          done
        done ;
        (* Copy public key: tag byte (1) + key bytes (32 or 33) *)
        if !pos < len then (
          let pk_tag = Char.code (Bytes.get buf !pos) in
          let pk_payload_len =
            match pk_tag with
            | 0 -> 32 (* Ed25519 *)
            | 1 -> 33 (* Secp256k1 *)
            | 2 -> 33 (* P256 *)
            | _ -> 0
          in
          let pk_total = 1 + pk_payload_len in
          let pk_end = min (!pos + pk_total) len in
          Buffer.add_subbytes result buf !pos (pk_end - !pos) ;
          pos := pk_end) ;
        (* Strip proof byte(s) *)
        if !pos < len then
          let probe = Char.code (Bytes.get buf !pos) in
          if probe = 0 then
            (* None: skip single 0x00 byte *)
            incr pos
          else if probe = 0xFF then (
            (* Some: skip 0xFF + 4-byte length + length bytes *)
            incr pos ;
            if !pos + 4 <= len then
              let proof_len =
                (Char.code (Bytes.get buf !pos) lsl 24)
                lor (Char.code (Bytes.get buf (!pos + 1)) lsl 16)
                lor (Char.code (Bytes.get buf (!pos + 2)) lsl 8)
                lor Char.code (Bytes.get buf (!pos + 3))
              in
              pos := !pos + 4 + proof_len))
      (* Non-reveal ops: copy bytes until end-of-buffer — the next op tag will
         be picked up by the outer while loop.  We cannot know the length of
         non-reveal ops without full parsing, so copy everything remaining and
         let the loop exit. *)
        else (
        Buffer.add_subbytes result buf !pos (len - !pos) ;
        pos := len)
    done ;
    let result_bytes = Buffer.to_bytes result in
    Printf.eprintf
      "[trezor] strip_reveal_proof_bytes result: len=%d bytes=%s\n%!"
      (Bytes.length result_bytes)
      (hex_of_bytes result_bytes) ;
    result_bytes

let () =
  Client_keys.register_sign_msg_transformer
    ~scheme:"trezor"
    strip_reveal_proof_bytes

(* ---- Build TezosSignTx protobuf component bytes ------------------------- *)

(** Convert a parsed operation list to the three optional component byte
    strings expected by [Trezor_proto.encode_tezos_sign_tx].
    Returns [(reveal_op, transaction_op, delegation_op)]. *)
let build_sign_tx_bytes ops =
  let open Result_syntax in
  match ops with
  | [
   Tezos_bin.Reveal {source; fee; counter; gas_limit; storage_limit; public_key};
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source
          ~fee
          ~counter
          ~gas_limit
          ~storage_limit
          ~public_key
      in
      return (Some reveal, None, None)
  | [
   Tezos_bin.Reveal
     {
       source = rs;
       fee = rf;
       counter = rc;
       gas_limit = rg;
       storage_limit = rsl;
       public_key;
     };
   Tezos_bin.Transaction
     {
       source = ts;
       fee = tf;
       counter = tc;
       gas_limit = tg;
       storage_limit = tsl;
       amount;
       dest_tag;
       dest_hash;
     };
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source:rs
          ~fee:rf
          ~counter:rc
          ~gas_limit:rg
          ~storage_limit:rsl
          ~public_key
      in
      let tx =
        Trezor_proto.encode_transaction_op
          ~source:ts
          ~fee:tf
          ~counter:tc
          ~gas_limit:tg
          ~storage_limit:tsl
          ~amount
          ~dest_tag
          ~dest_hash
      in
      return (Some reveal, Some tx, None)
  | [
   Tezos_bin.Reveal
     {
       source = rs;
       fee = rf;
       counter = rc;
       gas_limit = rg;
       storage_limit = rsl;
       public_key;
     };
   Tezos_bin.Delegation
     {
       source = ds;
       fee = df;
       counter = dc;
       gas_limit = dg;
       storage_limit = dsl;
       delegate;
     };
  ] ->
      let reveal =
        Trezor_proto.encode_reveal_op
          ~source:rs
          ~fee:rf
          ~counter:rc
          ~gas_limit:rg
          ~storage_limit:rsl
          ~public_key
      in
      let del =
        Trezor_proto.encode_delegation_op
          ~source:ds
          ~fee:df
          ~counter:dc
          ~gas_limit:dg
          ~storage_limit:dsl
          ~delegate
      in
      return (Some reveal, None, Some del)
  | [
   Tezos_bin.Transaction
     {
       source;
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
          ~source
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
     {source; fee; counter; gas_limit; storage_limit; delegate};
  ] ->
      let del =
        Trezor_proto.encode_delegation_op
          ~source
          ~fee
          ~counter
          ~gas_limit
          ~storage_limit
          ~delegate
      in
      return (None, None, Some del)
  | _ ->
      error_with
        "Unsupported Trezor operation batch; supported: single transaction, \
         single delegation"

(* ---- Message exchange loop for signing ---------------------------------- *)

(** [exchange_for_sign trp ~cctxt_opt] drives the Trezor message exchange
    after a [TezosSignTx] request has been sent, handling button confirmations,
    PIN entry, and passphrase entry.  Returns the decoded signature on success.

    The firmware returns a base58-encoded signature string (e.g. [edsig...]) at
    field 1 of the [TezosSignedTx] response message. *)
let rec exchange_for_sign (trp : transport)
    ~(cctxt_opt : Client_context.io_wallet option) =
  let open Lwt_result_syntax in
  let* mtype, data = trp.read_msg () in
  Printf.eprintf "[trezor] exchange_for_sign: mtype=%d\n%!" mtype ;
  if mtype = Msg_type.tezos_signed_tx then
    let fields = Trezor_proto.parse_fields data in
    (* Dump ALL TezosSignedTx fields for diagnostics. *)
    List.iter
      (fun (n, v) ->
        match v with
        | Trezor_proto.Varint i ->
            Printf.eprintf
              "[trezor] TezosSignedTx field %d = varint(%d)\n%!"
              n
              i
        | Trezor_proto.Bytes b ->
            Printf.eprintf
              "[trezor] TezosSignedTx field %d = bytes(%d): %s\n%!"
              n
              (Bytes.length b)
              (hex_of_bytes b))
      fields ;
    let sig_op_contents = Trezor_proto.find_bytes fields 2 in
    (match Trezor_proto.find_string fields 1 with
    | None ->
        tzfail (Trezor_error "TezosSignedTx: missing signature field (field 1)")
    | Some sig_b58 -> (
        Printf.eprintf
          "[trezor] TezosSignedTx field 1 (signature): %s\n%!"
          sig_b58 ;
        match Signature.of_b58check_opt sig_b58 with
        | None ->
            tzfail
              (Trezor_error
                 (Printf.sprintf
                    "TezosSignedTx: cannot decode signature '%s'"
                    sig_b58))
        | Some signature -> return (signature, sig_op_contents)))
  else if mtype = Msg_type.button_request then
    let () =
      let fields = Trezor_proto.parse_fields data in
      let code =
        Trezor_proto.find_varint fields 1 |> Option.value ~default:(-1)
      in
      Printf.eprintf "[trezor] ButtonRequest code=%d\n%!" code
    in
    let*! () =
      match cctxt_opt with
      | Some cctxt -> cctxt#message "Please confirm on your Trezor device"
      | None -> Lwt_io.eprintf "Please confirm on your Trezor device\n"
    in
    let* () = trp.write_msg ~msg_type:Msg_type.button_ack Bytes.empty in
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
        let* () = trp.write_msg ~msg_type:Msg_type.pin_matrix_ack ack in
        exchange_for_sign trp ~cctxt_opt
  else if mtype = Msg_type.passphrase_request then
    let fields = Trezor_proto.parse_fields data in
    let on_device =
      Trezor_proto.find_varint fields 1
      |> Option.map (fun v -> v <> 0)
      |> Option.value ~default:false
    in
    Printf.eprintf
      "[trezor] exchange_for_sign: PassphraseRequest on_device=%b\n%!"
      on_device ;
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
            Printf.eprintf
              "[trezor] sign: full_path=[%s]\n%!"
              (String.concat
                 "; "
                 (List.map (fun v -> Printf.sprintf "0x%lx" v) full_path)) ;
            let req =
              Trezor_proto.encode_tezos_sign_tx
                ~address_n:full_path
                ~branch
                ~reveal_op
                ~transaction_op
                ~delegation_op
            in
            Printf.eprintf
              "[trezor] sign: TezosSignTx req bytes=%s\n%!"
              (hex_of_bytes req) ;
            use_trezor_or_fail ~trezor_uri (fun trp _id ->
                let* pk_before =
                  get_public_key trp ~cctxt_opt:None ~curve ~path
                in
                Printf.eprintf
                  "[trezor] pk BEFORE sign: %s\n%!"
                  (Signature.Public_key.to_b58check pk_before) ;
                let* () = trp.write_msg ~msg_type:Msg_type.tezos_sign_tx req in
                let* signature, sig_op_contents =
                  exchange_for_sign trp ~cctxt_opt:None
                in
                let* pk_after =
                  get_public_key trp ~cctxt_opt:None ~curve ~path
                in
                Printf.eprintf
                  "[trezor] pk AFTER sign:  %s\n%!"
                  (Signature.Public_key.to_b58check pk_after) ;
                let pk_check = pk_after in
                let stripped = strip_reveal_proof_bytes msg in
                let r1 =
                  Signature.check
                    ~watermark:Signature.Generic_operation
                    pk_check signature msg
                in
                let r2 =
                  Signature.check
                    ~watermark:Signature.Generic_operation
                    pk_check signature stripped
                in
                (* Try with \x03 manually prepended, no watermark arg, to rule
                   out any double-application of the watermark byte. *)
                let r3 =
                  Signature.check
                    pk_check
                    signature
                    (Bytes.cat (Bytes.of_string "\x03") msg)
                in
                (* Compute the exact blake2b hash that verification uses. *)
                let verify_hash =
                  let wm_msg = Bytes.cat (Bytes.of_string "\x03") msg in
                  Tezos_crypto.Blake2B.(to_bytes (hash_bytes [wm_msg]))
                in
                Printf.eprintf
                  "[trezor] check original(%d)=%b stripped(%d)=%b \
                   manual_wm=%b pk=%s sig=%s\n%!"
                  (Bytes.length msg)
                  r1
                  (Bytes.length stripped)
                  r2
                  r3
                  (Signature.Public_key.to_b58check pk_check)
                  (Signature.to_b58check signature) ;
                Printf.eprintf
                  "[trezor] verify_hash (blake2b(03||msg)): %s\n%!"
                  (hex_of_bytes verify_hash) ;
                Printf.eprintf
                  "[trezor] pk_b58:           %s\n%!"
                  (Signature.Public_key.to_b58check pk_check) ;
                Printf.eprintf
                  "[trezor] msg bytes (%d):    %s\n%!"
                  (Bytes.length msg)
                  (hex_of_bytes msg) ;
                let sig_raw = Signature.to_bytes signature in
                Printf.eprintf
                  "[trezor] sig_raw (from edsig decode): %s\n%!"
                  (hex_of_bytes sig_raw) ;
                (* Extract soc sig bytes as an option for both diagnostics and
                   fallback use when the edsig field fails verification. *)
                let soc_sig_opt =
                  match sig_op_contents with
                  | None ->
                      Printf.eprintf
                        "[trezor] sig_op_contents:      (absent)\n%!" ;
                      None
                  | Some soc ->
                      let op_len = Bytes.length soc - 64 in
                      let trezor_op =
                        if op_len > 0 then Bytes.sub soc 0 op_len
                        else Bytes.empty
                      in
                      let soc_sig_raw =
                        if Bytes.length soc >= 64 then
                          Bytes.sub soc op_len 64
                        else Bytes.empty
                      in
                      Printf.eprintf
                        "[trezor] sig_op_contents op(%d): %s\n%!"
                        op_len
                        (hex_of_bytes trezor_op) ;
                      Printf.eprintf
                        "[trezor] soc sig_raw (%d):       %s\n%!"
                        (Bytes.length soc_sig_raw)
                        (hex_of_bytes soc_sig_raw) ;
                      Printf.eprintf
                        "[trezor] sig_raw == soc_sig_raw: %b\n%!"
                        (Bytes.equal sig_raw soc_sig_raw) ;
                      if Bytes.equal trezor_op msg then
                        Printf.eprintf "[trezor] trezor_op MATCH msg ✓\n%!"
                      else (
                        Printf.eprintf
                          "[trezor] trezor_op DIFFER from msg\n%!" ;
                        Printf.eprintf
                          "[trezor] trezor_op bytes: %s\n%!"
                          (hex_of_bytes trezor_op)) ;
                      Signature.of_bytes_opt soc_sig_raw
                in
                (match soc_sig_opt with
                | None ->
                    Printf.eprintf
                      "[trezor] soc sig failed Signature.of_bytes_opt\n%!"
                | Some sig_from_soc ->
                    let r_soc =
                      Signature.check
                        ~watermark:Signature.Generic_operation
                        pk_check
                        sig_from_soc
                        msg
                    in
                    Printf.eprintf
                      "[trezor] check with soc sig bytes directly: %b\n%!"
                      r_soc) ;
                (* If edsig fails but soc sig verifies, use the soc sig.
                   Custom firmware may encode field 1 incorrectly while
                   sig_op_contents carries the correct raw bytes. *)
                let final_sig =
                  if r1 then signature
                  else
                    (match soc_sig_opt with
                    | None -> signature
                    | Some soc_sig ->
                        let r_soc =
                          Signature.check
                            ~watermark:Signature.Generic_operation
                            pk_check
                            soc_sig
                            msg
                        in
                        if r_soc then (
                          Printf.eprintf
                            "[trezor] using soc sig as fallback (edsig \
                             failed)\n%!" ;
                          soc_sig)
                        else signature)
                in
                return_some final_sig)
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
