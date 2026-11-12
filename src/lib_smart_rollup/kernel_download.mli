(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [root_hash_of_string hash] is the root hash of a kernel given as the 33
    bytes of a reveal hash, or an error if [hash] is not one. *)
val root_hash_of_string : string -> (Hex.t, string) result

(** [root_hash_of_hex hex] is {!root_hash_of_string} on the bytes [hex]
    encodes. The result is in lower case whatever the case of [hex]. *)
val root_hash_of_hex : string -> (Hex.t, string) result

(** [download ~preimages_endpoint ~preimages ~root_hash ?num_download_retries
    ?concurrency ?progress ?timeout ()] fetches from [preimages_endpoint] all the
    preimages the kernel [root_hash] is made of, and stores them in the
    [preimages] directory. A preimage whose hash does not match the one it was
    requested for is downloaded again at most [num_download_retries] times
    (once by default).

    [concurrency] is how many preimages are fetched at a time (one by default,
    that is, sequentially), and also the number of connections opened onto
    [preimages_endpoint]. It must be at least one; the function fails
    otherwise. Only the content pages of the kernel are fetched concurrently;
    the hash pages naming them are walked one level at a time, as a level
    cannot be known before the level above it has been read.

    A valid preimage already present in [preimages] is read from there instead
    of being fetched again, so an interrupted download resumes where it
    stopped. A file is written only once its content matches its hash, and it
    replaces an invalid file of the same name. An invalid file that could not
    be replaced is removed.

    [timeout] is the number of seconds a request waits for the answer of
    [preimages_endpoint]. There is no limit by default.

    When [progress] is set (it is not by default), a progress bar reporting the
    number of preimages downloaded out of the total is displayed on the
    terminal.

    The caller is responsible for reporting the outcome of the download. *)
val download :
  preimages_endpoint:Uri.t ->
  preimages:string ->
  root_hash:Hex.t ->
  ?num_download_retries:int ->
  ?concurrency:int ->
  ?progress:bool ->
  ?timeout:float ->
  unit ->
  unit tzresult Lwt.t
