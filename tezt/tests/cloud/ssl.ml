(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** This module provides a basic interface to generate SSL certificates using
    certbot, for instance to enable HTTPS. *)

(* Typical SSL generation creates several files. Among which, one has the
   certificate, and another the certificate key. These two are needed in order to
   set up HTTPS through NginX. *)
type t = {certificate : string; key : string}

let certificate_bucket = "tezlink-ssl-certificates"

let strip_trailing_dot domain =
  if String.ends_with ~suffix:"." domain then
    String.sub domain 0 (String.length domain - 1)
  else domain

let host_cert_dir domain =
  let domain = strip_trailing_dot domain in
  Path.tmp_dir // "tezt-cloud-certs" // Tezt_cloud_cli.tezt_cloud // domain

let host_cert_paths domain =
  let host_dir = host_cert_dir domain in
  let host_certificate = host_dir // "fullchain.pem" in
  let host_key = host_dir // "privkey.pem" in
  (host_dir, host_certificate, host_key)

let bucket_object_path domain filename =
  let domain = strip_trailing_dot domain in
  Format.asprintf "%s/%s/%s" Tezt_cloud_cli.tezt_cloud domain filename

let copy_to_host agent ~domain ~certificate ~key =
  let host_dir, host_certificate, host_key = host_cert_paths domain in
  let* () = Process.spawn "mkdir" ["-p"; host_dir] |> Process.check in
  let* () =
    Agent.scp
      agent
      ~is_directory:false
      ~source:certificate
      ~destination:host_certificate
      `FromRunner
  in
  let* () =
    Agent.scp
      agent
      ~is_directory:false
      ~source:key
      ~destination:host_key
      `FromRunner
  in
  Lwt.return (host_certificate, host_key)

let download_to_host _agent domain =
  let host_dir, host_certificate, host_key = host_cert_paths domain in
  let* () = Process.spawn "mkdir" ["-p"; host_dir] |> Process.check in
  let cert_object = bucket_object_path domain "fullchain.pem" in
  let key_object = bucket_object_path domain "privkey.pem" in
  let* () =
    Gcloud.Storage.download
      ~runner:None
      ~bucket:certificate_bucket
      ~object_path:cert_object
      ~destination:host_certificate
  in
  let* () =
    Gcloud.Storage.download
      ~runner:None
      ~bucket:certificate_bucket
      ~object_path:key_object
      ~destination:host_key
  in
  Lwt.return (host_certificate, host_key)

(* Generate a SSL certificate for [endpoint].
   [endpoint] must be a name, not an IP. This means you need to know or decide
   the name of the machine beforehand, i.e. the one you'll configure in DNS. *)
let generate agent endpoint =
  (* Default output files. *)
  let certificate = sf "/etc/letsencrypt/live/%s/fullchain.pem" endpoint in
  let key = sf "/etc/letsencrypt/live/%s/privkey.pem" endpoint in
  let cert_object = bucket_object_path endpoint "fullchain.pem" in
  let key_object = bucket_object_path endpoint "privkey.pem" in
  let* has_cert =
    Gcloud.Storage.object_exists
      ~runner:None
      ~bucket:certificate_bucket
      ~object_path:cert_object
  in
  let* has_key =
    Gcloud.Storage.object_exists
      ~runner:None
      ~bucket:certificate_bucket
      ~object_path:key_object
  in
  if has_cert && has_key then
    let* host_certificate, host_key = download_to_host agent endpoint in
    let* _ =
      Agent.copy agent ~source:host_certificate ~destination:certificate
    in
    let* _ = Agent.copy agent ~source:host_key ~destination:key in
    return {certificate; key}
  else
    let* () =
      Agent.docker_run_command
        ~name:"certbot"
        agent
        "certbot"
        [
          "certonly";
          "--standalone";
          "--non-interactive";
          "--agree-tos";
          "-d";
          endpoint;
        ]
      |> Process.check
    in
    let* host_certificate, host_key =
      copy_to_host agent ~domain:endpoint ~certificate ~key
    in
    let* () =
      Gcloud.Storage.upload
        ~runner:None
        ~bucket:certificate_bucket
        ~source:host_certificate
        ~object_path:cert_object
    in
    let* () =
      Gcloud.Storage.upload
        ~runner:None
        ~bucket:certificate_bucket
        ~source:host_key
        ~object_path:key_object
    in
    return {certificate; key}
