(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type t = {
  tmp_dir : string;
  image_path : string;
  loop_device : string;
  dm_name : string;
  dm_device : string;
  sectors : string;
  healthy_table : string;
  mount_dir : string;
}

let ( // ) = Filename.concat

let ensure_root () =
  if Unix.geteuid () <> 0 then
    Test.fail
      "The dmsetup-based fault resiliency helper requires root privileges. \
       Please re-run the test with the required permissions."

let check_command_available cmd =
  Lwt.catch
    (fun () ->
      Process.run "sh" ["-c"; Format.sprintf "command -v %s >/dev/null" cmd])
    (fun _ -> Test.fail "%s is required to run the dmsetup-based helper." cmd)

let unique_dm_name =
  let counter = ref 0 in
  fun () ->
    incr counter ;
    Format.asprintf "tezt-fault-%d-%d" (Unix.getpid ()) !counter

let run cmd args = Process.run cmd args

let run_and_read_stdout cmd args = Process.run_and_read_stdout cmd args

let check_prerequisites () =
  ensure_root () ;
  Lwt_list.iter_s
    check_command_available
    ["dmsetup"; "losetup"; "mkfs.ext4"; "mount"; "umount"; "blockdev"; "truncate"]

let setup ?(size_mb = 1024) () =
  let* () = check_prerequisites () in
  let tmp_dir = Temp.dir "dmsetup_fault" in
  let image_path = tmp_dir // "loop.img" in
  let mount_dir = tmp_dir // "mnt" in
  let dm_name = unique_dm_name () in
  let* () = run "mkdir" ["-p"; mount_dir] in
  let* () =
    run "truncate"
      ["-s"; Format.asprintf "%dM" size_mb; image_path]
  in
  let* loop_device =
    run_and_read_stdout "losetup" ["--find"; "--show"; image_path]
  in
  let loop_device = String.trim loop_device in
  let* sectors =
    run_and_read_stdout "blockdev" ["--getsz"; loop_device]
  in
  let sectors = String.trim sectors in
  let healthy_table =
    Format.asprintf "0 %s linear %s 0" sectors loop_device
  in
  let* () = run "dmsetup" ["create"; dm_name; "--table"; healthy_table] in
  let dm_device = Filename.concat "/dev/mapper" dm_name in
  let cleanup_on_error () =
    let* () =
      Lwt.catch
        (fun () -> run "dmsetup" ["remove"; "--force"; dm_name])
        (fun _ -> Lwt.return_unit)
    in
    let* () =
      Lwt.catch
        (fun () -> run "losetup" ["-d"; loop_device])
        (fun _ -> Lwt.return_unit)
    in
    Lwt.return_unit
  in
  Lwt.catch
    (fun () ->
      let* () = run "mkfs.ext4" ["-F"; dm_device] in
      let* () = run "mount" [dm_device; mount_dir] in
      Lwt.return
        {
          tmp_dir;
          image_path;
          loop_device;
          dm_name;
          dm_device;
          sectors;
          healthy_table;
          mount_dir;
        })
    (fun exn ->
      let* () = cleanup_on_error () in
      Lwt.fail exn)

let teardown t =
  let* () =
    Lwt.catch
      (fun () -> run "umount" [t.mount_dir])
      (fun exn ->
        Log.warn "Failed to umount %s: %s" t.mount_dir (Printexc.to_string exn) ;
        Lwt.return_unit)
  in
  let* () =
    Lwt.catch
      (fun () -> run "dmsetup" ["remove"; "--force"; t.dm_name])
      (fun exn ->
        Log.warn "Failed to remove mapper %s: %s" t.dm_name
          (Printexc.to_string exn) ;
        Lwt.return_unit)
  in
  let* () =
    Lwt.catch
      (fun () -> run "losetup" ["-d"; t.loop_device])
      (fun exn ->
        Log.warn "Failed to detach loop device %s: %s" t.loop_device
          (Printexc.to_string exn) ;
        Lwt.return_unit)
  in
  let* () =
    Lwt.catch
      (fun () -> run "rm" ["-rf"; t.tmp_dir])
      (fun exn ->
        Log.warn "Failed to clean temporary directory %s: %s" t.tmp_dir
          (Printexc.to_string exn) ;
        Lwt.return_unit)
  in
  Lwt.return_unit

let drop_writes t =
  let error_table = Format.asprintf "0 %s error" t.sectors in
  let* () = run "dmsetup" ["suspend"; t.dm_name] in
  let* () = run "dmsetup" ["load"; t.dm_name; "--table"; error_table] in
  run "dmsetup" ["resume"; t.dm_name]

let pass_writes t =
  let* () = run "dmsetup" ["suspend"; t.dm_name] in
  let* () = run "dmsetup" ["load"; t.dm_name; "--table"; t.healthy_table] in
  run "dmsetup" ["resume"; t.dm_name]

let device_path t = t.dm_device

let mount_dir t = t.mount_dir
