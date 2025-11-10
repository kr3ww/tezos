(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2019-2025 Nomadic Labs, <contact@nomadic-labs.com>          *)
(*                                                                           *)
(*****************************************************************************)

open Filename.Infix
module Context_ops = Tezos_context_ops.Context_ops

let store_dir data_dir = data_dir // "store"

let protocol_dir data_dir = data_dir // "protocol"

let lock_file data_dir = data_dir // "lock"

let default_identity_file_name = "identity.json"

let default_peers_file_name = "peers.json"

let default_config_file_name = "config.json"

let version_file_name = "version.json"

module Version = struct
  type t = {major : int; minor : int}

  let compare v1 v2 =
    let c = Int.compare v1.major v2.major in
    if c <> 0 then c else Int.compare v1.minor v2.minor

  let ( < ) v1 v2 = compare v1 v2 < 0

  let equal v1 v2 = compare v1 v2 = 0

  let make ~major ~minor =
    if Compare.Int.(major < 0 || minor < 0) then
      invalid_arg
        (Printf.sprintf
           "Version.make: version number cannot be negative: %d.%d"
           major
           minor) ;
    {major; minor}

  let parse_version_item s =
    match int_of_string_opt s with
    | None ->
        invalid_arg
          ("Version.parse_version_item: invalid integer: " ^ String.escaped s)
    | Some i -> i

  let of_string s =
    match String.split_on_char '.' s with
    | [major; minor] ->
        make ~major:(parse_version_item major) ~minor:(parse_version_item minor)
    | [_major; minor; patch] ->
        (* Allows a backward compatibility from the previous version schema,
           represented by a triplet. It transforms version X.Y.Z to Y.Z.
           Note that there were no version with X <> 0. *)
        make ~major:(parse_version_item minor) ~minor:(parse_version_item patch)
    | _ -> invalid_arg "Version.of_string: string is not of the form X.Y"

  let to_string {major; minor} = Printf.sprintf "%d.%d" major minor

  let pp fmt v = Format.pp_print_string fmt (to_string v)

  let encoding =
    let open Data_encoding in
    conv to_string of_string (obj1 (req "version" string))
end

(* Data_version history:
 *  - (0.)0.1 : original storage
 *  - (0.)0.2 : never released
 *  - (0.)0.3 : store upgrade (introducing history mode)
 *  - (0.)0.4 : context upgrade (switching from LMDB to IRMIN v2) -- v9.0
 *  - (0.)0.5 : never released -- v10.0~rc1 and 10.0~rc2
 *  - (0.)0.6 : store upgrade (switching from LMDB) -- v11.0
 *  - (0.)0.7 : new store metadata representation -- v12.1
 *  - (0.)0.8 : context upgrade (upgrade to irmin.3.0) -- v13.0
 *  - 1.0     : context upgrade (upgrade to irmin.3.3) -- v14.0
 *  - 2.0     : introduce context GC (upgrade to irmin.3.4) -- v15.0
 *  - 3.0     : change blocks' context hash semantics and introduce
                context split (upgrade to irmin.3.5) -- v16.0
 *  - 3.1     : change encoding for block store status -- v21.0
 *  - 3.2     : update offset format for cemented files to 64-bit -- v22.0
 *  - 3.3     : rename Irmin context directory to brassaia_context -- v24.0 *)

(* FIXME https://gitlab.com/tezos/tezos/-/issues/2861
   We should enable the semantic versioning instead of applying
   hardcoded rules.*)
let v_3_1 = Version.make ~major:3 ~minor:1

let v_3_2 = Version.make ~major:3 ~minor:2

let v_3_3 = Version.make ~major:3 ~minor:3

let current_version = v_3_3

let auto_upgradable_versions = [v_3_2]

let context_kind_to_string = function
  | `Irmin -> "irmin"
  | `Brassaia -> "brassaia"

let context_kind_of_string s =
  match String.lowercase_ascii (String.trim s) with
  | "irmin" -> Some `Irmin
  | "brassaia" -> Some `Brassaia
  | _ -> None

let context_kind_marker ~data_dir ~context_dir_name =
  Filename.concat data_dir (context_dir_name ^ ".kind")

let read_context_kind ~data_dir ~context_dir_name =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! exists = Lwt_unix.file_exists marker in
  if not exists then return_none
  else
    let*! contents =
      Lwt.catch
        (fun () ->
          Lwt_io.with_file ~mode:Lwt_io.Input marker (fun ic ->
              Lwt_io.read_line_opt ic))
        (fun _exn -> Lwt.return_none)
    in
    match contents with
    | None -> return_none
    | Some line -> return (context_kind_of_string line)

let write_context_kind ~data_dir ~context_dir_name kind =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! () =
    Lwt_io.with_file ~mode:Lwt_io.Output ~perm:0o600 marker (fun oc ->
        Lwt_io.write_line oc (context_kind_to_string kind))
  in
  return_unit

let remove_context_kind_marker ~data_dir ~context_dir_name =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! exists = Lwt_unix.file_exists marker in
  if not exists then return_unit
  else
    let*! () =
      Lwt.catch (fun () -> Lwt_unix.unlink marker) (fun _exn -> Lwt.return_unit)
    in
    return_unit

let default_duo_layout =
  {
    Context_ops.first_backend = Context_ops.Disk_irmin;
    first_context_path = Some "irmin_context";
    second_backend = Context_ops.Disk_brassaia;
    second_context_path = Some "brassaia_context";
  }

type normalized_duo_layout =
  | Duo_irmin_brassaia of {irmin_path : string; brassaia_path : string}
  | Duo_irmin_tezedge of {irmin_path : string; tezedge_path : string}

type detected_backend =
  | Detected_irmin
  | Detected_brassaia
  | Detected_tezedge
  | Detected_duo of normalized_duo_layout

let default_duo_path = function
  | Context_ops.Disk_irmin -> "irmin_context"
  | Context_ops.Disk_brassaia -> "brassaia_context"
  | Context_ops.Disk_tezedge -> "tezedge_context"

let duo_backend_path layout backend =
  let path_opt =
    if layout.Context_ops.first_backend = backend then layout.first_context_path
    else if layout.second_backend = backend then layout.second_context_path
    else None
  in
  match path_opt with
  | Some path when String.trim path <> "" -> path
  | _ -> default_duo_path backend

let classify_duo_layout layout =
  let has backend =
    layout.Context_ops.first_backend = backend
    || layout.second_backend = backend
  in
  let path backend =
    if has backend then Some (duo_backend_path layout backend) else None
  in
  match
    ( path Context_ops.Disk_irmin,
      path Context_ops.Disk_brassaia,
      path Context_ops.Disk_tezedge )
  with
  | Some irmin_path, Some brassaia_path, _ ->
      Ok (Duo_irmin_brassaia {irmin_path; brassaia_path})
  | Some irmin_path, _, Some tezedge_path ->
      Ok (Duo_irmin_tezedge {irmin_path; tezedge_path})
  | _ ->
      Error
        "Duo backend must specify Irmin paired with either Brassaia or Tezedge."

type error += Invalid_data_dir_version of Version.t * Version.t

type error += Invalid_data_dir of {data_dir : string; msg : string option}

type error += Could_not_read_data_dir_version of string

type error += Could_not_write_version_file of string

type error +=
  | Data_dir_needs_upgrade of {expected : Version.t; actual : Version.t}

