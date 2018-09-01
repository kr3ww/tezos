(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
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

include Tezos_stdlib.Logging.Make(struct let name = "logger.influxdb" end)

let int64_ns_of_ptime t =
  let d, ps = Ptime.Span.to_d_ps (Ptime.to_span t) in
  Int64.(add (mul (of_int d) 86_400L) (div ps 1000L))

let pp_ptime_ns ppf t =
  Format.fprintf ppf "%Ld" (int64_ns_of_ptime t)

module Field = struct
  type value =
    | Float of float
    | String of string
    | Bool of bool
    | Int of int64

  let pp_value ppf = function
    | Float v -> Format.pp_print_float ppf v
    | String v -> Format.fprintf ppf "\"%s\"" v
    | Bool v -> Format.pp_print_bool ppf v
    | Int v -> Format.fprintf ppf "%Ld" v

  let string_of_value = Fmt.to_to_string pp_value

  type t = { k : string ; v : value }

  let pp ppf { k ; v } =
    Format.fprintf ppf "%s=%a" k pp_value v

  let to_string = Fmt.to_to_string pp

  let create ~k ~v = { k ; v }

  let key { k ; _ } = k
  let value { v ; _ } = v
end

module Point = struct
  type t = {
    measurement: string;
    fields: Field.t list;
    tags: (string * string) list;
    timestamp: Ptime.t option;
  }

  let create ?timestamp ?(fields=[]) ?(tags=[]) measurement =
    { measurement; fields ; tags ; timestamp }

  let measurement { measurement ; _ } = measurement
  let fields { fields ; _ } = fields
  let tags { tags ; _ } = tags
  let timestamp { timestamp ; _ } = timestamp

  let pp_list pp = Format.pp_print_list
      ~pp_sep:(fun ppf () -> Format.pp_print_string ppf ",") pp

  let pp_print_tag ppf (k, v) =
    Format.fprintf ppf "%s=%s" k v

  let pp ppf { measurement ; fields ; tags ; timestamp } =
    let measurement =
      Re.Str.global_replace (Re.Str.regexp "\\.") "_" measurement in
    match timestamp with
    | None ->
        Format.fprintf ppf "%s,%a %a"
          measurement (pp_list pp_print_tag) tags (pp_list Field.pp) fields
    | Some timestamp ->
        Format.fprintf ppf "%s,%a %a %a"
          measurement
          (pp_list pp_print_tag) tags (pp_list Field.pp) fields
          pp_ptime_ns timestamp

  let to_string = Fmt.to_to_string pp
end

let point_of_log_message ~hostname { Logging.section ; level ; tags ; _ } =
  let level = Lwt_log_core.string_of_level level in
  let event, fields = Tag.fold begin fun (Tag.V (def, t)) (evt, a) ->
      match Tag.name def with
      | "event" ->
          let v = Format.asprintf "%a" (Tag.printer def) t in
          Some v, a
      | k ->
          let open Field in
          let v = String (Format.asprintf "%a" (Tag.printer def) t) in
          evt, create ~k ~v :: a
    end tags (None, []) in
  match fields with
  | [] -> None
  | fields ->
      let name = Option.unopt ~default:"unregistered"
          (Hashtbl.find_opt Logging.section_to_name section) in
      let event = Option.unopt_map event
          ~default:[] ~f:(fun evt -> ["event", evt]) in
      let tags = ("level", level) :: ("host", hostname) :: event in
      Some (Point.create ~tags ~fields name)

let custom_tapf ?(f=point_of_log_message) url =
  begin
    match Uri.host url, Uri.port url with
    | Some host, Some port -> begin
        Lwt_unix.getaddrinfo host (string_of_int port)
          [AI_SOCKTYPE SOCK_DGRAM] >>= function
        | [] ->
            failwith "Influxdb_logger: Unable to resolve %s" host
        | { ai_family; ai_socktype; ai_protocol; ai_addr; _ } :: _ ->
            return (Lwt_unix.socket ai_family ai_socktype ai_protocol,
                    ai_addr)
      end
    | _ -> failwith "Influxdb_logger: No hostname or port in URL"
  end >>=? fun (sock, ai_addr) ->
  Lwt_unix.gethostname () >>= fun hostname ->
  let buf = Buffer.create 4096 in
  let ppf = Format.formatter_of_buffer buf in
  return begin fun msg ->
    match f ~hostname msg with
    | None -> Lwt.return_unit
    | Some point ->
        Format.fprintf ppf "%a@." Point.pp point ;
        let msg = Buffer.to_bytes buf in
        Buffer.clear buf ;
        Lwt.catch
          (fun () -> Lwt_unix.sendto sock msg 0 (Bytes.length msg) [] ai_addr)
          (fun exn -> lwt_log_error "Unable to send message to influxdb: %s"
              (Printexc.to_string exn) >>= fun () ->
            Lwt.return 0) >>= fun _nb_written ->
        Lwt.return_unit
  end

let scheme = "influxdb"
let tapf url = custom_tapf url
