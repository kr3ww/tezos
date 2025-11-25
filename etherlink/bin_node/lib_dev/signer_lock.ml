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

let find_lock (s : Configuration.signer_lock) : t =
  match s with Yes_lock -> (module YesLock)
