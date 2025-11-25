(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Internal_event.Simple

let section = Events.section @ ["signer_lock"]

let created_the_lock =
  declare_0
    ~section
    ~name:"signer_lock_created"
    ~msg:"created the signer lock"
    ~level:Notice
    ()

let acquiring_the_lock =
  declare_0
    ~section
    ~name:"signer_lock_acquiring"
    ~msg:"acquiring the signer lock"
    ~level:Notice
    ()

let acquired_the_lock =
  declare_0
    ~section
    ~name:"signer_lock_acquired"
    ~msg:"acquired the signer lock"
    ~level:Notice
    ()

let lock_already_owned_by_other =
  declare_1
    ~section
    ~name:"signer_lock_owned_by_other"
    ~msg:"signer lock is already owned by {owner}"
    ~level:Notice
    ("owner", Data_encoding.string)

let releasing_the_lock =
  declare_0
    ~section
    ~name:"signer_lock_releasing"
    ~msg:"releasing the signer lock"
    ~level:Notice
    ()

let released_the_lock =
  declare_0
    ~section
    ~name:"signer_lock_released"
    ~msg:"released the signer lock"
    ~level:Notice
    ()

let created_the_lock () = emit created_the_lock ()

let acquiring_the_lock () = emit acquiring_the_lock ()

let acquired_the_lock () = emit acquired_the_lock ()

let lock_already_owned_by ~owner = emit lock_already_owned_by_other owner

let releasing_the_lock () = emit releasing_the_lock ()

let released_the_lock () = emit released_the_lock ()
