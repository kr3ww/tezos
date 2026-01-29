(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Error_monad

type error +=
  | Missing_stored_kvs_data of {filepath : string; index : int}
  | Wrong_encoded_value_size of {
      file : string;
      index : int;
      expected : int;
      got : int;
    }
  | Closed of {action : string}
  | Corrupted_data of {action : string; filepath : string; index : int}
  | Encoding_failed of {filepath : string; index : int}
  | Decoding_failed of {filepath : string; index : int}

let () =
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.missing_kvs_data"
    ~title:"Missing stored data from KVS"
    ~description:"Failed to load stored data from KVS"
    ~pp:(fun ppf (path, index) ->
      Format.fprintf
        ppf
        "Failed to load on-disk data: no corresponding data found in file %s \
         at index %d."
        path
        index)
    Data_encoding.(obj2 (req "filepath" string) (req "index" int31))
    (function
      | Missing_stored_kvs_data {filepath; index} -> Some (filepath, index)
      | _ -> None)
    (fun (filepath, index) -> Missing_stored_kvs_data {filepath; index}) ;
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.wrong_encoded_value_size"
    ~title:"Wrong encoded value size"
    ~description:"Try to write a value that does not match the expected size"
    ~pp:(fun ppf (file, index, expected, got) ->
      Format.fprintf
        ppf
        "While encoding a value with index '%d' on file '%s', the value size \
         was expected to be '%d'. Got '%d'."
        index
        file
        expected
        got)
    Data_encoding.(
      obj4
        (req "file" string)
        (req "index" int31)
        (req "expected_size " int31)
        (req "got_size" int31))
    (function
      | Wrong_encoded_value_size {file; index; expected; got} ->
          Some (file, index, expected, got)
      | _ -> None)
    (fun (file, index, expected, got) ->
      Wrong_encoded_value_size {file; index; expected; got}) ;
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.closed"
    ~title:"Key value stored was closed"
    ~description:"Action performed while the store is closed"
    ~pp:(fun ppf action ->
      Format.fprintf
        ppf
        "Failed to performa action '%s' because the store was closed"
        action)
    Data_encoding.(obj1 (req "action" string))
    (function Closed {action} -> Some action | _ -> None)
    (fun action -> Closed {action}) ;
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.corrupted_data"
    ~title:"key value store data is corrupted"
    ~description:"A data of the key value store was corrupted"
    ~pp:(fun ppf (action, file, index) ->
      Format.fprintf
        ppf
        "Could not complete action '%s' because the data associated to file \
         '%s' and key index '%d' because the data is corrupted. Likely the \
         store was shutdown abnormally. If you see this message, please report \
         it."
        action
        file
        index)
    Data_encoding.(
      obj3 (req "action" string) (req "filepath" string) (req "index" int31))
    (function
      | Corrupted_data {action; filepath; index} ->
          Some (action, filepath, index)
      | _ -> None)
    (fun (action, filepath, index) -> Corrupted_data {action; filepath; index}) ;
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.encoding_failed"
    ~title:"key value store failed to encode the data"
    ~description:"A failure was triggered while encoding the data"
    ~pp:(fun ppf (file, index) ->
      Format.fprintf
        ppf
        "While writing the data associated to file '%s' and key index '%d', a \
         failure was triggered during the encoding"
        file
        index)
    Data_encoding.(obj2 (req "filepath" string) (req "index" int31))
    (function
      | Encoding_failed {filepath; index} -> Some (filepath, index) | _ -> None)
    (fun (filepath, index) -> Encoding_failed {filepath; index}) ;
  register_error_kind
    `Permanent
    ~id:"stdlib_unix.decoding_failed"
    ~title:"key value store failed to decode the data"
    ~description:"A failure was triggered while decoding the data"
    ~pp:(fun ppf (file, index) ->
      Format.fprintf
        ppf
        "While reading the data associated to file '%s' and key index '%d', a \
         failure was triggered during the decoding"
        file
        index)
    Data_encoding.(obj2 (req "filepath" string) (req "index" int31))
    (function
      | Decoding_failed {filepath; index} -> Some (filepath, index) | _ -> None)
    (fun (filepath, index) -> Decoding_failed {filepath; index})

module Events = struct
  include Internal_event.Simple

  let section = ["key value store"]

  let warn_non_opened_file_descriptor =
    declare_0
      ~section
      ~name:"bad_file_descriptor"
      ~level:Warning
      ~msg:
        "Trying to unlock/close a non-open file descriptor, is the file \
         already closed?\n"
      ()
end

type ('key, 'value) layout = {
  encoding : 'value Data_encoding.t;
  eq : 'value -> 'value -> bool;
  index_of : 'key -> int;
  filepath : string;
  value_size : int;
  number_of_keys_per_file : int;
}

(* The bitset of each file takes 4096 bytes. Because the bitset is
   actually a byte set, it means that the maximum number of keys is
   bounded by this size. We could optimize this to store `8` times
   more keys in the future or also increase the size of the
   bitset. *)
let max_number_of_keys_per_file = 4096

(* TODO: https://gitlab.com/tezos/tezos/-/issues/6033
   For now the bitset is a byte set...
   With a true bitset, we'd have [max_number_of_keys_per_file/8].
   Should be ok in practice since an atomic read/write on Linux is 4KiB.
*)
let file_prefix_bitset_size = max_number_of_keys_per_file

(** The module [Files] handles writing and reading into memory-mapped files. A
    virtual file is backed by a physical file and a key is just an index (from 0
    to [max_number_of_keys_per_file - 1]). As values within a file have a fixed size, the
    index encodes the position of the associated value within the physical file.

    This module basically implements the key-value store, by grouping sets of
    key-value pairs in files. Each file comes with its own layout, specifying in
    particular the value size.

    This module must properly handle resource utilization, especially file
    descriptors.

    The structure {!Files.t} guarantees that no more than the specified
    [lru_size] file descriptors can be open at the same time.
*)
module Files : sig
  type 'value t

  val init : lru_size:int -> 'value t

  val close : 'value t -> unit Lwt.t

  val write :
    ?override:bool ->
    'value t ->
    ('key, 'value) layout ->
    'key ->
    'value ->
    unit tzresult Lwt.t

  val read : 'value t -> ('key, 'value) layout -> 'key -> 'value tzresult Lwt.t

  val value_exists :
    'value t -> ('key, 'value) layout -> 'key -> bool tzresult Lwt.t

  val count_values : 'value t -> ('key, 'value) layout -> int tzresult Lwt.t

  val remove : 'value t -> ('key, 'value) layout -> unit tzresult Lwt.t

  val read_value_from :
    [`Fd of Lwt_unix.file_descr | `Bytes of bytes] ->
    ('key, 'value) layout ->
    'key ->
    'value tzresult

  module View : sig
    val opened_files : 'value t -> int

    val ongoing_actions : 'value t -> int
  end
end = struct
  module LRU = Ringo.LRU_Collection

  module Table = Hashtbl.Make (struct
    include String

    let hash = Hashtbl.hash
  end)

  (* The following cache allows to cache in memory values that were
     accessed recently. There is one cache per file opened. *)
  module Cache = Hashtbl.Make (struct
    type t = int

    let equal = Int.equal

    (* The index identifies uniquely the content. No need to hash it. *)
    let hash n = n
  end)

  (* This datatype represents an opened virtual file. *)
  type 'value opened_file = {
    fd : Lwt_unix.file_descr;
    (* The file descriptor of the corresponding physical file. The file is
       always prefixed by the bitset indicating the values stored in this file,
       see the {bitset} field. *)
    bitset : Lwt_bytes.t;
    (* This bitset encodes which values are present. *)
    count : int;
    (* The number of values. This is the same as the number of bits which are
       set in the bitset. *)
    cache : 'value Cache.t;
    (* This cache keeps in memory values accessed recently. It is bounded by the
       maximum number of values the file can contain. It is cleaned up only once
       the file is removed from the LRU (see {lru}). *)
    lru_node : string LRU.node; (* LRU node associated with the current file. *)
  }

  let number_of_set_bits (bitset : Lwt_bytes.t) size : int =
    let count = ref 0 in
    for i = 0 to size - 1 do
      (* We don't count the entries being concurrently written (byte
         `\002`) as present because reading them now would fail with a
         Corrupted_data error. *)
      if bitset.{i} = '\001' then count := !count + 1
    done ;
    !count

  (* This datatype represents a virtual file and its current status (opening,
     opened, closing). *)
  type 'value file =
    | Opening of 'value opened_file Lwt.t
    (* The promise is fulfilled only once the file descriptor is opened. *)
    | Closing of unit Lwt.t
  (* The promise is fulfilled only once the file descriptor is closed. *)

  (* This datatype encodes the promise returned by the current action
     performed by the store. *)
  type 'value action_output =
    | Close of unit Lwt.t (* The promise returns by [close] contains no data. *)
    | Read of ('value opened_file option * 'value tzresult) Lwt.t
      (* The promise returned by [read] contains the file read, if it
         exists, as well as the value read if it exists, or an error. *)
    | Write of ('value opened_file * unit tzresult) Lwt.t
      (* The promise returned by [write] contains the file loaded or
         created, and returns nothing (except if an error occured
         during the write). *)
    | Value_exists of ('value opened_file option * bool tzresult) Lwt.t
      (* The promise returned by [value_exists] contains the file read,
         if it exists, as well as the existence of the key. *)
    | Count_values of ('value opened_file option * int tzresult) Lwt.t
      (* The promise returned by [count_values] contains the file read,
         if it exists, as well as the number of keys. *)
    | Remove of unit Lwt.t
  (* The promise returned by [remove] contains nothing. *)

  (* The state of the store. *)
  type 'value t = {
    closed : bool ref;
        (* [true] if the store was closed. Current actions will
           end, and any other actions will fail. *)
    last_actions : 'value action_output Table.t;
        (* [last_actions] contains the last action performed, per file. It must be
           updated atomically when a new action is performed. *)
    files : 'value file Table.t;
        (* [files] is the table of opened, opening, or closing files. It must be
           updated atomically before opening or closing the associated file
           descriptor. *)
    lru : string LRU.t;
        (* [lru] contains the set of names of the files that are opened. It
           ensures there is a limited number of file descriptors opened. *)
  }

  (* The invariant behind this type ensures that

     (A) filename \in lru -> filename \in files /\ filename \in last_actions

     (B) The number of file descriptors opened is bounded by the
     capacity of the LRU

     As a consequence, a read or write in the store can remove another
     file from the LRU. If an action was already performing on such a
     file, the store waits for this action to be terminated and close
     the file before opening a new one.

     Such an eviction explains why the invariant:

     (C) filename \in files -> filename \in lru

     does not hold.

     This store can be shutdown only once. Any other actions performed
     after the store has been closed will fail. The promise returned
     by the close function will be fulfilled only once all the current
     actions will be completed.

     The store ensures that actions performed on a given file are done
     sequentially. *)

  module View = struct
    let opened_files {files; _} = Table.length files

    let ongoing_actions {last_actions; _} = Table.length last_actions
  end

  let init ~lru_size =
    (* FIXME https://gitlab.com/tezos/tezos/-/issues/6774

       We may need to support a lockfile to prevent any runtime issues
       if two processes are configured to have R/W access on the same
       storage. We could decide that it is up to the user of this
       module to implement such a mechanism. *)
    let last_actions = Table.create lru_size in
    let files = Table.create lru_size in
    let lru = LRU.create lru_size in
    let closed = ref false in
    {closed; last_actions; files; lru}

  (* The promise returned by this function is fulfilled when the
     current action is completed. The promise returns the opened file
     associated to the action if it exists once the action is
     completed. *)
  let wait_last_action =
    let open Lwt_syntax in
    function
    | Read p ->
        let* file, _ = p in
        return file
    | Close p ->
        let* () = p in
        return_none
    | Write p ->
        let* file, _ = p in
        return_some file
    | Value_exists p ->
        let* file, _ = p in
        return file
    | Count_values p ->
        let* file, _ = p in
        return file
    | Remove p ->
        let* () = p in
        return_none

  (* This function is the only one that calls [Lwt_unix.close]. *)
  let close_opened_file opened_file = Lwt_unix.close opened_file.fd

  (* The 'n'th byte of the bitset indicates whether a value is stored or not. *)
  let key_exists handle index =
    let bit = handle.bitset.{index} in
    if bit = '\000' then `Not_found
    else if bit = '\001' then `Found
    else `Corrupted

  (* This computation relies on the fact that the size of all the
     values are fixed, and the values are stored after the bitset. *)
  let position_of layout index =
    file_prefix_bitset_size + (index * layout.value_size)

  let read_value_from data layout key =
    let open Result_syntax in
    let value_size = layout.value_size in
    let index = layout.index_of key in
    let pos = position_of layout index in
    let buf = Bytes.create value_size in

    (* Helper to decode exactly one fixed-size bytes in [buf]. *)
    let decode () =
      catch_f
        (fun () -> Data_encoding.Binary.of_bytes_exn layout.encoding buf)
        (fun _exn -> Decoding_failed {filepath = layout.filepath; index})
    in
    (* Copy the correct data frame into [buf], regardless of the data source. *)
    match data with
    | `Fd fd ->
        let mmap =
          Lwt_bytes.map_file
            ~fd:(Lwt_unix.unix_file_descr fd)
            ~pos:(Int64.of_int pos)
            ~size:value_size
            ~shared:true
            ()
        in
        Lwt_bytes.blit_to_bytes mmap 0 buf 0 value_size ;
        decode ()
    | `Bytes src ->
        if pos + value_size > Bytes.length src then
          tzfail @@ Decoding_failed {filepath = layout.filepath; index}
        else (
          Bytes.blit src pos buf 0 value_size ;
          decode ())

  let read_with_opened_file layout opened_file key =
    let open Lwt_syntax in
    let index = layout.index_of key in
    let filepath = layout.filepath in
    match key_exists opened_file index with
    | `Not_found ->
        return
          ( Some opened_file,
            Error
              (Error_monad.TzTrace.make
                 (Missing_stored_kvs_data {filepath = layout.filepath; index}))
          )
    | `Corrupted ->
        return
          ( Some opened_file,
            Error
              (Error_monad.TzTrace.make
                 (Corrupted_data {action = "read"; filepath; index})) )
    | `Found -> (
        match Cache.find opened_file.cache index with
        | None -> (
            (* If the value is not in the cache, we do an "I/O" via mmap. *)
            (* Note that the following code executes atomically Lwt-wise. *)
            let data = read_value_from (`Fd opened_file.fd) layout key in
            match data with
            | Error err -> Lwt.return (Some opened_file, Error err)
            | Ok data ->
                Cache.add opened_file.cache index data ;
                return (Some opened_file, Ok data))
        | Some v -> return (Some opened_file, Ok v))

  let write_with_opened_file ~override layout opened_file key data =
    let open Lwt_syntax in
    let index = layout.index_of key in
    let filepath = layout.filepath in
    let key_already_present = key_exists opened_file index in
    match (key_already_present, override) with
    | `Corrupted, false ->
        Lwt.return
          ( opened_file,
            Error
              (Error_monad.TzTrace.make
                 (Corrupted_data {action = "write"; filepath; index})) )
    | `Found, false -> Lwt.return (opened_file, Ok ())
    | `Corrupted, true | `Found, true | `Not_found, _ -> (
        let pos = position_of layout index in
        let mmap =
          Lwt_bytes.map_file
            ~fd:(Lwt_unix.unix_file_descr opened_file.fd)
            ~pos:(Int64.of_int pos)
            ~size:layout.value_size
            ~shared:true
            ()
        in
        let bytes =
          catch_f
            (fun () -> Data_encoding.Binary.to_bytes_exn layout.encoding data)
            (fun _ -> Encoding_failed {filepath; index})
        in
        match bytes with
        | Error err -> return (opened_file, Error err)
        | Ok bytes ->
            let encoded_size = Bytes.length bytes in
            (* We check that the encoded size is the expected one. *)
            if encoded_size <> layout.value_size then
              Lwt.return
                ( opened_file,
                  Error
                    (Error_monad.TzTrace.make
                       (Wrong_encoded_value_size
                          {
                            file = layout.filepath;
                            index;
                            expected = layout.value_size;
                            got = encoded_size;
                          })) )
            else (
              (* This is necessary only when overriding values. *)
              opened_file.bitset.{index} <- '\002' ;
              Lwt_bytes.blit_from_bytes bytes 0 mmap 0 layout.value_size ;
              Cache.replace opened_file.cache index data ;
              opened_file.bitset.{index} <- '\001' ;
              (* If the key was not yet present, increment the [count] field *)
              let opened_file =
                if key_already_present = `Not_found then
                  {opened_file with count = opened_file.count + 1}
                else opened_file
              in
              return (opened_file, Ok ())))

  let remove_with_opened_file files lru filepath opened_file =
    let open Lwt_syntax in
    let* () = close_opened_file opened_file in
    LRU.remove lru opened_file.lru_node ;
    Table.remove files filepath ;
    Lwt_unix.unlink filepath

  module Action = struct
    let get_file_from_last_action files last_actions filepath =
      let open Lwt_syntax in
      let last_or_concurrent_action = Table.find_opt last_actions filepath in
      (* If an action is happening concurrently on the file, we wait
         for it to end.
         The action returns the opened file if any. *)
      match last_or_concurrent_action with
      | None -> (
          let file_cached = Table.find_opt files filepath in
          match file_cached with
          | None -> Lwt.return_none
          | Some (Closing p) ->
              let* () = p in
              Lwt.return_none
          | Some (Opening p) ->
              let* opened_file = p in
              Lwt.return_some opened_file)
      | Some action -> wait_last_action action

    (* Any action on the key value store can be implemented in this way. *)
    let generic_action files last_actions filepath ~on_file_closed
        ~on_file_opened =
      let open Lwt_syntax in
      let* opened_file_opt =
        get_file_from_last_action files last_actions filepath
      in
      match opened_file_opt with
      | None -> on_file_closed ~on_file_opened
      | Some opened_file -> on_file_opened opened_file

    let close_file files lru last_actions filepath =
      let on_file_closed ~on_file_opened:_ = Lwt.return_unit in
      let on_file_opened opened_file =
        let open Lwt_syntax in
        let+ () = close_opened_file opened_file in
        LRU.remove lru opened_file.lru_node
      in
      generic_action files last_actions filepath ~on_file_closed ~on_file_opened

    let read ~on_file_closed files last_actions layout key =
      let on_file_opened opened_file =
        read_with_opened_file layout opened_file key
      in
      generic_action
        files
        last_actions
        layout.filepath
        ~on_file_closed
        ~on_file_opened

    let value_exists ~on_file_closed files last_actions layout key =
      let on_file_opened opened_file =
        let index = layout.index_of key in
        let filepath = layout.filepath in
        match key_exists opened_file index with
        | `Corrupted ->
            Lwt.return
              ( Some opened_file,
                Error
                  (Error_monad.TzTrace.make
                     (Corrupted_data {action = "value_exists"; filepath; index}))
              )
        | `Found -> Lwt.return (Some opened_file, Ok true)
        | `Not_found -> Lwt.return (Some opened_file, Ok false)
      in
      generic_action
        files
        last_actions
        layout.filepath
        ~on_file_closed
        ~on_file_opened

    let count_values ~on_file_closed files last_actions layout =
      let on_file_opened opened_file =
        Lwt.return (Some opened_file, Ok opened_file.count)
      in
      generic_action
        files
        last_actions
        layout.filepath
        ~on_file_closed
        ~on_file_opened

    let write ~on_file_closed ~override files last_actions layout key data =
      let on_file_opened opened_file =
        write_with_opened_file ~override layout opened_file key data
      in
      generic_action
        files
        last_actions
        layout.filepath
        ~on_file_closed
        ~on_file_opened

    let remove_file ~on_file_closed files last_actions lru filepath =
      let on_file_opened opened_file =
        remove_with_opened_file files lru filepath opened_file
      in
      generic_action files last_actions filepath ~on_file_closed ~on_file_opened
  end

  let close_file files lru last_actions filepath =
    (* Since this function does not aim to be exposed, we do not check
       whether the store is closed. This would actually be a mistake
       since it is used while the store is closing.

       Moreover, we do not remove the file from the LRU. The reason is
       this function is called twice:

       - when the file is evicted from the LRU (so it was already removed)

       - when closing the store. In that case, after closing the store
       we clean up the LRU.
    *)
    let open Lwt_syntax in
    (* [p] is a promise that triggers the action of closing the
       file. It is important to not wait on it so that we can update
       the store's last_actions atomically to ensure invariant (A). *)
    let p = Action.close_file files lru last_actions filepath in

    Table.replace files filepath (Closing p) ;
    Table.replace last_actions filepath (Close p) ;
    let* () = p in
    Table.remove files filepath ;
    (* To avoid any memory leaks, we woud like to remove the
       corresponding entry from the [last_actions] table. However, while
       closing the file, another action could have been performed. In
       that case, we don't want to remove the corresponding entry in
       the [last_actions] table.

       Hence, we remove only entries if no other concurrent actions
       happened while closing the file (except closing the very same
       file). *)
    (match Table.find_opt last_actions filepath with
    | Some (Close p) -> (
        match Lwt.state p with
        | Lwt.Return _ -> Table.remove last_actions filepath
        | _ -> ())
    | _ -> ()) ;
    Lwt.return_unit

  (* The promise returned by this function is fullfiled once all the
     current actions are completed and all the opened files are
     closed. This function should be idempotent. *)
  let close {last_actions; files; lru; closed} =
    let open Lwt_syntax in
    if !closed then return_unit
    else (
      closed := true ;
      let* () =
        Table.iter_s
          (fun filename _ -> close_file files lru last_actions filename)
          files
      in
      LRU.clear lru ;
      return_unit)

  (* This function returns the lru node added and a promise for
     closing the file evicted by the LRU.

     This is probably the most touchy part of the KVS stores. Many
     issues/problems come from this piece of code. So be careful when
     modifying it, and be sure that your modifications can be caught
     by the PBT test. *)
  let add_lru files last_actions lru filename =
    let open Lwt_syntax in
    let rec loop () =
      if LRU.capacity lru = LRU.length lru then
        let node = LRU.oldest_element lru |> Stdlib.Option.get in
        let filepath = LRU.data node in
        (* We want to ensure that the number of file descriptors opened
           is bounded by the size of the LRU. This is why we wait first
           for the eviction promise to be fulfilled that will close the
           file evicted. *)
        let* () = close_file files lru last_actions filepath in
        (* We call recursively to be sure that when trying to add the
           node again, no node will be evicted. This strategy may
           create in theory some starvation since while doing this
           other nodes may have been added to the KVS, and
           consequently, we may have to wait closing more files. In
           practice, it should not be an issue: The starvation can
           happen only if the store is busy all the time. *)
        (loop [@ocaml.tailcall]) ()
      else
        let lru_node = LRU.add lru filename in
        Lwt.return lru_node
    in
    loop ()

  (* This function aims to be used when the file already exists on the
     file system. *)
  let load_file files last_actions lru filename =
    let open Lwt_syntax in
    let* lru_node = add_lru files last_actions lru filename in
    let* fd = Lwt_unix.openfile filename [O_RDWR; O_CLOEXEC] 0o644 in
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/6033
       Should we check that the file is at least as big as the bitset? *)
    let bitset =
      Lwt_bytes.map_file
        ~fd:(Lwt_unix.unix_file_descr fd)
        ~shared:true
        ~size:file_prefix_bitset_size
        ()
    in
    return
      {
        fd;
        bitset;
        count = number_of_set_bits bitset file_prefix_bitset_size;
        cache = Cache.create 101;
        lru_node;
      }

  (* This function aims to be used when a write action is performed on
     a file that does not exist yet. *)
  let initialize_file files last_actions lru layout =
    let open Lwt_syntax in
    let* lru_node = add_lru files last_actions lru layout.filepath in
    let* fd =
      Lwt_unix.openfile
        layout.filepath
        [O_RDWR; O_CREAT; O_EXCL; O_CLOEXEC]
        0o644
    in
    let total_size =
      file_prefix_bitset_size
      + (layout.number_of_keys_per_file * layout.value_size)
    in
    let* () = Lwt_unix.ftruncate fd total_size in
    let unix_fd = Lwt_unix.unix_file_descr fd in
    let bitset =
      Lwt_bytes.map_file
        ~fd:unix_fd
        ~shared:true
        ~size:file_prefix_bitset_size
        ()
    in
    return {fd; bitset; count = 0; cache = Cache.create 101; lru_node}

  (* This function is associated with the [Read] and [Value_exists] actions. *)
  let may_load_file files last_actions lru filepath =
    let open Lwt_syntax in
    let* b = Lwt_unix.file_exists filepath in
    if b then Lwt.return_some (load_file files last_actions lru filepath)
    else Lwt.return_none

  (* This function is associated with the [Remove] action. *)
  let may_remove_file filepath =
    let open Lwt_syntax in
    let* b = Lwt_unix.file_exists filepath in
    if b then Lwt_unix.unlink filepath else Lwt.return_unit

  (* This function is associated with the [Write] action. *)
  let load_or_initialize_file files last_actions lru layout =
    let open Lwt_syntax in
    let* b = Lwt_unix.file_exists layout.filepath in
    if b then load_file files last_actions lru layout.filepath
    else initialize_file files last_actions lru layout

  let read {files; last_actions; lru; closed} layout key =
    let open Lwt_syntax in
    if !closed then
      Lwt.return (Error (Error_monad.TzTrace.make (Closed {action = "read"})))
    else
      let on_file_closed ~on_file_opened =
        let* r = may_load_file files last_actions lru layout.filepath in
        match r with
        | None ->
            let index = layout.index_of key in
            Lwt.return
              ( None,
                Error
                  (Error_monad.TzTrace.make
                     (Missing_stored_kvs_data
                        {filepath = layout.filepath; index})) )
        | Some opened_file_promise ->
            Table.replace files layout.filepath (Opening opened_file_promise) ;
            let* opened_file = opened_file_promise in
            on_file_opened opened_file
      in
      let p = Action.read ~on_file_closed files last_actions layout key in
      Table.replace last_actions layout.filepath (Read p) ;
      let+ file, value = p in
      (match file with
      | None -> (
          match Table.find_opt last_actions layout.filepath with
          | Some (Read p) -> (
              match Lwt.state p with
              | Lwt.Return _ -> Table.remove last_actions layout.filepath
              | _ -> ())
          | _ -> ())
      | Some _ -> ()) ;
      value

  (* Very similar to [read] action except we only look at the bitset
     value avoiding one I/O. *)
  let value_exists {files; last_actions; lru; closed} layout key =
    let open Lwt_syntax in
    if !closed then
      Lwt.return
        (Error (Error_monad.TzTrace.make (Closed {action = "value_exists"})))
    else
      let on_file_closed ~on_file_opened =
        let* r = may_load_file files last_actions lru layout.filepath in
        match r with
        | None -> return (None, Ok false)
        | Some opened_file_promise ->
            Table.replace files layout.filepath (Opening opened_file_promise) ;
            let* opened_file = opened_file_promise in
            on_file_opened opened_file
      in
      let p =
        Action.value_exists ~on_file_closed files last_actions layout key
      in
      Table.replace last_actions layout.filepath (Value_exists p) ;
      let+ file, exists = p in
      (match file with
      | None -> (
          match Table.find_opt last_actions layout.filepath with
          | Some (Read p) -> (
              match Lwt.state p with
              | Lwt.Return _ -> Table.remove last_actions layout.filepath
              | _ -> ())
          | _ -> ())
      | Some _ -> ()) ;
      exists

  (* Very similar to [value_exists] action except we look at the
     [count] counter instead of the bitset. *)
  let count_values {files; last_actions; lru; closed} layout =
    let open Lwt_syntax in
    if !closed then
      Lwt.return
        (Error (Error_monad.TzTrace.make (Closed {action = "count_values"})))
    else
      let on_file_closed ~on_file_opened =
        let* r = may_load_file files last_actions lru layout.filepath in
        match r with
        | None -> return (None, Ok 0)
        | Some opened_file_promise ->
            Table.replace files layout.filepath (Opening opened_file_promise) ;
            let* opened_file = opened_file_promise in
            on_file_opened opened_file
      in
      let p = Action.count_values ~on_file_closed files last_actions layout in
      Table.replace last_actions layout.filepath (Count_values p) ;
      let+ file, count = p in
      (match file with
      | None -> (
          match Table.find_opt last_actions layout.filepath with
          | Some (Count_values p) -> (
              match Lwt.state p with
              | Lwt.Return _ -> Table.remove last_actions layout.filepath
              | _ -> ())
          | _ -> ())
      | Some _ -> ()) ;
      count

  let write ?(override = false) {files; last_actions; lru; closed} layout key
      data =
    let open Lwt_syntax in
    if !closed then
      Lwt.return (Error (Error_monad.TzTrace.make (Closed {action = "write"})))
    else
      let on_file_closed ~on_file_opened =
        let opened_file_promise =
          load_or_initialize_file files last_actions lru layout
        in
        Table.replace files layout.filepath (Opening opened_file_promise) ;
        let* opened_file = opened_file_promise in
        on_file_opened opened_file
      in
      let p =
        Action.write
          ~on_file_closed
          ~override
          files
          last_actions
          layout
          key
          data
      in
      Table.replace last_actions layout.filepath (Write p) ;
      let+ _file, result = p in
      result

  let remove {files; last_actions; lru; closed} layout =
    let open Lwt_syntax in
    if !closed then
      Lwt.return (Error (Error_monad.TzTrace.make (Closed {action = "remove"})))
    else
      let on_file_closed ~on_file_opened:_ = may_remove_file layout.filepath in
      let p =
        Action.remove_file
          ~on_file_closed
          files
          last_actions
          lru
          layout.filepath
      in
      Table.replace last_actions layout.filepath (Remove p) ;
      (match Table.find_opt files layout.filepath with
      | None -> ()
      | Some _ -> Table.replace files layout.filepath (Closing p)) ;
      let* () = p in
      (* See [close_file] for an explanation of the lines below. *)
      (match Table.find_opt last_actions layout.filepath with
      | Some (Close p) | Some (Remove p) -> (
          match Lwt.state p with
          | Lwt.Return _ -> Table.remove last_actions layout.filepath
          | _ -> ())
      | _ -> ()) ;
      return_ok ()
end

let layout ?encoded_value_size ~encoding ~filepath ~eq ~index_of
    ~number_of_keys_per_file () =
  if number_of_keys_per_file > max_number_of_keys_per_file then
    invalid_arg
    @@ Format.sprintf
         "Key_value_store.layout: cannot have more than %d keys per file. \
          Given %d."
         max_number_of_keys_per_file
         number_of_keys_per_file ;
  match encoded_value_size with
  | Some value_size ->
      {filepath; eq; encoding; index_of; value_size; number_of_keys_per_file}
  | None -> (
      match Data_encoding.classify encoding with
      | `Fixed value_size ->
          {
            filepath;
            eq;
            encoding;
            index_of;
            value_size;
            number_of_keys_per_file;
          }
      | `Dynamic | `Variable ->
          invalid_arg
            "Key_value_store.layout: encoding does not have fixed size")

