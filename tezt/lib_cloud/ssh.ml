(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let private_key_filename ?(prefix = Sys.getenv "HOME") ~tezt_cloud () =
  prefix // ".ssh" // Format.asprintf "%s-tf" tezt_cloud

let public_key_filename ?prefix ~tezt_cloud () =
  let ssh_key = private_key_filename ?prefix ~tezt_cloud () in
  Format.asprintf "%s.pub" ssh_key

let generate_key ~tezt_cloud =
  let path = Format.asprintf "%s" (private_key_filename ~tezt_cloud ()) in
  (* -C is for comment;
     -N is for the passphrase (no passphrase here)
  *)
  Process.run "ssh-keygen" ["-t"; "rsa"; "-f"; path; "-C"; path; "-N"; ""]
