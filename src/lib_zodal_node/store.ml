(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type slot_id = {published_level : int32; slot_index : int}

type t = {root_dir : string}

type error +=
  | Cannot_encode_line of {
      published_level : int32;
      slot_index : int;
      kind : Cryptobox.line_kind;
      index : int;
    }
  | Cannot_decode_line of {path : string}
  | Cannot_prune_slot_dir of {path : string; msg : string}

let () =
  register_error_kind
    `Permanent
    ~id:"zodal_node.store.cannot_encode_line"
    ~title:"Cannot encode a ZODA line"
    ~description:"A ZODA line could not be serialised for storage."
    ~pp:(fun ppf (published_level, slot_index, index) ->
      Format.fprintf
        ppf
        "Cannot encode line %d of slot (level %ld, index %d) for storage."
        index
        published_level
        slot_index)
    Data_encoding.(
      obj3
        (req "published_level" int32)
        (req "slot_index" int31)
        (req "index" int31))
    (function
      | Cannot_encode_line {published_level; slot_index; index; _} ->
          Some (published_level, slot_index, index)
      | _ -> None)
    (fun (published_level, slot_index, index) ->
      (* [kind] is irrelevant to the serialised error; default to [Row]. *)
      Cannot_encode_line
        {published_level; slot_index; kind = Cryptobox.Row; index}) ;
  register_error_kind
    `Permanent
    ~id:"zodal_node.store.cannot_decode_line"
    ~title:"Cannot decode a stored ZODA line"
    ~description:"A stored ZODA line could not be deserialised."
    ~pp:(fun ppf path ->
      Format.fprintf ppf "Cannot decode the line stored at %s." path)
    Data_encoding.(obj1 (req "path" string))
    (function Cannot_decode_line {path} -> Some path | _ -> None)
    (fun path -> Cannot_decode_line {path}) ;
  register_error_kind
    `Permanent
    ~id:"zodal_node.store.cannot_prune_slot_dir"
    ~title:"Cannot prune a ZODA slot directory"
    ~description:"A slot directory could not be removed during line-store GC."
    ~pp:(fun ppf (path, msg) ->
      Format.fprintf ppf "Cannot prune slot directory %s: %s." path msg)
    Data_encoding.(obj2 (req "path" string) (req "msg" string))
    (function
      | Cannot_prune_slot_dir {path; msg} -> Some (path, msg) | _ -> None)
    (fun (path, msg) -> Cannot_prune_slot_dir {path; msg})

let has_prefix ~prefix s =
  let lp = String.length prefix in
  String.length s >= lp && String.equal (String.sub s 0 lp) prefix

let kind_prefix = function Cryptobox.Row -> "row_" | Cryptobox.Col -> "col_"

let slot_dir t {published_level; slot_index} =
  Filename.concat
    t.root_dir
    (Format.asprintf "%ld_%d" published_level slot_index)

let line_path t slot_id ~kind ~index =
  Filename.concat
    (slot_dir t slot_id)
    (Format.sprintf "%s%d" (kind_prefix kind) index)

let init ~root_dir =
  let open Lwt_result_syntax in
  let*! () = Lwt_utils_unix.create_dir root_dir in
  return {root_dir}

let root_dir t = t.root_dir

let save t slot_id line =
  let open Lwt_result_syntax in
  let kind = Cryptobox.line_kind line in
  let index = Cryptobox.line_index line in
  let*? encoded =
    match Data_encoding.Binary.to_bytes Cryptobox.line_encoding line with
    | Ok bytes -> Ok bytes
    | Error _ ->
        Error
          (TzTrace.make
             (Cannot_encode_line
                {
                  published_level = slot_id.published_level;
                  slot_index = slot_id.slot_index;
                  kind;
                  index;
                }))
  in
  let dir = slot_dir t slot_id in
  let*! () = Lwt_utils_unix.create_dir dir in
  let path = line_path t slot_id ~kind ~index in
  (* Write through a temporary file in the same directory then rename, so a
     concurrent reader never sees a half-written line. *)
  let*! res =
    Lwt_utils_unix.with_atomic_open_out path ~temp_dir:dir (fun fd ->
        Lwt_utils_unix.write_bytes fd encoded)
  in
  match res with
  | Ok () -> return_unit
  | Error io_error -> Lwt.return (Lwt_utils_unix.tzfail_of_io_error io_error)

let find t slot_id ~kind ~index =
  let open Lwt_result_syntax in
  let path = line_path t slot_id ~kind ~index in
  if not (Sys.file_exists path) then return_none
  else
    let*! content = Lwt_utils_unix.read_file path in
    match
      Data_encoding.Binary.of_bytes
        Cryptobox.line_encoding
        (Bytes.of_string content)
    with
    | Ok line -> return_some line
    | Error _ -> tzfail (Cannot_decode_line {path})

let mem t slot_id ~kind ~index =
  Lwt.return (Sys.file_exists (line_path t slot_id ~kind ~index))

let count t slot_id ~kind =
  let open Lwt_result_syntax in
  let dir = slot_dir t slot_id in
  if not (Sys.file_exists dir && Sys.is_directory dir) then return 0
  else
    let prefix = kind_prefix kind in
    let entries = Sys.readdir dir in
    return
      (Array.fold_left
         (fun acc name -> if has_prefix ~prefix name then acc + 1 else acc)
         0
         entries)

(* Recover the published level a slot directory name encodes. Names are
   [{published_level}_{slot_index}] (see [slot_dir]); an entry that does not
   parse (e.g. some stray file) is ignored by [gc]. *)
let level_of_slot_dir name =
  match String.split_on_char '_' name with
  | level :: _ -> Int32.of_string_opt level
  | [] -> None

let gc t ~below_level =
  let open Lwt_syntax in
  if not (Sys.file_exists t.root_dir && Sys.is_directory t.root_dir) then
    Lwt_result_syntax.return (0, [])
  else
    (* [remove_dir] is non-atomic (unlink-sweep then [rmdir]) and signals failure
       by {e raising} [Unix.Unix_error]. A concurrent [save] that repopulates a
       directory mid-sweep therefore surfaces as an [ENOTEMPTY] exception. Catch
       it per directory so a single failed removal is reported as a [tztrace]
       (and retried on the next head) instead of aborting the whole head loop —
       the [line_retention] floor already makes such a race practically
       impossible, this is the belt-and-suspenders that keeps it non-fatal if it
       ever happens. *)
    let rec loop removed failures = function
      | [] -> Lwt_result_syntax.return (removed, List.rev failures)
      | name :: rest -> (
          match level_of_slot_dir name with
          | Some level when Compare.Int32.(level < below_level) ->
              let path = Filename.concat t.root_dir name in
              Lwt.catch
                (fun () ->
                  let* () = Lwt_utils_unix.remove_dir path in
                  loop (removed + 1) failures rest)
                (fun exn ->
                  let failure =
                    TzTrace.make
                      (Cannot_prune_slot_dir
                         {path; msg = Printexc.to_string exn})
                  in
                  loop removed (failure :: failures) rest)
          | Some _ | None -> loop removed failures rest)
    in
    loop 0 [] (Array.to_list (Sys.readdir t.root_dir))
