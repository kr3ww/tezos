(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Make (Encoding : Octez_telemetry_bees.Worker_tools.ENCODING) = struct
  type 'a encoding = 'a Encoding.t

  type level = Debug | Info | Notice | Warning | Error | Fatal

  type 'a t = {
    level : level;
    name : string;
    pp : Format.formatter -> 'a -> unit;
  }

  let pp_level fmt lvl =
    Format.pp_print_string
      fmt
      (match lvl with
      | Debug -> "debug"
      | Info -> "info"
      | Notice -> "notice"
      | Warning -> "warning"
      | Error -> "error"
      | Fatal -> "fatal")

  let emit ev v =
    Format.eprintf "[%a] %s: %a@." pp_level ev.level ev.name ev.pp v ;
    Lwt.return_unit

  let emit__dont_wait__use_with_care ev v =
    Format.eprintf "[%a] %s: %a@." pp_level ev.level ev.name ev.pp v

  let noop_msg ~msg:_ () = ()

  let declare_0 ?section:_ ?prefix_name_with_section:_ ~name ~msg
      ?(level = Info) () =
    {level; name; pp = (fun fmt () -> Format.pp_print_string fmt msg)}

  let declare_1 ?section:_ ?prefix_name_with_section:_ ~name ~msg
      ?(level = Info) ?pp1 (_, enc1) =
    noop_msg ~msg () ;
    let pp1 = match pp1 with Some pp -> pp | None -> Encoding.pp enc1 in
    {level; name; pp = pp1}

  let declare_2 ?section:_ ?prefix_name_with_section:_ ~name ~msg
      ?(level = Info) ?pp1 ?pp2 (_, enc1) (_, enc2) =
    noop_msg ~msg () ;
    let pp1 = match pp1 with Some pp -> pp | None -> Encoding.pp enc1 in
    let pp2 = match pp2 with Some pp -> pp | None -> Encoding.pp enc2 in
    {
      level;
      name;
      pp = (fun fmt (a, b) -> Format.fprintf fmt "%a %a" pp1 a pp2 b);
    }

  let declare_3 ?section:_ ?prefix_name_with_section:_ ~name ~msg
      ?(level = Info) ?pp1 ?pp2 ?pp3 (_, enc1) (_, enc2) (_, enc3) =
    noop_msg ~msg () ;
    let pp1 = match pp1 with Some pp -> pp | None -> Encoding.pp enc1 in
    let pp2 = match pp2 with Some pp -> pp | None -> Encoding.pp enc2 in
    let pp3 = match pp3 with Some pp -> pp | None -> Encoding.pp enc3 in
    {
      level;
      name;
      pp =
        (fun fmt (a, b, c) -> Format.fprintf fmt "%a %a %a" pp1 a pp2 b pp3 c);
    }
end

module Events = Make (Bees_encoding)