module Events = struct
  open Internal_event.Simple

  let section = ["node"; "data_version"]

  let dir_is_up_to_date =
    declare_0
      ~section
      ~level:Notice
      ~name:"dir_is_up_to_date"
      ~msg:"node data dir is up-to-date"
      ()

  let upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"upgrading_node"
      ~msg:"upgrading data directory from {old_version} to {new_version}"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let finished_upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"finished_upgrading_node"
      ~msg:
        "the node's data directory was automatically upgraded from \
         {old_version} to {new_version} and is now up-to-date"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let update_success =
    declare_0
      ~section
      ~level:Notice
      ~name:"update_success"
      ~msg:"the node data dir is now up-to-date"
      ()

  let aborting_upgrade =
    declare_0
      ~section
      ~level:Notice
      ~name:"aborting_upgrade"
      ~msg:"failed to upgrade storage"
      ()

  let upgrade_status =
    declare_3
      ~section
      ~level:Notice
      ~name:"upgrade_status"
      ~msg:
        "available upgrade: {available_upgrade}. Current version: \
         {current_version}, available version: {available_version}"
      ("available_upgrade", Data_encoding.bool)
      ~pp2:Version.pp
      ("current_version", Version.encoding)
      ~pp3:Version.pp
      ("available_version", Version.encoding)

  let context_kind_marker_detected =
    declare_2
      ~section
      ~level:Warning
      ~name:"context_kind_marker_detected"
      ~msg:
        "context directory {directory} already contains a kind marker; \
         assuming backend {backend}"
      ("directory", Data_encoding.string)
      ("backend", Data_encoding.string)

  let emit = emit
end

type dir_backend =
  | Dir_irmin of string
  | Dir_brassaia of string
  | Dir_tezedge of string

let classify_dir ~data_dir context_dir_name default_backend =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! marker_exists = Lwt_unix.file_exists marker in
  let*! dir_exists =
    Lwt_unix.file_exists (Filename.concat data_dir context_dir_name)
  in
  if (not dir_exists) && not marker_exists then return_none
  else if marker_exists then
    let* kind_opt = read_context_kind ~data_dir ~context_dir_name in
    let* kind =
      match kind_opt with
      | Some kind -> return kind
      | None ->
          tzfail
            (Invalid_data_dir
               {
                 data_dir;
                 msg =
                   Some
                     (Format.asprintf
                        "invalid content in %s.kind marker"
                        context_dir_name);
               })
    in
    let*! () =
      Events.(
        emit
          context_kind_marker_detected
          (context_dir_name, context_kind_to_string kind))
    in
    match kind with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
  else if dir_exists then
    match default_backend with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
    | `Tezedge -> return_some (Dir_tezedge context_dir_name)
  else return_none

let detect_backend_from_disk ~data_dir =
  let open Lwt_result_syntax in
  let* context_dir = classify_dir ~data_dir "context" `Irmin in
  let* brassaia_dir = classify_dir ~data_dir "brassaia_context" `Brassaia in
  let* tezedge_dir = classify_dir ~data_dir "tezedge_context" `Tezedge in
  let irmin_name =
    match context_dir with Some (Dir_irmin name) -> Some name | _ -> None
  in
  let brassaia_name =
    match (context_dir, brassaia_dir) with
    | Some (Dir_brassaia name), _ -> Some name
    | _, Some (Dir_brassaia name) -> Some name
    | _ -> None
  in
  let tezedge_name =
    match tezedge_dir with Some (Dir_tezedge name) -> Some name | _ -> None
  in
  let detection =
    match (irmin_name, brassaia_name, tezedge_name) with
    | Some ir, Some br, _ ->
        Some
          (Detected_duo
             (Duo_irmin_brassaia {irmin_path = ir; brassaia_path = br}))
    | Some ir, None, Some tz ->
        Some
          (Detected_duo (Duo_irmin_tezedge {irmin_path = ir; tezedge_path = tz}))
    | Some _, None, None -> Some Detected_irmin
    | None, Some _, _ -> Some Detected_brassaia
    | None, None, Some _ -> Some Detected_tezedge
    | _ -> None
  in
  return detection

let classify_dir ~data_dir context_dir_name default_backend =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! marker_exists = Lwt_unix.file_exists marker in
  let*! dir_exists =
    Lwt_unix.file_exists (Filename.concat data_dir context_dir_name)
  in
  if (not dir_exists) && not marker_exists then return_none
  else if marker_exists then
    let* kind_opt = read_context_kind ~data_dir ~context_dir_name in
    let* kind =
      match kind_opt with
      | Some kind -> return kind
      | None ->
          tzfail
            (Invalid_data_dir
               {
                 data_dir;
                 msg =
                   Some
                     (Format.asprintf
                        "invalid content in %s.kind marker"
                        context_dir_name);
               })
    in
    let*! () =
      Events.(
        emit
          context_kind_marker_detected
          (context_dir_name, context_kind_to_string kind))
    in
    match kind with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
  else if dir_exists then
    match default_backend with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
    | `Tezedge -> return_some (Dir_tezedge context_dir_name)
  else return_none

let detect_backend_from_disk ~data_dir =
  let open Lwt_result_syntax in
  let* context_dir = classify_dir ~data_dir "context" `Irmin in
  let* brassaia_dir = classify_dir ~data_dir "brassaia_context" `Brassaia in
  let* tezedge_dir = classify_dir ~data_dir "tezedge_context" `Tezedge in
  let irmin_name =
    match context_dir with Some (Dir_irmin name) -> Some name | _ -> None
  in
  let brassaia_name =
    match (context_dir, brassaia_dir) with
    | Some (Dir_brassaia name), _ -> Some name
    | _, Some (Dir_brassaia name) -> Some name
    | _ -> None
  in
  let tezedge_name =
    match tezedge_dir with Some (Dir_tezedge name) -> Some name | _ -> None
  in
  let detection =
    match (irmin_name, brassaia_name, tezedge_name) with
    | Some ir, Some br, _ ->
        Some
          (Detected_duo
             (Duo_irmin_brassaia {irmin_path = ir; brassaia_path = br}))
    | Some ir, None, Some tz ->
        Some
          (Detected_duo (Duo_irmin_tezedge {irmin_path = ir; tezedge_path = tz}))
    | Some _, None, None -> Some Detected_irmin
    | None, Some _, _ -> Some Detected_brassaia
    | None, None, Some _ -> Some Detected_tezedge
    | _ -> None
  in
  return detection

type error +=
  | Data_dir_needs_upgrade of {expected : Version.t; actual : Version.t}

