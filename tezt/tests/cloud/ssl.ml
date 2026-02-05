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

let bucket_object_path domain filename =
  let domain = strip_trailing_dot domain in
  Format.asprintf "%s/%s/%s" Tezt_cloud_cli.tezt_cloud domain filename

let service_account_email agent =
  let runner = Agent.runner agent in
  let* output_opt =
    Lwt.catch
      (fun () ->
        Process.spawn
          ?runner
          "curl"
          [
            "-fsS";
            "-H";
            "Metadata-Flavor: Google";
            "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/email";
          ]
        |> Process.check_and_read_stdout
        |> Lwt.map (fun output -> Some (String.trim output)))
      (fun _exn -> Lwt.return_none)
  in
  Lwt.return output_opt

(* Generate a SSL certificate for [endpoint].
   [endpoint] must be a name, not an IP. This means you need to know or decide
   the name of the machine beforehand, i.e. the one you'll configure in DNS. *)
let generate agent endpoint =
  let endpoint = strip_trailing_dot endpoint in
  let runner = Agent.runner agent in
  (* Default output files. *)
  let certificate = sf "/etc/letsencrypt/live/%s/fullchain.pem" endpoint in
  let key = sf "/etc/letsencrypt/live/%s/privkey.pem" endpoint in
  let cert_object = bucket_object_path endpoint "fullchain.pem" in
  let key_object = bucket_object_path endpoint "privkey.pem" in

  let ensure_letsencrypt_dir () =
    let dir = Filename.dirname certificate in
    Process.spawn ?runner "mkdir" ["-p"; dir] |> Process.check
  in

  let download_from_bucket () =
    let* () = ensure_letsencrypt_dir () in
    let* () =
      Gcloud.Storage.download
        ~runner
        ~bucket:certificate_bucket
        ~object_path:cert_object
        ~destination:certificate
    in
    let* () =
      Gcloud.Storage.download
        ~runner
        ~bucket:certificate_bucket
        ~object_path:key_object
        ~destination:key
    in
    return {certificate; key}
  in

  let generate_with_certbot () =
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

  let upload_to_bucket () =
    let* () =
      Gcloud.Storage.upload
        ~runner
        ~bucket:certificate_bucket
        ~source:certificate
        ~object_path:cert_object
    in
    Gcloud.Storage.upload
      ~runner
      ~bucket:certificate_bucket
      ~source:key
      ~object_path:key_object
  in

  if Tezt_cloud_cli.localhost then (
    let* () = generate_with_certbot () in
    return {certificate; key})
  else
    let* maybe_cached =
      Lwt.catch
        (fun () ->
          let* has_cert =
            Gcloud.Storage.object_exists
              ~runner
              ~bucket:certificate_bucket
              ~object_path:cert_object
          in
          let* has_key =
            Gcloud.Storage.object_exists
              ~runner
              ~bucket:certificate_bucket
              ~object_path:key_object
          in
          if has_cert && has_key then (
            Log.report
              "Reusing SSL certificates for '%s' from bucket '%s'"
              endpoint
              certificate_bucket ;
            let* ssl = download_from_bucket () in
            Lwt.return_some ssl)
          else Lwt.return_none)
        (fun exn ->
          Log.warn
            "Failed to check the SSL certificate cache in bucket '%s' for '%s' \
             (%s). Falling back to generating a new certificate."
            certificate_bucket
            endpoint
            (Printexc.to_string exn) ;
          Lwt.return_none)
    in
    match maybe_cached with
    | Some ssl -> Lwt.return ssl
    | None ->
        let* () = generate_with_certbot () in
        let* () =
          Lwt.catch
            (fun () -> upload_to_bucket ())
            (fun exn ->
              let* email_opt = service_account_email agent in
              Log.warn
                "Failed to upload SSL certificates for '%s' to bucket '%s' \
                 (%s)."
                endpoint
                certificate_bucket
                (Printexc.to_string exn) ;
              Option.iter
                (fun email ->
                  Log.warn
                    "To grant access to the Tezlink certificate bucket, run: \
                     gcloud storage buckets add-iam-policy-binding \
                     gs://%s --member=serviceAccount:%s \
                     --role=roles/storage.objectUser"
                    certificate_bucket
                    email)
                email_opt ;
              Lwt.return_unit)
        in
        return {certificate; key}
