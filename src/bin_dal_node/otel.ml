(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Client = Opentelemetry_client_cohttp_lwt

let requested = Sys.getenv_opt "OTEL" |> Option.is_some

let start_if_requested ?service_name ?service_namespace () =
  if requested then (
    service_name
    |> Option.iter (fun service_name ->
           Opentelemetry.Globals.service_name := service_name) ;
    service_namespace
    |> Option.iter (fun service_namespace ->
           Opentelemetry.Globals.service_namespace := Some service_namespace) ;
    Opentelemetry.GC_metrics.basic_setup () ;
    Client.setup ())
  else ()

let trace_slot_event ?(attrs = []) ~event level slot_index f =
  if not requested then f ()
  else
    let slot_id_encoding =
      let open Data_encoding in
      conv
        (fun (level, slot_index) -> (level, slot_index))
        (fun (level, slot_index) -> (level, slot_index))
        (tup2 int32 int31)
    in
    let slot_id_bytes =
      Data_encoding.Binary.to_bytes_exn slot_id_encoding (level, slot_index)
    in
    let slot_id_16_bytes =
      let bytes = Bytes.make 16 '\x00' in
      for i = 0 to Bytes.length slot_id_bytes - 1 do
        Bytes.set bytes i (Bytes.get slot_id_bytes i)
      done ;
      let x = level |> Int32.to_int |> fun x -> x mod 256 in
      Bytes.set bytes 0 (Char.chr x) ;
      Bytes.set bytes 15 '\x0f' ;
      bytes
    in
    let trace_id = Opentelemetry.Trace_id.of_bytes slot_id_16_bytes in
    let attrs =
      [("level", `Int (Int32.to_int level)); ("slot_index", `Int slot_index)]
      @ attrs
    in
    Opentelemetry.Trace.with_ event ~trace_id ~attrs @@ fun _scope -> f ()