(* List of upgrade functions from each still supported previous
   version to the current [data_version] above. If this list grows too
   much, an idea would be to have triples (version, version,
   converter), and to sequence them dynamically instead of
   statically.
   The list of upgradable version must be updated as soon as a new
   upgrade function is added. We remove former upgrades if:
   - the upgrade requires a non-automatic upgrade
   - two automatic upgrades were already enabled
   - we want to deprecate a specific upgrade
*)
let upgradable_data_version =
  let v_3_2_upgrade ~data_dir genesis =
    let store_dir = store_dir data_dir in
    Store.Upgrade.v_3_2_upgrade ~store_dir genesis
  in
  let v_3_3_upgrade ~data_dir _genesis ~chain_name:_ ~sandbox_parameters:_ =
    let open Lwt_result_syntax in
    let backend_choice = Context_ops.backend_spec () in
    let requested_backend =
      match backend_choice.Context_ops.backend with
      | Context_ops.Backend_brassaia -> `Brassaia
      | Context_ops.Backend_irmin -> `Irmin
      | Context_ops.Backend_duo -> `Duo
      | Context_ops.Backend_tezedge -> `Skip
    in
    let* detected_backend = detect_backend_from_disk ~data_dir in
    let target_backend, detected_duo_layout =
      match detected_backend with
      | Some Detected_irmin -> (`Irmin, None)
      | Some Detected_brassaia -> (`Brassaia, None)
      | Some Detected_tezedge -> (`Skip, None)
      | Some (Detected_duo layout) -> (`Duo, Some layout)
      | None -> (requested_backend, None)
    in
    let context_dir = Filename.concat data_dir "context" in
    let brassaia_dir = Filename.concat data_dir "brassaia_context" in
    let fail msg = tzfail (Invalid_data_dir {data_dir; msg = Some msg}) in
    let rename_dir ~src ~dst =
      let*! res = Lwt_result.catch (fun () -> Lwt_unix.rename src dst) in
      match res with
      | Ok () -> return_unit
      | Error exn ->
          tzfail
            (Invalid_data_dir
               {
                 data_dir;
                 msg =
                   Some
                     (Format.asprintf
                        "failed to rename %s to %s: %s"
                        src
                        dst
                        (Printexc.to_string exn));
               })
    in
    let ensure_kind ~context_dir_name kind =
      let dir_path = Filename.concat data_dir context_dir_name in
      let*! exists = Lwt_unix.file_exists dir_path in
      if exists then write_context_kind ~data_dir ~context_dir_name kind
      else return_unit
    in
    let* () =
      match target_backend with
      | `Brassaia ->
          let*! context_exists = Lwt_unix.file_exists context_dir in
          let*! brassaia_exists = Lwt_unix.file_exists brassaia_dir in
          if brassaia_exists && context_exists then
            fail
              "Both 'context' and 'brassaia_context' directories exist. Set \
               TEZOS_CONTEXT_BACKEND=duo if you are migrating a duo setup."
          else if brassaia_exists then
            let* () = rename_dir ~src:brassaia_dir ~dst:context_dir in
            let* () =
              remove_context_kind_marker
                ~data_dir
                ~context_dir_name:"brassaia_context"
            in
            write_context_kind ~data_dir ~context_dir_name:"context" `Brassaia
          else if context_exists then
            let* existing =
              read_context_kind ~data_dir ~context_dir_name:"context"
            in
            match existing with
            | Some `Brassaia ->
                write_context_kind
                  ~data_dir
                  ~context_dir_name:"context"
                  `Brassaia
            | Some `Irmin ->
                fail
                  "The 'context' directory contains an Irmin store but \
                   TEZOS_CONTEXT_BACKEND requests Brassaia. Please set \
                   TEZOS_CONTEXT_BACKEND=irmin before running `octez-node \
                   upgrade storage` or clean the directory."
            | None ->
                fail
                  "Unable to determine the backend stored in the 'context' \
                   directory. Set TEZOS_CONTEXT_BACKEND=irmin if you were \
                   previously running with Irmin, or clean the directory \
                   before upgrading."
          else return_unit
      | `Irmin ->
          let*! context_exists = Lwt_unix.file_exists context_dir in
          let*! brassaia_exists = Lwt_unix.file_exists brassaia_dir in
          if brassaia_exists && not context_exists then
            fail
              "Only 'brassaia_context' is present but \
               TEZOS_CONTEXT_BACKEND=irmin. Remove or migrate the Brassaia \
               context before retrying."
          else if brassaia_exists && context_exists then
            fail
              "Both 'context' and 'brassaia_context' directories exist. Set \
               TEZOS_CONTEXT_BACKEND=duo if you intend to keep both."
          else if context_exists then
            let* existing =
              read_context_kind ~data_dir ~context_dir_name:"context"
            in
            match existing with
            | Some `Brassaia ->
                fail
                  "The 'context' directory is tagged as Brassaia but \
                   TEZOS_CONTEXT_BACKEND=irmin. Remove or rename it before \
                   upgrading."
            | _ ->
                write_context_kind ~data_dir ~context_dir_name:"context" `Irmin
          else return_unit
      | `Duo -> (
          let* normalized_layout =
            match detected_duo_layout with
            | Some layout -> return layout
            | None -> (
                let layout =
                  Option.value
                    ~default:default_duo_layout
                    backend_choice.Context_ops.duo_disk_layout
                in
                match classify_duo_layout layout with
                | Ok kind -> return kind
                | Error msg -> fail msg)
          in
          let ensure_directory_exists ~dir_name legacy_candidates =
            let desired_path = Filename.concat data_dir dir_name in
            let*! desired_exists = Lwt_unix.file_exists desired_path in
            if desired_exists then return_unit
            else
              let rec promote = function
                | [] ->
                    fail
                      (Format.asprintf
                         "Missing directory '%s' under %s. Duo mode requires \
                          this context to already exist."
                         dir_name
                         data_dir)
                | legacy :: rest ->
                    if String.equal legacy dir_name then promote rest
                    else
                      let legacy_path = Filename.concat data_dir legacy in
                      let*! exists = Lwt_unix.file_exists legacy_path in
                      if exists then
                        let* () =
                          rename_dir ~src:legacy_path ~dst:desired_path
                        in
                        let* () =
                          remove_context_kind_marker
                            ~data_dir
                            ~context_dir_name:legacy
                        in
                        return_unit
                      else promote rest
              in
              promote legacy_candidates
          in
          match normalized_layout with
          | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
              let* () =
                ensure_directory_exists
                  ~dir_name:irmin_path
                  ["context"; "irmin_context"]
              in
              let* () =
                ensure_directory_exists
                  ~dir_name:brassaia_path
                  ["brassaia_context"]
              in
              let* () =
                write_context_kind ~data_dir ~context_dir_name:irmin_path `Irmin
              in
              let* () =
                write_context_kind
                  ~data_dir
                  ~context_dir_name:brassaia_path
                  `Brassaia
              in
              let* () =
                if irmin_path <> "context" then
                  remove_context_kind_marker
                    ~data_dir
                    ~context_dir_name:"context"
                else return_unit
              in
              let* () =
                if brassaia_path <> "brassaia_context" then
                  remove_context_kind_marker
                    ~data_dir
                    ~context_dir_name:"brassaia_context"
                else return_unit
              in
              return_unit
          | Duo_irmin_tezedge {irmin_path; tezedge_path} ->
              let* () =
                ensure_directory_exists
                  ~dir_name:irmin_path
                  ["context"; "irmin_context"]
              in
              let* () =
                ensure_directory_exists
                  ~dir_name:tezedge_path
                  ["tezedge_context"]
              in
              let* () =
                write_context_kind ~data_dir ~context_dir_name:irmin_path `Irmin
              in
              if irmin_path <> "context" then
                remove_context_kind_marker ~data_dir ~context_dir_name:"context"
              else return_unit)
      | `Skip -> return_unit
    in
    (* Ensure markers are absent for directories that might no longer exist *)
    let* () =
      match target_backend with
      | `Brassaia ->
          remove_context_kind_marker
            ~data_dir
            ~context_dir_name:"brassaia_context"
      | `Irmin ->
          remove_context_kind_marker
            ~data_dir
            ~context_dir_name:"brassaia_context"
      | `Duo -> return_unit
      | `Skip -> return_unit
    in
    (* Record the final context kind for the main directory if it exists. *)
    let* () =
      match target_backend with
      | `Brassaia -> ensure_kind ~context_dir_name:"context" `Brassaia
      | `Irmin -> ensure_kind ~context_dir_name:"context" `Irmin
      | `Duo -> return_unit
      | `Skip -> return_unit
    in
    return_unit
  in
  [
    ( v_3_1,
      fun ~data_dir genesis ~chain_name:_ ~sandbox_parameters:_ ->
        let open Lwt_result_syntax in
        let* () = v_3_2_upgrade ~data_dir genesis in
        v_3_3_upgrade ~data_dir genesis ~chain_name:() ~sandbox_parameters:() );
    ( v_3_2,
      fun ~data_dir genesis ~chain_name ~sandbox_parameters ->
        v_3_3_upgrade ~data_dir genesis ~chain_name ~sandbox_parameters );
  ]

let () =
  register_error_kind
    `Permanent
    ~id:"main.data_version.invalid_data_dir_version"
    ~title:"Invalid data directory version"
    ~description:"The data directory version was not the one that was expected"
    ~pp:(fun ppf (exp, got) ->
      Format.fprintf
        ppf
        "Invalid data directory version '%a' (expected '%a').@,\
         Your data directory is %s"
        Version.pp
        got
        Version.pp
        exp
        (if Version.compare got exp < 0 then
           "incompatible and cannot be automatically upgraded."
         else "too recent for this node version."))
    Data_encoding.(
      obj2
        (req "expected_version" Version.encoding)
        (req "actual_version" Version.encoding))
    (function
      | Invalid_data_dir_version (expected, actual) -> Some (expected, actual)
      | _ -> None)
    (fun (expected, actual) -> Invalid_data_dir_version (expected, actual)) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.invalid_data_dir"
    ~title:"Invalid data directory"
    ~description:"The data directory cannot be accessed or created"
    ~pp:(fun ppf (dir, msg_opt) ->
      Format.fprintf
        ppf
        "Invalid data directory '%s'%a."
        dir
        (Format.pp_print_option (fun fmt msg -> Format.fprintf fmt ": %s" msg))
        msg_opt)
    Data_encoding.(obj2 (req "datadir_path" string) (opt "message" string))
    (function
      | Invalid_data_dir {data_dir; msg} -> Some (data_dir, msg) | _ -> None)
    (fun (data_dir, msg) -> Invalid_data_dir {data_dir; msg}) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.could_not_read_data_dir_version"
    ~title:"Could not read data directory version file"
    ~description:"Data directory version file was invalid."
    Data_encoding.(obj1 (req "version_path" string))
    ~pp:(fun ppf path ->
      Format.fprintf
        ppf
        "Tried to read version file at '%s', but the file could not be found \
         or parsed."
        path)
    (function Could_not_read_data_dir_version path -> Some path | _ -> None)
    (fun path -> Could_not_read_data_dir_version path) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.could_not_write_version_file"
    ~title:"Could not write version file"
    ~description:"Version file cannot be written."
    Data_encoding.(obj1 (req "file_path" string))
    ~pp:(fun ppf file_path ->
      Format.fprintf
        ppf
        "Tried to write version file at '%s',  but the file could not be \
         written."
        file_path)
    (function
      | Could_not_write_version_file file_path -> Some file_path | _ -> None)
    (fun file_path -> Could_not_write_version_file file_path) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.data_dir_needs_upgrade"
    ~title:"The data directory needs to be upgraded"
    ~description:"The data directory needs to be upgraded"
    ~pp:(fun ppf (exp, got) ->
      Format.fprintf
        ppf
        "The data directory version is too old.@,\
         Found '%a', expected '%a'.@,\
         It needs to be upgraded with `octez-node upgrade storage`."
        Version.pp
        got
        Version.pp
        exp)
    Data_encoding.(
      obj2
        (req "expected_version" Version.encoding)
        (req "actual_version" Version.encoding))
    (function
      | Data_dir_needs_upgrade {expected; actual} -> Some (expected, actual)
      | _ -> None)
    (fun (expected, actual) -> Data_dir_needs_upgrade {expected; actual})