type ('file, 'key, 'value) file_layout =
  root_dir:string -> 'file -> ('key, 'value) layout

let with_lockfile_lock fn f =
  let open Lwt_result_syntax in
  let* fd =
    Lwt.catch
      (fun () ->
        let*! fd =
          Lwt_unix.openfile fn [Unix.O_CLOEXEC; O_CREAT; O_RDWR] 0o644
        in
        Lwt.return_ok fd)
      (function
        | Unix.Unix_error (unix_code, caller, arg) ->
            tzfail
              (Lwt_utils_unix.Io_error {action = `Open; unix_code; caller; arg})
        | exn -> Lwt.reraise exn)
  in
  Lwt.catch
    (fun () ->
      (* Fails if the lockfile is already taken by another process *)
      let*! () = Lwt_unix.lockf fd F_TLOCK 0 in
      f fd)
    (function
      | Unix.Unix_error (unix_code, caller, arg) ->
          let* () =
            Lwt.catch
              (fun () ->
                let*! () = Lwt_unix.close fd in
                return_unit)
              (function
                | Unix.Unix_error (unix_code, caller, arg) ->
                    tzfail
                      (Lwt_utils_unix.Io_error
                         {action = `Close; unix_code; caller; arg})
                | exn -> Lwt.reraise exn)
          in
          tzfail
            (Lwt_utils_unix.Io_error {action = `Lock; unix_code; caller; arg})
      | exn -> Lwt.reraise exn)

let lockfile_unlock fd =
  let open Lwt_result_syntax in
  let* () =
    Lwt.catch
      (fun () ->
        let*! () = Lwt_unix.lockf fd Unix.F_ULOCK 0 in
        return_unit)
      (function
        | Unix.Unix_error (Unix.EBADF, _, _) ->
            let*! () = Events.(emit warn_non_opened_file_descriptor ()) in
            return_unit
        | Unix.Unix_error (unix_code, caller, arg) ->
            tzfail
              (Lwt_utils_unix.Io_error {action = `Lock; unix_code; caller; arg})
        | exn -> Lwt.reraise exn)
  in
  Lwt.catch
    (fun () ->
      let*! () = Lwt_unix.close fd in
      return_unit)
    (function
      | Unix.Unix_error (Unix.EBADF, _, _) ->
          let*! () = Events.(emit warn_non_opened_file_descriptor ()) in
          return_unit
      | Unix.Unix_error (unix_code, caller, arg) ->
          tzfail
            (Lwt_utils_unix.Io_error {action = `Close; unix_code; caller; arg})
      | exn -> Lwt.reraise exn)

module Read = struct
  (* Main data-structure of the store.

     Each physical file may have a different layout.
  *)
  type ('file, 'key, 'value) directory = {
    files : 'value Files.t;
    root_dir : string;
    lockfile : Lwt_unix.file_descr;
  }

  (* Archive-based storage using zip files.

     The archive stores virtual files as zip entries with the same binary
     format as Directory mode: a 4096-byte bitset prefix followed by
     fixed-size value slots.

     Entry naming: each virtual file is stored as an entry with its
     filename (e.g., "12345_3" for slot level 12345, index 3).

     We use DEFLATE compression since slots are often empty/zero-padded
     and compress very well. Level 1 provides fast compression with
     good ratios for sparse data.
  *)
  type ('file, 'key, 'value) archive = {
    archive_path : string;
    mutable zip_in : Zip.in_file option;
    mutable lockfile : Lwt_unix.file_descr option;
  }

  type[@warning "-37"] ('file, 'key, 'value) t =
    | Directory of ('file, 'key, 'value) directory
    | Archive of ('file, 'key, 'value) archive

  (* Helper functions for archive operations *)

  (* Extract the entry name from a layout's filepath.
     The layout filepath looks like "/root/12345_3" - we want just "12345_3" *)
  let entry_name_of_layout layout = Filename.basename layout.filepath

  (* Check if a key exists in the given bytes (which represents the entry content).
     Returns `Found, `Not_found, or `Corrupted.
     The bitset is in the first file_prefix_bitset_size bytes. *)
  let archive_key_exists (entry_bytes : bytes) index =
    if
      index < 0
      || index >= file_prefix_bitset_size
      || index >= Bytes.length entry_bytes
    then `Not_found
    else
      let bit = Bytes.get entry_bytes index in
      if bit = '\000' then `Not_found
      else if bit = '\001' then `Found
      else `Corrupted

  (* Count the number of set bits in the bitset portion of entry bytes *)
  let archive_count_values (entry_bytes : bytes) =
    let count = ref 0 in
    for i = 0 to min (Bytes.length entry_bytes) file_prefix_bitset_size - 1 do
      if Bytes.get entry_bytes i = '\001' then incr count
    done ;
    !count

  (* Read a value from archive entry bytes at the given position *)
  let archive_read_value_from entry_bytes layout key =
    (* Reuse the existing read_value_from which supports `Bytes *)
    Files.read_value_from (`Bytes entry_bytes) layout key

  (* Archive read operation - synchronous, called via Lwt_preemptive.detach *)
  let archive_read zf layout key =
    let entry_name = entry_name_of_layout layout in
    let index = layout.index_of key in
    try
      let entry = Zip.find_entry zf entry_name in
      let content = Zip.read_entry zf entry in
      let entry_bytes = Bytes.of_string content in
      match archive_key_exists entry_bytes index with
      | `Not_found ->
          Error
            (TzTrace.make
               (Missing_stored_kvs_data {filepath = entry_name; index}))
      | `Corrupted ->
          Error
            (TzTrace.make
               (Corrupted_data {action = "read"; filepath = entry_name; index}))
      | `Found -> archive_read_value_from entry_bytes layout key
    with Not_found ->
      Error
        (TzTrace.make (Missing_stored_kvs_data {filepath = entry_name; index}))

  (* Archive value_exists operation - synchronous *)
  let archive_value_exists zf layout key =
    let entry_name = entry_name_of_layout layout in
    let index = layout.index_of key in
    try
      let entry = Zip.find_entry zf entry_name in
      let content = Zip.read_entry zf entry in
      let entry_bytes = Bytes.of_string content in
      match archive_key_exists entry_bytes index with
      | `Found -> Ok true
      | `Not_found -> Ok false
      | `Corrupted ->
          Error
            (TzTrace.make
               (Corrupted_data
                  {action = "value_exists"; filepath = entry_name; index}))
    with Not_found -> Ok false

  (* Archive count_values operation - synchronous *)
  let archive_count zf layout =
    let entry_name = entry_name_of_layout layout in
    try
      let entry = Zip.find_entry zf entry_name in
      let content = Zip.read_entry zf entry in
      let entry_bytes = Bytes.of_string content in
      Ok (archive_count_values entry_bytes)
    with Not_found -> Ok 0

  let read_value : type file key value.
      (file, key, value) t ->
      (file, key, value) file_layout ->
      file ->
      key ->
      value tzresult Lwt.t =
   fun t file_layout file key ->
    match t with
    | Directory {files; root_dir; _} ->
        let layout = file_layout ~root_dir file in
        Files.read files layout key
    | Archive {zip_in; archive_path; _} -> (
        let open Lwt_result_syntax in
        match zip_in with
        | None -> failwith "Key_value_store.read_value: archive is closed"
        | Some zf ->
            let layout = file_layout ~root_dir:archive_path file in
            let*! result =
              Lwt_preemptive.detach (fun () -> archive_read zf layout key) ()
            in
            Lwt.return result)

  let value_exists : type file key value.
      (file, key, value) t ->
      (file, key, value) file_layout ->
      file ->
      key ->
      bool tzresult Lwt.t =
   fun t file_layout file key ->
    match t with
    | Directory {files; root_dir; _} ->
        let layout = file_layout ~root_dir file in
        Files.value_exists files layout key
    | Archive {zip_in; archive_path; _} -> (
        let open Lwt_result_syntax in
        match zip_in with
        | None -> failwith "Key_value_store.value_exists: archive is closed"
        | Some zf ->
            let layout = file_layout ~root_dir:archive_path file in
            let*! result =
              Lwt_preemptive.detach
                (fun () -> archive_value_exists zf layout key)
                ()
            in
            Lwt.return result)

  let count_values : type file key value.
      (file, key, value) t ->
      (file, key, value) file_layout ->
      file ->
      int tzresult Lwt.t =
   fun t file_layout file ->
    match t with
    | Directory {files; root_dir; _} ->
        let layout = file_layout ~root_dir file in
        Files.count_values files layout
    | Archive {zip_in; archive_path; _} -> (
        let open Lwt_result_syntax in
        match zip_in with
        | None -> failwith "Key_value_store.count_values: archive is closed"
        | Some zf ->
            let layout = file_layout ~root_dir:archive_path file in
            let*! result =
              Lwt_preemptive.detach (fun () -> archive_count zf layout) ()
            in
            Lwt.return result)

  let read_values t file_layout seq =
    let open Lwt_syntax in
    Seq_s.of_seq seq
    |> Seq_s.S.map (fun (file, key) ->
           let* maybe_value = read_value t file_layout file key in
           return (file, key, maybe_value))

  let read_values_from_bytes file_layout bytes seq =
    let open Lwt_syntax in
    (* Fake root dir for [file_layout] in this case. We don't have a valid
       root_dir for data in memory. *)
    let root_dir = "memory://dal_shard" in
    Seq_s.of_seq seq
    |> Seq_s.S.map (fun (file, key) ->
           let layout = file_layout ~root_dir file in
           let maybe_value = Files.read_value_from (`Bytes bytes) layout key in
           return (file, key, maybe_value))

  let values_exist t file_layout seq =
    let open Lwt_syntax in
    Seq_s.of_seq seq
    |> Seq_s.S.map (fun (file, key) ->
           let* maybe_value = value_exists t file_layout file key in
           return (file, key, maybe_value))

  let init ?lockfile ~lru_size root_dir =
    let lockfile =
      match lockfile with
      | Some f -> f
      | None ->
          Filename.temp_file ((Unix.getpid () |> string_of_int) ^ ".") ".lock"
    in
    with_lockfile_lock lockfile @@ fun fd ->
    Lwt.return_ok
      (Directory {files = Files.init ~lru_size; root_dir; lockfile = fd})

  let init_archive ?lockfile archive_path =
    let open Lwt_result_syntax in
    (* Create lock file path based on archive path if not provided *)
    let lockfile_path =
      match lockfile with Some f -> f | None -> archive_path ^ ".lock"
    in
    (* Check that archive file exists *)
    let*! exists = Lwt_unix.file_exists archive_path in
    if not exists then
      failwith
        "Key_value_store.Read.init_archive: archive does not exist: %s"
        archive_path
    else
      with_lockfile_lock lockfile_path @@ fun fd ->
      (* Open the zip file for reading *)
      let*! zip_in = Lwt_preemptive.detach Zip.open_in archive_path in
      return (Archive {archive_path; zip_in = Some zip_in; lockfile = Some fd})

  let close t =
    let open Lwt_result_syntax in
    match t with
    | Directory {files; lockfile; _} ->
        let*! () = Files.close files in
        lockfile_unlock lockfile
    | Archive {zip_in; lockfile; _} -> (
        let*! () =
          match zip_in with
          | Some zf -> Lwt_preemptive.detach Zip.close_in zf
          | None -> Lwt.return_unit
        in
        match lockfile with
        | Some fd -> lockfile_unlock fd
        | None -> return_unit)
end

include Read

let init ~lru_size ~root_dir =
  let open Lwt_result_syntax in
  let*! () =
    if not (Sys.file_exists root_dir) then Lwt_utils_unix.create_dir root_dir
    else Lwt.return_unit
  in
  let lockfile = Filename.concat root_dir ".lock" in
  init ~lockfile ~lru_size root_dir

let init_archive ?lockfile archive_path =
  let open Lwt_result_syntax in
  (* Create lock file path based on archive path if not provided *)
  let lockfile_path =
    match lockfile with Some f -> f | None -> archive_path ^ ".lock"
  in
  (* Create the archive if it doesn't exist *)
  let*! exists = Lwt_unix.file_exists archive_path in
  let*! () =
    if not exists then
      (* Create an empty zip archive *)
      Lwt_preemptive.detach
        (fun () ->
          let zip_out = Zip.open_out archive_path in
          Zip.close_out zip_out)
        ()
    else Lwt.return_unit
  in
  with_lockfile_lock lockfile_path @@ fun fd ->
  (* Open the zip file for reading *)
  let*! zip_in = Lwt_preemptive.detach Zip.open_in archive_path in
  return (Archive {archive_path; zip_in = Some zip_in; lockfile = Some fd})

let root_dir t =
  match t with
  | Directory {root_dir; _} -> root_dir
  | Archive {archive_path; _} -> archive_path

(* Archive write operation - synchronous, called via Lwt_preemptive.detach.
   This function reads the existing entry (if any), modifies it, and writes it back. *)
let archive_write ~archive_path ~entry_name ~index ~override ~value_bytes
    ~layout =
  try
    (* First, read existing entry content if any *)
    let entry_content =
      try
        let zip_in_tmp = Zip.open_in archive_path in
        let content =
          try
            let entry = Zip.find_entry zip_in_tmp entry_name in
            Some (Zip.read_entry zip_in_tmp entry)
          with Not_found -> None
        in
        Zip.close_in zip_in_tmp ;
        content
      with _ -> None
    in
    (* Now open for update and write *)
    let zip_out = Zip.open_update archive_path in
    (* Calculate required size *)
    let required_size =
      file_prefix_bitset_size
      + (layout.number_of_keys_per_file * layout.value_size)
    in
    (* Create or modify the entry bytes, ensuring correct size *)
    let entry_bytes =
      match entry_content with
      | Some content ->
          let existing = Bytes.of_string content in
          let existing_len = Bytes.length existing in
          if existing_len >= required_size then existing
          else
            (* Existing entry is too small, expand it *)
            let new_bytes = Bytes.make required_size '\000' in
            Bytes.blit existing 0 new_bytes 0 existing_len ;
            new_bytes
      | None ->
          (* Create new entry with bitset prefix + space for values *)
          Bytes.make required_size '\000'
    in
    (* Check if key already exists and handle override *)
    let key_status = Read.archive_key_exists entry_bytes index in
    match (key_status, override) with
    | `Found, false ->
        (* Already exists and no override - close and return Ok *)
        Zip.close_out zip_out ;
        Ok ()
    | `Corrupted, false ->
        Zip.close_out zip_out ;
        Error
          (TzTrace.make
             (Corrupted_data {action = "write"; filepath = entry_name; index}))
    | `Corrupted, true | `Found, true | `Not_found, _ ->
        (* Write the value *)
        let pos = file_prefix_bitset_size + (index * layout.value_size) in
        Bytes.blit value_bytes 0 entry_bytes pos layout.value_size ;
        (* Set the bitset flag *)
        Bytes.set entry_bytes index '\001' ;
        (* Add the entry with DEFLATE compression (level 6 = balanced speed and compression) *)
        Zip.add_entry ~level:6 (Bytes.to_string entry_bytes) zip_out entry_name ;
        Zip.close_out zip_out ;
        Ok ()
  with
  | Zip.Error (_, _, _) ->
      Error (TzTrace.make (Encoding_failed {filepath = entry_name; index}))
  | _ -> Error (TzTrace.make (Encoding_failed {filepath = entry_name; index}))

(* Close the archive read handle, perform a write, and reopen the handle. *)
let archive_write_with_handle_management archive layout ~index value_bytes
    ~override =
  let open Lwt_syntax in
  let archive_path = archive.archive_path in
  let entry_name = Read.entry_name_of_layout layout in
  (* Close the read handle if open *)
  let* () =
    match archive.zip_in with
    | Some zf ->
        archive.zip_in <- None ;
        Lwt_preemptive.detach Zip.close_in zf
    | None -> Lwt.return_unit
  in
  (* Perform the write operation *)
  let* result =
    Lwt_preemptive.detach
      (fun () ->
        archive_write
          ~archive_path
          ~entry_name
          ~index
          ~override
          ~value_bytes
          ~layout)
      ()
  in
  (* Reopen the read handle *)
  let* () =
    try
      let* zip_in = Lwt_preemptive.detach Zip.open_in archive_path in
      archive.zip_in <- Some zip_in ;
      Lwt.return_unit
    with _ -> Lwt.return_unit
  in
  Lwt.return result

let write_value : type file key value.
    ?override:bool ->
    (file, key, value) t ->
    (file, key, value) file_layout ->
    file ->
    key ->
    value ->
    unit tzresult Lwt.t =
 fun ?override t file_layout file key value ->
  match t with
  | Directory {files; root_dir; _} ->
      let layout = file_layout ~root_dir file in
      Files.write ?override files layout key value
  | Archive archive -> (
      let open Lwt_result_syntax in
      let archive_path = archive.archive_path in
      let layout = file_layout ~root_dir:archive_path file in
      let entry_name = Read.entry_name_of_layout layout in
      let index = layout.index_of key in
      let override = Option.value ~default:false override in
      (* Encode the value to bytes *)
      let value_bytes =
        catch_f
          (fun () -> Data_encoding.Binary.to_bytes_exn layout.encoding value)
          (fun _ -> Encoding_failed {filepath = entry_name; index})
      in
      match value_bytes with
      | Error err -> Lwt.return (Error err)
      | Ok value_bytes ->
          let encoded_size = Bytes.length value_bytes in
          if encoded_size <> layout.value_size then
            tzfail
              (Wrong_encoded_value_size
                 {
                   file = entry_name;
                   index;
                   expected = layout.value_size;
                   got = encoded_size;
                 })
          else
            let*! result =
              archive_write_with_handle_management
                archive
                layout
                ~index
                value_bytes
                ~override
            in
            Lwt.return result)

let write_values ?override t file_layout seq =
  Seq.ES.iter
    (fun (file, key, value) ->
      write_value ?override t file_layout file key value)
    seq

let remove_file t file_layout file =
  match t with
  | Directory {files; root_dir; _} ->
      let layout = file_layout ~root_dir file in
      Files.remove files layout
  | Archive {archive_path; _} ->
      (* camlzip does not support removing entries from archives.
         Implementing this would require rewriting the entire archive.
         For now, we return an error. If needed, this could be implemented
         by creating a new archive without the specified entry. *)
      let layout = file_layout ~root_dir:archive_path file in
      let entry_name = Read.entry_name_of_layout layout in
      failwith
        "Key_value_store.remove_file: removing entries from archives is not \
         supported. Entry: %s"
        entry_name

module View = struct
  let opened_files t =
    match t with
    | Directory {files; _} -> Files.View.opened_files files
    | Archive {zip_in; _} ->
        (* For archives, we have at most 1 file handle open *)
        if Option.is_some zip_in then 1 else 0

  let ongoing_actions t =
    match t with
    | Directory {files; _} -> Files.View.ongoing_actions files
    | Archive _ ->
        (* Archives don't track ongoing actions the same way *)
        0
end

module Internal_for_tests = struct
  let init ?(lockfile_prefix = "internal_for_tests") ~lru_size ~root_dir () =
    let open Lwt_result_syntax in
    let*! () =
      if not (Sys.file_exists root_dir) then Lwt_utils_unix.create_dir root_dir
      else Lwt.return_unit
    in
    with_lockfile_lock (Format.sprintf "%s/.%s.lock" root_dir lockfile_prefix)
    @@ fun fd ->
    return (Directory {files = Files.init ~lru_size; root_dir; lockfile = fd})
end
