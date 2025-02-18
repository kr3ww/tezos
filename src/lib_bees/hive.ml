(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com> *)
(*                                                                           *)
(*****************************************************************************)

type worker =
  | Worker : {
      worker : _;
      launched : Time.System.t;
      switch : Eio.Switch.t;
      subdomains : int;
    }
      -> worker

type t = {workers : worker String.Hashtbl.t}

exception Hive_not_initialized

let hive = {workers = String.Hashtbl.create 64}

let env_exn = Tezos_base_unix.Event_loop.env_exn

let launch_worker (type worker) (worker : worker) bee_name domains worker_loop =
  let {workers} = hive in
  let env = env_exn () in
  let switch = Tezos_base_unix.Event_loop.main_switch_exn () in
  for i = 0 to domains - 1 do
    Eio.Fiber.fork_daemon ~sw:switch (fun () ->
        Eio.Domain_manager.run env#domain_mgr (fun () -> worker_loop i worker))
  done ;
  String.Hashtbl.add
    workers
    bee_name
    (Worker
       {worker; launched = Time.System.now (); subdomains = domains; switch})

let get_error bee_name =
  let {workers} = hive in
  match String.Hashtbl.find_opt workers bee_name with
  | None -> assert false
  | Some (Worker {switch; _}) -> Eio.Switch.get_error switch
