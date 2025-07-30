type arch = Amd64 | Arm64

let arch_to_string = function Amd64 -> "x86_64" | Arm64 -> "arm64"

let arch_to_string_alt = function Amd64 -> "amd64" | Arm64 -> "arm64"

let dynamic_tag_var = Gitlab_ci.Var.make "TAGS"

type tag =
  | Gcp
  | Gcp_arm64
  | Gcp_dev
  | Gcp_dev_arm64
  | Gcp_not_interruptible
  | Gcp_not_interruptible_dev
  | Gcp_tezt
  | Gcp_tezt_dev
  | Gcp_high_cpu
  | Gcp_high_cpu_dev
  | Gcp_very_high_cpu
  | Gcp_very_high_cpu_dev
  | Gcp_very_high_cpu_ramfs
  | Gcp_very_high_cpu_ramfs_dev
  | Aws_specific
  | Dynamic

let string_of_tag = function
  | Gcp -> "gcp"
  | Gcp_arm64 -> "gcp_arm64"
  | Gcp_dev -> "gcp_dev"
  | Gcp_dev_arm64 -> "gcp_dev_arm64"
  | Gcp_not_interruptible -> "gcp_not_interruptible"
  | Gcp_not_interruptible_dev -> "gcp_not_interruptible_dev"
  | Gcp_tezt -> "gcp_tezt"
  | Gcp_tezt_dev -> "gcp_tezt_dev"
  | Gcp_high_cpu -> "gcp_high_cpu"
  | Gcp_high_cpu_dev -> "gcp_high_cpu_dev"
  | Gcp_very_high_cpu -> "gcp_very_high_cpu"
  | Gcp_very_high_cpu_dev -> "gcp_very_high_cpu_dev"
  | Gcp_very_high_cpu_ramfs -> "gcp_very_high_cpu_ramfs"
  | Gcp_very_high_cpu_ramfs_dev -> "gcp_very_high_cpu_ramfs_dev"
  | Aws_specific -> "aws_specific"
  | Dynamic -> Gitlab_ci.Var.encode dynamic_tag_var

(** The architecture of the runner associated to a tag . *)
let arch_of_tag = function
  | Gcp_arm64 | Gcp_dev_arm64 -> Some Arm64
  | Gcp | Gcp_dev | Gcp_not_interruptible | Gcp_not_interruptible_dev | Gcp_tezt
  | Gcp_tezt_dev | Gcp_high_cpu | Gcp_high_cpu_dev | Gcp_very_high_cpu
  | Gcp_very_high_cpu_dev | Gcp_very_high_cpu_ramfs
  | Gcp_very_high_cpu_ramfs_dev | Aws_specific ->
      Some Amd64
  | Dynamic -> None

(** The list of available CPU profiling tags for runners. *)
type cpu =
  | Normal  (** Target default Gitlab runner pool. *)
  | High  (** Target GCP high runner pool. *)
  | Very_high  (** Target GCP very high runner pool. *)

(** The list of storage profiling tags for runners. *)
type storage =
  | Network  (** Target default storage runner pool. *)
  | Ramfs  (** Target ramfs storage runner pool. *)
