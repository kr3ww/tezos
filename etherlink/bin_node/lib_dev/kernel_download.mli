(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [download ~preimages_endpoint ~preimages ~root_hash ?num_download_retries
    ?concurrency ?progress ()] fetches from [preimages_endpoint] all the
    preimages the kernel [root_hash] is made of, and stores them in the
    [preimages] directory. A preimage whose hash does not match the one it was
    requested for is downloaded again at most [num_download_retries] times
    (once by default).

    [concurrency] is how many preimages are fetched at a time (one by default,
    that is, sequentially). Only the content pages of the kernel are fetched
    concurrently; the hash pages naming them are walked one level at a time, as
    a level cannot be known before the level above it has been read.

    When [progress] is set (it is not by default), a progress bar reporting the
    number of preimages downloaded out of the total is displayed on the
    terminal. *)
val download :
  preimages_endpoint:Uri.t ->
  preimages:string ->
  root_hash:Hex.t ->
  ?num_download_retries:int ->
  ?concurrency:int ->
  ?progress:bool ->
  unit ->
  unit tzresult Lwt.t