module Events = struct
  open Internal_event.Simple

  let section = ["node"; "data_version"]

  let dir_is_up_to_date =
    declare_0
      ~section
      ~level:Notice
      ~name:"dir_is_up_to_date"
      ~msg:"node data dir is up-to-date"
      ()

  let upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"upgrading_node"
      ~msg:"upgrading data directory from {old_version} to {new_version}"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let finished_upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"finished_upgrading_node"
      ~msg:
        "the node's data directory was automatically upgraded from \
         {old_version} to {new_version} and is now up-to-date"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let update_success =
    declare_0
      ~section
      ~level:Notice
      ~name:"update_success"
      ~msg:"the node data dir is now up-to-date"
      ()

  let aborting_upgrade =
    declare_0
      ~section
      ~level:Notice
      ~name:"aborting_upgrade"
      ~msg:"failed to upgrade storage"
      ()

  let upgrade_status =
    declare_3
      ~section
      ~level:Notice
      ~name:"upgrade_status"
      ~msg:
        "available upgrade: {available_upgrade}. Current version: \
         {current_version}, available version: {available_version}"
      ("available_upgrade", Data_encoding.bool)
      ~pp2:Version.pp
      ("current_version", Version.encoding)
      ~pp3:Version.pp
      ("available_version", Version.encoding)

  let context_kind_marker_detected =
    declare_2
      ~section
      ~level:Warning
      ~name:"context_kind_marker_detected"
      ~msg:
        "context directory {directory} already contains a kind marker; \
         assuming backend\n\
         type dir_backend =\n\
        \  | Dir_irmin of string\n\
        \  | Dir_brassaia of string\n\
        \  | Dir_tezedge of string\n\n\
        \ {backend}"
      ("directory", Data_encoding.string)
      ("backend", Data_encoding.string)

  let emit = emit
end

type dir_backend =
  | Dir_irmin of string
  | Dir_brassaia of string
  | Dir_tezedge of string

let classify_dir ~data_dir context_dir_name default_backend =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! marker_exists = Lwt_unix.file_exists marker in
  let*! dir_exists =
    Lwt_unix.file_exists (Filename.concat data_dir context_dir_name)
  in
  if (not dir_exists) && not marker_exists then return_none
  else if marker_exists then
    let* kind_opt = read_context_kind ~data_dir ~context_dir_name in
    let* kind =
      match kind_opt with
      | Some kind -> return kind
      | None ->
          tzfail
            (Invalid_data_dir
               {
                 data_dir;
                 msg =
                   Some
                     (Format.asprintf
                        "invalid content in %s.kind marker"
                        context_dir_name);
               })
    in
    let*! () =
      Events.(
        emit
          context_kind_marker_detected
          (context_dir_name, context_kind_to_string kind))
    in
    match kind with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
  else if dir_exists then
    match default_backend with
    | `Irmin -> return_some (Dir_irmin context_dir_name)
    | `Brassaia -> return_some (Dir_brassaia context_dir_name)
    | `Tezedge -> return_some (Dir_tezedge context_dir_name)
  else return_none

let detect_backend_from_disk ~data_dir =
  let open Lwt_result_syntax in
  let* context_dir = classify_dir ~data_dir "context" `Irmin in
  let* brassaia_dir = classify_dir ~data_dir "brassaia_context" `Brassaia in
  let* tezedge_dir = classify_dir ~data_dir "tezedge_context" `Tezedge in
  let irmin_name =
    match context_dir with Some (Dir_irmin name) -> Some name | _ -> None
  in
  let brassaia_name =
    match (context_dir, brassaia_dir) with
    | Some (Dir_brassaia name), _ -> Some name
    | _, Some (Dir_brassaia name) -> Some name
    | _ -> None
  in
  let tezedge_name =
    match tezedge_dir with Some (Dir_tezedge name) -> Some name | _ -> None
  in
  let detection =
    match (irmin_name, brassaia_name, tezedge_name) with
    | Some ir, Some br, _ ->
        Some
          (Detected_duo
             (Duo_irmin_brassaia {irmin_path = ir; brassaia_path = br}))
    | Some ir, None, Some tz ->
        Some
          (Detected_duo (Duo_irmin_tezedge {irmin_path = ir; tezedge_path = tz}))
    | Some _, None, None -> Some Detected_irmin
    | None, Some _, _ -> Some Detected_brassaia
    | None, None, Some _ -> Some Detected_tezedge
    | _ -> None
  in
  return detection

