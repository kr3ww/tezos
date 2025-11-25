(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module type S = sig
  type t

  val lock : t

  val try_acquire : unit -> bool tzresult Lwt.t

  val release : unit -> bool tzresult Lwt.t
end

type t = (module S)

let try_acquire ((module L) : t) : bool tzresult Lwt.t = L.try_acquire ()

let release ((module L) : t) : bool tzresult Lwt.t = L.release ()

module YesLock : S = struct
  type t = unit

  let lock = ()

  let try_acquire () = Lwt_result_syntax.return_true

  let release () = Lwt_result_syntax.return_true
end

module Internal_for_test = struct
  module Make (Config : sig
    val path : string

    val host_id : string
  end) : S = struct
    type lock_state = {owner : string}

    let lock_state_encoding =
      let open Data_encoding in
      conv
        (fun {owner} -> owner)
        (fun owner -> {owner})
        (obj1
           (req "owner" ~description:"Host id currently owning the lock" string))

    type t = {path : string; host_id : string}

    let lock = {path = Config.path; host_id = Config.host_id}

    let try_acquire () =
      let open Lwt_result_syntax in
      let*! () = Signer_lock_events.acquiring_the_lock () in
      let*! file_exists = Lwt_unix.file_exists lock.path in
      if not file_exists then
        let lock_state =
          Data_encoding.Json.construct
            lock_state_encoding
            {owner = lock.host_id}
        in
        let* () = Lwt_utils_unix.Json.write_file lock.path lock_state in
        let*! () = Signer_lock_events.created_the_lock () in
        let*! () = Signer_lock_events.acquired_the_lock () in
        return_true
      else
        let* json = Lwt_utils_unix.Json.read_file lock.path in
        let {owner} = Data_encoding.Json.destruct lock_state_encoding json in
        let owned_by_ours = String.equal owner lock.host_id in
        if owned_by_ours then
          let*! () = Signer_lock_events.acquired_the_lock () in
          return_true
        else
          let*! () = Signer_lock_events.lock_already_owned_by ~owner in
          return_false

    let release () =
      let open Lwt_result_syntax in
      let*! () = Signer_lock_events.releasing_the_lock () in
      let* json = Lwt_utils_unix.Json.read_file lock.path in
      let {owner} = Data_encoding.Json.destruct lock_state_encoding json in
      let owned_by_ours = String.equal owner lock.host_id in
      if not owned_by_ours then return_true
      else
        let*! () = Lwt_unix.unlink lock.path in
        let*! () = Signer_lock_events.released_the_lock () in
        return_true
  end
end

let find_lock (s : Configuration.signer_lock) : t =
  match s with
  | Yes_lock -> (module YesLock)
  | Internal_for_test {path; host_id} ->
      (module Internal_for_test.Make (struct
        let path = path

        let host_id = host_id
      end))
