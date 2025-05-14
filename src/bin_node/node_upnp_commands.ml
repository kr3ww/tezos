type options = {
  bind_addr : (string * int) option;
  broadcast_addr : (string * int) option;
  timeout : float option;
  single_search_timeout : float option;
}

let default_options =
  {
    bind_addr = None;
    broadcast_addr = None;
    timeout = None;
    single_search_timeout = None;
  }

let search_gateway ?bind_addr ?broadcast_address ?timeout ?single_search_timeout
    () =
  let open Lwt_syntax in
  let gateway () =
    Octez_igd_next.Igd_next_gen.search_gateway
      ~bind_addr
      ~broadcast_address
      ~timeout
      ~single_search_timeout
  in
  let () = Lwt_preemptive.simple_init () in
  let* gateway = Lwt_preemptive.detach gateway () in
  match gateway with
  | Ok _ -> return_unit
  | Error d ->
      Format.eprintf "Cannot find gateway: %d\n%!" d ;
      return_unit

let search_gateway () = Tezos_base_unix.Event_loop.main_run search_gateway

module Term = struct
  let process _ = `Ok (search_gateway ())

  let docs = "UPNP OPTIONS"

  let search_gateway =
    let doc = "" in
    Cmdliner.Arg.(value & flag & info ~docs ~doc ["search-gateway"])

  let term = Cmdliner.Term.(ret (const process $ search_gateway))
end

module Manpage = struct
  let command_description = "Experimental"

  let description = [`S "DESCRIPTION"; `P command_description]

  let man = description

  let info = Cmdliner.Cmd.info ~doc:"Experimental" ~man "search-gateway"
end

let cmd = Cmdliner.Cmd.v Manpage.info Term.term