(* List of upgrade functions from each still supported previous
   version to the current [data_version] above. If this list grows too
   much, an idea would be to have triples (version, version,
   converter), and to sequence them dynamically instead of
   statically.
   The list of upgradable version must be updated as soon as a new
   upgrade function is added. We remove former upgrades if:
   - the upgrade requires a non-automatic upgrade
   - two automatic upgrades were already enabled
   - we want to deprecate a specific upgrade
*)
let upgradable_data_version =
  let v_3_2_upgrade ~data_dir genesis =
    let store_dir = store_dir data_dir in
    Store.Upgrade.v_3_2_upgrade ~store_dir genesis
  in
  let v_3_3_upgrade ~data_dir _genesis ~chain_name:_ ~sandbox_parameters:_ =
    let open Lwt_result_syntax in
    let backend_choice = Context_ops.backend_spec () in
    let requested_backend =
      match backend_choice.Context_ops.backend with
      | Context_ops.Backend_brassaia -> `Brassaia
      | Context_ops.Backend_irmin -> `Irmin
      | Context_ops.Backend_duo -> `Duo
      | Context_ops.Backend_tezedge -> `Skip
    in
    let* detected_backend = detect_backend_from_disk ~data_dir in
    let target_backend, detected_duo_layout =
      match detected_backend with
      | Some Detected_irmin -> (`Irmin, None)
      | Some Detected_brassaia -> (`Brassaia, None)
      | Some Detected_tezedge -> (`Skip, None)
      | Some (Detected_duo layout) -> (`Duo, Some layout)
      | None -> (requested_backend, None)
    in
    let context_dir = Filename.concat data_dir "context" in
    let brassaia_dir = Filename.concat data_dir "brassaia_context" in
    let fail msg = tzfail (Invalid_data_dir {data_dir; msg = Some msg}) in
    let rename_dir ~src ~dst =
      let*! res = Lwt_result.catch (fun () -> Lwt_unix.rename src dst) in
      match res with
      | Ok () -> return_unit
      | Error exn ->
          tzfail
            (Invalid_data_dir
               {
                 data_dir;
                 msg =
                   Some
                     (Format.asprintf
                        "failed to rename %s to %s: %s"
                        src
                        dst
                        (Printexc.to_string exn));
               })
    in
    let ensure_kind ~context_dir_name kind =
      let dir_path = Filename.concat data_dir context_dir_name in
      let*! exists = Lwt_unix.file_exists dir_path in
      if exists then write_context_kind ~data_dir ~context_dir_name kind
      else return_unit
    in
    let* () =
      match target_backend with
      | `Brassaia ->
          let*! context_exists = Lwt_unix.file_exists context_dir in
          let*! brassaia_exists = Lwt_unix.file_exists brassaia_dir in
          if brassaia_exists && context_exists then
            fail
              "Both 'context' and 'brassaia_context' directories exist. Set \
               TEZOS_CONTEXT_BACKEND=duo if you are migrating a duo setup."
          else if brassaia_exists then
            let* () = rename_dir ~src:brassaia_dir ~dst:context_dir in
            let* () =
              remove_context_kind_marker
                ~data_dir
                ~context_dir_name:"brassaia_context"
            in
            write_context_kind ~data_dir ~context_dir_name:"context" `Brassaia
          else if context_exists then
            let* existing =
              read_context_kind ~data_dir ~context_dir_name:"context"
            in
            match existing with
            | Some `Brassaia ->
                write_context_kind
                  ~data_dir
                  ~context_dir_name:"context"
                  `Brassaia
            | Some `Irmin ->
                fail
                  "The 'context' directory contains an Irmin store but \
                   TEZOS_CONTEXT_BACKEND requests Brassaia. Please set \
                   TEZOS_CONTEXT_BACKEND=irmin before running `octez-node \
                   upgrade storage` or clean the directory."
            | None ->
                fail
                  "Unable to determine the backend stored in the 'context' \
                   directory. Set TEZOS_CONTEXT_BACKEND=irmin if you were \
                   previously running with Irmin, or clean the directory \
                   before upgrading."
          else return_unit
      | `Irmin ->
          let*! context_exists = Lwt_unix.file_exists context_dir in
          let*! brassaia_exists = Lwt_unix.file_exists brassaia_dir in
          if brassaia_exists && not context_exists then
            fail
              "Only 'brassaia_context' is present but \
               TEZOS_CONTEXT_BACKEND=irmin. Remove or migrate the Brassaia \
               context before retrying."
          else if brassaia_exists && context_exists then
            fail
              "Both 'context' and 'brassaia_context' directories exist. Set \
               TEZOS_CONTEXT_BACKEND=duo if you intend to keep both."
          else if context_exists then
            let* existing =
              read_context_kind ~data_dir ~context_dir_name:"context"
            in
            match existing with
            | Some `Brassaia ->
                fail
                  "The 'context' directory is tagged as Brassaia but \
                   TEZOS_CONTEXT_BACKEND=irmin. Remove or rename it before \
                   upgrading."
            | _ ->
                write_context_kind ~data_dir ~context_dir_name:"context" `Irmin
          else return_unit
      | `Duo -> (
          let* normalized_layout =
            match detected_duo_layout with
            | Some layout -> return layout
            | None -> (
                let layout =
                  Option.value
                    ~default:default_duo_layout
                    backend_choice.Context_ops.duo_disk_layout
                in
                match classify_duo_layout layout with
                | Ok kind -> return kind
                | Error msg -> fail msg)
          in
          let ensure_directory_exists ~dir_name legacy_candidates =
            let desired_path = Filename.concat data_dir dir_name in
            let*! desired_exists = Lwt_unix.file_exists desired_path in
            if desired_exists then return_unit
            else
              let rec promote = function
                | [] ->
                    fail
                      (Format.asprintf
                         "Missing directory '%s' under %s. Duo mode requires \
                          this context to already exist."
                         dir_name
                         data_dir)
                | legacy :: rest ->
                    if String.equal legacy dir_name then promote rest
                    else
                      let legacy_path = Filename.concat data_dir legacy in
                      let*! exists = Lwt_unix.file_exists legacy_path in
                      if exists then
                        let* () =
                          rename_dir ~src:legacy_path ~dst:desired_path
                        in
                        let* () =
                          remove_context_kind_marker
                            ~data_dir
                            ~context_dir_name:legacy
                        in
                        return_unit
                      else promote rest
              in
              promote legacy_candidates
          in
          match normalized_layout with
          | Duo_irmin_brassaia {irmin_path; brassaia_path} ->
              let* () =
                ensure_directory_exists
                  ~dir_name:irmin_path
                  ["context"; "irmin_context"]
              in
              let* () =
                ensure_directory_exists
                  ~dir_name:brassaia_path
                  ["brassaia_context"]
              in
              let* () =
                write_context_kind ~data_dir ~context_dir_name:irmin_path `Irmin
              in
              let* () =
                write_context_kind
                  ~data_dir
                  ~context_dir_name:brassaia_path
                  `Brassaia
              in
              let* () =
                if irmin_path <> "context" then
                  remove_context_kind_marker
                    ~data_dir
                    ~context_dir_name:"context"
                else return_unit
              in
              let* () =
                if brassaia_path <> "brassaia_context" then
                  remove_context_kind_marker
                    ~data_dir
                    ~context_dir_name:"brassaia_context"
                else return_unit
              in
              return_unit
          | Duo_irmin_tezedge {irmin_path; tezedge_path} ->
              let* () =
                ensure_directory_exists
                  ~dir_name:irmin_path
                  ["context"; "irmin_context"]
              in
              let* () =
                ensure_directory_exists
                  ~dir_name:tezedge_path
                  ["tezedge_context"]
              in
              let* () =
                write_context_kind ~data_dir ~context_dir_name:irmin_path `Irmin
              in
              if irmin_path <> "context" then
                remove_context_kind_marker ~data_dir ~context_dir_name:"context"
              else return_unit)
      | `Skip -> return_unit
    in
    (* Ensure markers are absent for directories that might no longer exist *)
    let* () =
      match target_backend with
      | `Brassaia ->
          remove_context_kind_marker
            ~data_dir
            ~context_dir_name:"brassaia_context"
      | `Irmin ->
          remove_context_kind_marker
            ~data_dir
            ~context_dir_name:"brassaia_context"
      | `Duo -> return_unit
      | `Skip -> return_unit
    in
    (* Record the final context kind for the main directory if it exists. *)
    let* () =
      match target_backend with
      | `Brassaia -> ensure_kind ~context_dir_name:"context" `Brassaia
      | `Irmin -> ensure_kind ~context_dir_name:"context" `Irmin
      | `Duo -> return_unit
      | `Skip -> return_unit
    in
    return_unit
  in
  [
    ( v_3_1,
      fun ~data_dir genesis ~chain_name:_ ~sandbox_parameters:_ ->
        let open Lwt_result_syntax in
        let* () = v_3_2_upgrade ~data_dir genesis in
        v_3_3_upgrade ~data_dir genesis ~chain_name:() ~sandbox_parameters:() );
    ( v_3_2,
      fun ~data_dir genesis ~chain_name ~sandbox_parameters ->
        v_3_3_upgrade ~data_dir genesis ~chain_name ~sandbox_parameters );
  ]

let () =
  register_error_kind
    `Permanent
    ~id:"main.data_version.invalid_data_dir_version"
    ~title:"Invalid data directory version"
    ~description:"The data directory version was not the one that was expected"
    ~pp:(fun ppf (exp, got) ->
      Format.fprintf
        ppf
        "Invalid data directory version '%a' (expected '%a').@,\
         Your data directory is %s"
        Version.pp
        got
        Version.pp
        exp
        (if Version.compare got exp < 0 then
           "incompatible and cannot be automatically upgraded."
         else "too recent for this node version."))
    Data_encoding.(
      obj2
        (req "expected_version" Version.encoding)
        (req "actual_version" Version.encoding))
    (function
      | Invalid_data_dir_version (expected, actual) -> Some (expected, actual)
      | _ -> None)
    (fun (expected, actual) -> Invalid_data_dir_version (expected, actual)) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.invalid_data_dir"
    ~title:"Invalid data directory"
    ~description:"The data directory cannot be accessed or created"
    ~pp:(fun ppf (dir, msg_opt) ->
      Format.fprintf
        ppf
        "Invalid data directory '%s'%a."
        dir
        (Format.pp_print_option (fun fmt msg -> Format.fprintf fmt ": %s" msg))
        msg_opt)
    Data_encoding.(obj2 (req "datadir_path" string) (opt "message" string))
    (function
      | Invalid_data_dir {data_dir; msg} -> Some (data_dir, msg) | _ -> None)
    (fun (data_dir, msg) -> Invalid_data_dir {data_dir; msg}) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.could_not_read_data_dir_version"
    ~title:"Could not read data directory version file"
    ~description:"Data directory version file was invalid."
    Data_encoding.(obj1 (req "version_path" string))
    ~pp:(fun ppf path ->
      Format.fprintf
        ppf
        "Tried to read version file at '%s', but the file could not be found \
         or parsed."
        path)
    (function Could_not_read_data_dir_version path -> Some path | _ -> None)
    (fun path -> Could_not_read_data_dir_version path) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.could_not_write_version_file"
    ~title:"Could not write version file"
    ~description:"Version file cannot be written."
    Data_encoding.(obj1 (req "file_path" string))
    ~pp:(fun ppf file_path ->
      Format.fprintf
        ppf
        "Tried to write version file at '%s',  but the file could not be \
         written."
        file_path)
    (function
      | Could_not_write_version_file file_path -> Some file_path | _ -> None)
    (fun file_path -> Could_not_write_version_file file_path) ;
  register_error_kind
    `Permanent
    ~id:"main.data_version.data_dir_needs_upgrade"
    ~title:"The data directory needs to be upgraded"
    ~description:"The data directory needs to be upgraded"
    ~pp:(fun ppf (exp, got) ->
      Format.fprintf
        ppf
        "The data directory version is too old.@,\
         Found '%a', expected '%a'.@,\
         It needs to be upgraded with `octez-node upgrade storage`."
        Version.pp
        got
        Version.pp
        exp)
    Data_encoding.(
      obj2
        (req "expected_version" Version.encoding)
        (req "actual_version" Version.encoding))
    (function
      | Data_dir_needs_upgrade {expected; actual} -> Some (expected, actual)
      | _ -> None)
    (fun (expected, actual) -> Data_dir_needs_upgrade {expected; actual})

module Events = struct
  open Internal_event.Simple

  let section = ["node"; "data_version"]

  let dir_is_up_to_date =
    declare_0
      ~section
      ~level:Notice
      ~name:"dir_is_up_to_date"
      ~msg:"node data dir is up-to-date"
      ()

  let upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"upgrading_node"
      ~msg:"upgrading data directory from {old_version} to {new_version}"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let finished_upgrading_node =
    declare_2
      ~section
      ~level:Notice
      ~name:"finished_upgrading_node"
      ~msg:
        "the node's data directory was automatically upgraded from \
         {old_version} to {new_version} and is now up-to-date"
      ~pp1:Version.pp
      ("old_version", Version.encoding)
      ~pp2:Version.pp
      ("new_version", Version.encoding)

  let update_success =
    declare_0
      ~section
      ~level:Notice
      ~name:"update_success"
      ~msg:"the node data dir is now up-to-date"
      ()

  let aborting_upgrade =
    declare_0
      ~section
      ~level:Notice
      ~name:"aborting_upgrade"
      ~msg:"failed to upgrade storage"
      ()

  let upgrade_status =
    declare_3
      ~section
      ~level:Notice
      ~name:"upgrade_status"
      ~msg:
        "available upgrade: {available_upgrade}. Current version: \
         {current_version}, available version: {available_version}"
      ("available_upgrade", Data_encoding.bool)
      ~pp2:Version.pp
      ("current_version", Version.encoding)
      ~pp3:Version.pp
      ("available_version", Version.encoding)

  let context_kind_marker_detected =
    declare_2
      ~section
      ~level:Warning
      ~name:"context_kind_marker_detected"
      ~msg:
        "context directory {directory} already contains a kind marker; \
         assuming backend {backend}"
      ("directory", Data_encoding.string)
      ("backend", Data_encoding.string)

  let emit = emit
end

let version_file_name = "version.json"

module Version = struct
  type t = {major : int; minor : int}

  let compare v1 v2 =
    let c = Int.compare v1.major v2.major in
    if c <> 0 then c else Int.compare v1.minor v2.minor

  let ( < ) v1 v2 = compare v1 v2 < 0

  let equal v1 v2 = compare v1 v2 = 0

  let make ~major ~minor =
    if Compare.Int.(major < 0 || minor < 0) then
      invalid_arg
        (Printf.sprintf
           "Version.make: version number cannot be negative: %d.%d"
           major
           minor) ;
    {major; minor}

  let parse_version_item s =
    match int_of_string_opt s with
    | None ->
        invalid_arg
          ("Version.parse_version_item: invalid integer: " ^ String.escaped s)
    | Some i -> i

  let of_string s =
    match String.split_on_char '.' s with
    | [major; minor] ->
        make ~major:(parse_version_item major) ~minor:(parse_version_item minor)
    | [_major; minor; patch] ->
        (* Allows a backward compatibility from the previous version schema,
           represented by a triplet. It transforms version X.Y.Z to Y.Z.
           Note that there were no version with X <> 0. *)
        make ~major:(parse_version_item minor) ~minor:(parse_version_item patch)
    | _ -> invalid_arg "Version.of_string: string is not of the form X.Y"

  let to_string {major; minor} = Printf.sprintf "%d.%d" major minor

  let pp fmt v = Format.pp_print_string fmt (to_string v)

  let encoding =
    let open Data_encoding in
    conv to_string of_string (obj1 (req "version" string))
end

(* Data_version history:
 *  - (0.)0.1 : original storage
 *  - (0.)0.2 : never released
 *  - (0.)0.3 : store upgrade (introducing history mode)
 *  - (0.)0.4 : context upgrade (switching from LMDB to IRMIN v2) -- v9.0
 *  - (0.)0.5 : never released -- v10.0~rc1 and 10.0~rc2
 *  - (0.)0.6 : store upgrade (switching from LMDB) -- v11.0
 *  - (0.)0.7 : new store metadata representation -- v12.1
 *  - (0.)0.8 : context upgrade (upgrade to irmin.3.0) -- v13.0
 *  - 1.0     : context upgrade (upgrade to irmin.3.3) -- v14.0
 *  - 2.0     : introduce context GC (upgrade to irmin.3.4) -- v15.0
 *  - 3.0     : change blocks' context hash semantics and introduce
                context split (upgrade to irmin.3.5) -- v16.0
 *  - 3.1     : change encoding for block store status -- v21.0
 *  - 3.2     : update offset format for cemented files to 64-bit -- v22.0
 *  - 3.3     : rename Irmin context directory to brassaia_context -- v24.0 *)

(* FIXME https://gitlab.com/tezos/tezos/-/issues/2861
   We should enable the semantic versioning instead of applying
   hardcoded rules.*)
let v_3_1 = Version.make ~major:3 ~minor:1

let v_3_2 = Version.make ~major:3 ~minor:2

let v_3_3 = Version.make ~major:3 ~minor:3

let current_version = v_3_3

let auto_upgradable_versions = [v_3_2]

let context_kind_to_string = function
  | `Irmin -> "irmin"
  | `Brassaia -> "brassaia"

let context_kind_of_string s =
  match String.lowercase_ascii (String.trim s) with
  | "irmin" -> Some `Irmin
  | "brassaia" -> Some `Brassaia
  | _ -> None

let context_kind_marker ~data_dir ~context_dir_name =
  Filename.concat data_dir (context_dir_name ^ ".kind")

let read_context_kind ~data_dir ~context_dir_name =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! exists = Lwt_unix.file_exists marker in
  if not exists then return_none
  else
    let*! contents =
      Lwt.catch
        (fun () ->
          Lwt_io.with_file ~mode:Lwt_io.Input marker (fun ic ->
              Lwt_io.read_line_opt ic))
        (fun _exn -> Lwt.return_none)
    in
    match contents with
    | None -> return_none
    | Some line -> return (context_kind_of_string line)

let write_context_kind ~data_dir ~context_dir_name kind =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! () =
    Lwt_io.with_file ~mode:Lwt_io.Output ~perm:0o600 marker (fun oc ->
        Lwt_io.write_line oc (context_kind_to_string kind))
  in
  return_unit

let remove_context_kind_marker ~data_dir ~context_dir_name =
  let open Lwt_result_syntax in
  let marker = context_kind_marker ~data_dir ~context_dir_name in
  let*! exists = Lwt_unix.file_exists marker in
  if not exists then return_unit
  else
    let*! () =
      Lwt.catch (fun () -> Lwt_unix.unlink marker) (fun _exn -> Lwt.return_unit)
    in
    return_unit

let default_duo_layout =
  {
    Context_ops.first_backend = Context_ops.Disk_irmin;
    first_context_path = Some "irmin_context";
    second_backend = Context_ops.Disk_brassaia;
    second_context_path = Some "brassaia_context";
  }

type normalized_duo_layout =
  | Duo_irmin_brassaia of {irmin_path : string; brassaia_path : string}
  | Duo_irmin_tezedge of {irmin_path : string; tezedge_path : string}

type detected_backend =
  | Detected_irmin
  | Detected_brassaia
  | Detected_tezedge
  | Detected_duo of normalized_duo_layout

type dir_backend =
  | Dir_irmin of string
  | Dir_brassaia of string
  | Dir_tezedge of string

let default_duo_path = function
  | Context_ops.Disk_irmin -> "irmin_context"
  | Context_ops.Disk_brassaia -> "brassaia_context"
  | Context_ops.Disk_tezedge -> "tezedge_context"

let duo_backend_path layout backend =
  let path_opt =
    if layout.Context_ops.first_backend = backend then layout.first_context_path
    else if layout.second_backend = backend then layout.second_context_path
    else None
  in
  match path_opt with
  | Some path when String.trim path <> "" -> path
  | _ -> default_duo_path backend

let classify_duo_layout layout =
  let has backend =
    layout.Context_ops.first_backend = backend
    || layout.second_backend = backend
  in
  let path backend =
    if has backend then Some (duo_backend_path layout backend) else None
  in
  match
    ( path Context_ops.Disk_irmin,
      path Context_ops.Disk_brassaia,
      path Context_ops.Disk_tezedge )
  with
  | Some irmin_path, Some brassaia_path, _ ->
      Ok (Duo_irmin_brassaia {irmin_path; brassaia_path})
  | Some irmin_path, _, Some tezedge_path ->
      Ok (Duo_irmin_tezedge {irmin_path; tezedge_path})
  | _ ->
      Error
        "Duo backend must specify Irmin paired with either Brassaia or Tezedge."

type error += Invalid_data_dir_version of Version.t * Version.t

type error += Invalid_data_dir of {data_dir : string; msg : string option}

type error += Could_not_read_data_dir_version of string

type error += Could_not_write_version_file of string

module Internal_for_tests = struct
  type detected_backend =
    | Detected_irmin
    | Detected_brassaia
    | Detected_tezedge
    | Detected_duo_irmin_brassaia of {
        irmin_path : string;
        brassaia_path : string;
      }
    | Detected_duo_irmin_tezedge of {irmin_path : string; tezedge_path : string}

  let detect_backend_from_disk ~data_dir =
    let open Lwt_result_syntax in
    let* detection = detect_backend_from_disk ~data_dir in
    let detection' =
      match detection with
      | None -> None
      | Some Detected_irmin -> Some Detected_irmin
      | Some Detected_brassaia -> Some Detected_brassaia
      | Some Detected_tezedge -> Some Detected_tezedge
      | Some (Detected_duo (Duo_irmin_brassaia paths)) ->
          Some
            (Detected_duo_irmin_brassaia
               {
                 irmin_path = paths.irmin_path;
                 brassaia_path = paths.brassaia_path;
               })
      | Some (Detected_duo (Duo_irmin_tezedge paths)) ->
          Some
            (Detected_duo_irmin_tezedge
               {
                 irmin_path = paths.irmin_path;
                 tezedge_path = paths.tezedge_path;
               })
    in
    return detection'
end

let version_file data_dir = Filename.concat data_dir version_file_name

let warning_clean_directory files =
  let to_delete =
    Format.asprintf
      "%a"
      (Format.pp_print_list
         ~pp_sep:(fun fmt () -> Format.fprintf fmt ", ")
         Format.pp_print_string)
      files
  in
  Format.sprintf
    "Please provide a clean directory by removing the following files: %s@.You \
     can also use --force to automatically erase the above files."
    to_delete

let clean_directory ~data_dir =
  let open Lwt_result_syntax in
  List.iter_es (fun f ->
      protect @@ fun () ->
      let f = Filename.concat data_dir f in
      let*! is_dir = Lwt_utils_unix.is_directory f in
      let*! () =
        if is_dir then Lwt_utils_unix.remove_dir f else Lwt_unix.unlink f
      in
      return_unit)

let write_version_file data_dir =
  let version_file = version_file data_dir in
  Lwt_utils_unix.Json.write_file
    version_file
    (Data_encoding.Json.construct Version.encoding current_version)
  |> trace (Could_not_write_version_file version_file)

let read_version_file version_file =
  let open Lwt_result_syntax in
  let* json =
    trace
      (Could_not_read_data_dir_version version_file)
      (Lwt_utils_unix.Json.read_file version_file)
  in
  try return (Data_encoding.Json.destruct Version.encoding json)
  with _ -> tzfail (Could_not_read_data_dir_version version_file)

let check_data_dir_version data_dir =
  let open Lwt_result_syntax in
  let version_file = version_file data_dir in
  let*! file_exists = Lwt_unix.file_exists version_file in
  if not file_exists then tzfail (Could_not_read_data_dir_version version_file)
  else
    let* version = read_version_file version_file in
    if Version.(equal version current_version) then return_none
    else
      match
        List.find_opt
          (fun (v, _) -> Version.equal v version)
          upgradable_data_version
      with
      | Some f -> return_some f
      | None -> tzfail (Invalid_data_dir_version (current_version, version))

type ensure_mode =
  | Exists
  | Is_bare of {clean_if_needed : bool}
  | Is_compatible

let ensure_data_dir ~mode data_dir =
  let open Lwt_result_syntax in
  let write_version () =
    let* () = write_version_file data_dir in
    return_none
  in
  Lwt.catch
    (fun () ->
      let*! file_exists = Lwt_unix.file_exists data_dir in
      if file_exists then
        let*! files =
          Lwt_stream.to_list (Lwt_unix.files_of_directory data_dir)
        in
        let files =
          List.filter
            (fun s ->
              s <> "." && s <> ".." && s <> version_file_name
              && s <> default_identity_file_name
              && s <> default_config_file_name
              && s <> default_peers_file_name
              && (not (Filename.check_suffix s "rolling"))
              && not (Filename.check_suffix s "full"))
            files
        in
        match (files, mode) with
        | [], _ -> write_version ()
        | files, Is_bare {clean_if_needed} ->
            if clean_if_needed then
              let* () = clean_directory ~data_dir files in
              return_none
            else
              let msg = Some (warning_clean_directory files) in
              tzfail (Invalid_data_dir {data_dir; msg})
        | _, Is_compatible -> check_data_dir_version data_dir
        | _files, Exists -> return_none
      else
        let*! () = Lwt_utils_unix.create_dir ~perm:0o700 data_dir in
        write_version ())
    (function
      | Unix.Unix_error _ -> tzfail (Invalid_data_dir {data_dir; msg = None})
      | exc -> Lwt.reraise exc)

let upgrade_data_dir ~data_dir genesis ~chain_name ~sandbox_parameters =
  let open Lwt_result_syntax in
  let* o = ensure_data_dir ~mode:Is_compatible data_dir in
  match o with
  | None ->
      let*! () = Events.(emit dir_is_up_to_date ()) in
      return_unit
  | Some (version, upgrade) -> (
      let*! () = Events.(emit upgrading_node (version, current_version)) in
      let*! r = upgrade ~data_dir genesis ~chain_name ~sandbox_parameters in
      match r with
      | Ok _success_message ->
          let* () = write_version_file data_dir in
          let*! () = Events.(emit update_success ()) in
          return_unit
      | Error e ->
          let*! () = Events.(emit aborting_upgrade) () in
          Lwt.return (Error e))

let ensure_data_dir ?(mode = Is_compatible) genesis data_dir =
  let open Lwt_result_syntax in
  let* o = ensure_data_dir ~mode data_dir in
  match o with
  | None -> return_unit
  | Some (version, upgrade)
    when Version.(version < current_version)
         && List.exists (Version.equal version) auto_upgradable_versions -> (
      let*! () = Events.(emit upgrading_node (version, current_version)) in
      let*! r =
        upgrade ~data_dir genesis ~chain_name:() ~sandbox_parameters:()
      in
      match r with
      | Ok _ ->
          let* () = write_version_file data_dir in
          let*! () = Events.(emit update_success ()) in
          let*! () =
            Events.(emit finished_upgrading_node (version, current_version))
          in
          return_unit
      | Error e ->
          let*! () = Events.(emit aborting_upgrade) () in
          Lwt.return (Error e))
  | Some (version, _) when Version.(version < current_version) ->
      tzfail
        (Data_dir_needs_upgrade {expected = current_version; actual = version})
  | Some (version, _) ->
      tzfail (Invalid_data_dir_version (current_version, version))

let upgrade_status ~data_dir =
  let open Lwt_result_syntax in
  let* data_dir_version = read_version_file (version_file data_dir) in
  let available_upgrade = Version.(data_dir_version < current_version) in
  let*! () =
    Events.(
      emit upgrade_status (available_upgrade, data_dir_version, current_version))
  in
  return available_upgrade
