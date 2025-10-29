open Import

module Make (Io : Io_intf.S) = struct
  module Errs = Io_errors.Make (Io)
  module Sparse = Sparse_file.Make (Io)

  let chunk_bytes = 1 lsl 20

  let parse_env_bytes name default =
    match Sys.getenv_opt name with
    | None -> default
    | Some s -> (
        match int_of_string_opt s with
        | Some n when n >= 0 -> n
        | _ ->
            [%log.warn "Ignoring invalid %s=%s, using %d" name s default] ;
            default)

  let sync_limit = lazy (parse_env_bytes "IRMIN_WARM_PREFIX_SYNC_BYTES" (32 lsl 20))
  let copy_limit =
    lazy (parse_env_bytes "IRMIN_WARM_PREFIX_COPY_BYTES" (128 lsl 20))

  let sync_limit () = Lazy.force sync_limit
  let copy_limit () = Lazy.force copy_limit

  let warm_prefix_into_cache ?limit_bytes prefix =
    let buffer = Bytes.create chunk_bytes in
    let total = ref 0 in
    let aborted = ref false in
    let timer = Mtime_clock.counter () in
    let warm_range ~off ~len =
      let rec loop off remaining =
        if remaining > 0 && not !aborted then
          let remaining_limit =
            match limit_bytes with
            | None -> remaining
            | Some limit ->
                let remaining_limit = limit - !total in
                if remaining_limit <= 0 then (
                  aborted := true ;
                  0)
                else min remaining remaining_limit
          in
          let to_read = min remaining_limit chunk_bytes in
          match
            Errs.catch (fun () ->
                Sparse.read_range_exn prefix ~off ~min_len:to_read ~max_len:to_read buffer)
          with
          | Ok read when read > 0 ->
              total := !total + read ;
              (match limit_bytes with
              | Some limit when !total >= limit -> aborted := true
              | _ -> ());
              loop Int63.Syntax.(off + Int63.of_int read) (remaining - read)
          | Ok _ -> ()
          | Error err ->
              aborted := true ;
              [%log.warn
                "Aborting context prefix cache warm-up at offset %a: %a"
                Int63.pp off (Irmin.Type.pp Errs.t) err]
      in
      loop off len
    in
    let iteration =
      Sparse.iter prefix (fun ~off ~len ->
          if not !aborted then warm_range ~off ~len)
    in
    let duration = Mtime_clock.count timer |> Mtime.span_to_us in
    match (iteration, !aborted) with
    | Ok (), false ->
        [%log.debug
          "Context prefix cache warmed (%d bytes) in %.0fus" !total duration]
    | Ok (), true ->
        [%log.debug
          "Context prefix cache partially warmed (%d bytes) in %.0fus" !total duration]
    | Error err, _ ->
        [%log.warn
          "Failed to iterate over context prefix while warming cache: %a"
            (Irmin.Type.pp Errs.t) err]

  let warm_sync_existing prefix =
    let limit = sync_limit () in
    if limit > 0 then warm_prefix_into_cache ~limit_bytes:limit prefix

  let warm_async_existing prefix =
    let warm () =
      try warm_prefix_into_cache prefix
      with exn ->
        [%log.warn "Context prefix warm-up crashed with %a" Fmt.exn exn]
    in
    ignore (Thread.create warm ())

  let with_prefix_ro ~mapping ~data ~mapping_size f =
    match Sparse.open_ro ~mapping_size ~mapping ~data with
    | Ok prefix ->
        Fun.protect
          ~finally:(fun () ->
            Sparse.close prefix |> Errs.log_if_error "GC: close warm prefix reader")
          (fun () -> f prefix)
    | Error err ->
        [%log.warn
          "GC: failed to open new prefix for warm-up: %a"
            (Irmin.Type.pp Errs.t) err]

  let warm_paths_sync ?limit_bytes ~mapping ~data ~mapping_size () =
    let limit =
      match limit_bytes with
      | Some l -> l
      | None -> sync_limit ()
    in
    if limit > 0 then
      with_prefix_ro ~mapping ~data ~mapping_size (fun prefix ->
          warm_prefix_into_cache ~limit_bytes:limit prefix)

  let warm_paths_async ?limit_bytes ~mapping ~data ~mapping_size () =
    let limit_default = copy_limit () in
    let limit =
      match limit_bytes with
      | Some l -> l
      | None -> limit_default
    in
    if limit > 0 then
      ignore
        (Thread.create
           (fun () ->
             with_prefix_ro ~mapping ~data ~mapping_size (fun prefix ->
                 warm_prefix_into_cache ~limit_bytes:limit prefix))
           ())

  let warm_copy_async ~mapping ~data ~mapping_size () =
    warm_paths_async ~mapping ~data ~mapping_size ()
end
