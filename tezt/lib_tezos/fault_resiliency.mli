(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Handle disk fault injection leveraging dmsetup's [flakey] target. *)
type t

(** [check_prerequisites ()] fails the test if the helper is not executed as root
    or if required system binaries are missing. *)
val check_prerequisites : unit -> unit Lwt.t

(** [setup ?size_mb ()] prepares a loop-backed dmsetup device ready to host a
    Tezos node data directory.

    The helper requires root privileges and the availability of the
    [dmsetup], [losetup], [mkfs.ext4], [mount], [umount], [blockdev], and
    [truncate] utilities. The mount point returned by {!mount_dir} is empty
    and can be passed as the node [~data_dir].

    @param size_mb total size of the loop-backed image in megabytes (default:
    [1024MB]) *)
val setup : ?size_mb:int -> unit -> t Lwt.t

(** [teardown t] unmounts the filesystem, removes the mapper and loop devices,
    and deletes the temporary files. The function best-effort cleans up the
    resources even if some commands fail. *)
val teardown : t -> unit Lwt.t

(** [drop_writes t] toggles the dmsetup device so that further writes fail. *)
val drop_writes : t -> unit Lwt.t

(** [pass_writes t] restores write access after {!drop_writes}. *)
val pass_writes : t -> unit Lwt.t

(** [device_path t] returns the [/dev/mapper] path exposed by dmsetup. *)
val device_path : t -> string

(** [mount_dir t] returns the mount point directory. *)
val mount_dir : t -> string
