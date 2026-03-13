(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_tar
   Invocation:   dune exec src/lib_tar/test/main.exe -- --file test_tar_large_file.ml
   Subject:      Regression test for get_raw partial-read bug with large files.
                 Not part of CI (tagged ci_disabled) — requires ~3 GiB of address
                 space and proves that a single Lwt_unix.read cannot read 3 GiB in
                 one call (Linux caps read(2) at ~2 GiB via MAX_RW_COUNT).
*)

(* 3 GiB.  On Linux a single read(2) call is capped at INT_MAX & PAGE_MASK
   (~2 GiB), so this is the smallest round size that reliably forces a short
   read regardless of I/O scheduling. *)
let file_size_gib = 3

let file_size_bytes = file_size_gib * 1024 * 1024 * 1024

let file_size = Int64.of_int file_size_bytes

let with_temp_tar f =
  let path = Filename.temp_file "test_tar_large_file" ".tar" in
  Fun.protect
    ~finally:(fun () -> try Unix.unlink path with _ -> ())
    (fun () -> f path)

(* Create a tar archive containing one sparse entry of [file_size] bytes.
   We seek to (file_size - 1) past the current write position and write a
   single null byte, so the OS punches a hole in the tar file rather than
   allocating 3 GiB of disk blocks. *)
let create_sparse_tar tar_path =
  let open Lwt.Syntax in
  let* tar_out = Octez_tar_helpers.open_out ~file:tar_path in
  let* () =
    Octez_tar_helpers.add_raw_and_finalize
      tar_out
      ~filename:"large_file"
      ~f:(fun fd ->
        let open Lwt.Syntax in
        let* _ =
          Lwt_unix.LargeFile.lseek fd (Int64.sub file_size 1L) SEEK_CUR
        in
        let* _ = Lwt_unix.write fd (Bytes.make 1 '\000') 0 1 in
        Lwt.return_unit)
  in
  Octez_tar_helpers.close_out tar_out

let test_large_file_partial_read () =
  let open Lwt.Syntax in
  with_temp_tar (fun tar_path ->
      let* () = create_sparse_tar tar_path in
      let* tar_in = Octez_tar_helpers.open_in ~file:tar_path in
      let* file_opt =
        Octez_tar_helpers.find_file tar_in ~filename:"large_file"
      in
      let file =
        match file_opt with
        | None -> Test.fail "large_file not found in tar archive"
        | Some f -> f
      in
      (* Step 1: prove a single Lwt_unix.read cannot read the whole file.
         We bypass the public API and use the raw fd + offset directly. *)
      let fd = Octez_tar_helpers.get_raw_input_fd tar_in in
      let data_ofs = Octez_tar_helpers.get_raw_file_ofs file in
      let* _ = Lwt_unix.LargeFile.lseek fd data_ofs SEEK_SET in
      let single_buf = Bytes.create file_size_bytes in
      let* n = Lwt_unix.read fd single_buf 0 file_size_bytes in
      if n >= file_size_bytes then
        Test.fail
          "expected a single Lwt_unix.read to return fewer than %d bytes (got \
           %d) — the file may need to be larger than %d GiB on this platform"
          file_size_bytes
          n
          file_size_gib ;
      (* Step 2: prove load_file (which uses the read loop) returns all bytes. *)
      let* content = Octez_tar_helpers.load_file tar_in file in
      let* () = Octez_tar_helpers.close_in tar_in in
      let content_len = String.length content in
      if content_len <> file_size_bytes then
        Test.fail
          "load_file returned %d bytes, expected %d"
          content_len
          file_size_bytes ;
      Lwt.return_unit)

let () =
  Tezt_core.Test.register
    ~__FILE__
    ~title:"tar 3 GiB sparse file: single read short, loop read complete"
    ~tags:["tar"; "large_file"; "ci_disabled"]
  @@ fun () -> test_large_file_partial_read ()
