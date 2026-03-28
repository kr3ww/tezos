(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Api = Octez_riscv_nds_disk_api.Octez_riscv_durable_storage_on_disk_api

type error += Invalid_argument of Api.invalid_argument_error

let invalid_argument_error_encoding =
  let open Data_encoding in
  string_enum
    [
      ("key_not_found", Api.Key_not_found);
      ("key_too_long", Api.Key_too_long);
      ("offset_too_large", Api.Offset_too_large);
      ("database_index_out_of_bounds", Api.Database_index_out_of_bounds);
      ("registry_resize_too_large", Api.Registry_resize_too_large);
    ]

let pp_invalid_argument_error fmt = function
  | Api.Key_not_found -> Format.pp_print_string fmt "key not found"
  | Api.Key_too_long -> Format.pp_print_string fmt "key too long"
  | Api.Offset_too_large -> Format.pp_print_string fmt "offset too large"
  | Api.Database_index_out_of_bounds ->
      Format.pp_print_string fmt "database index out of bounds"
  | Api.Registry_resize_too_large ->
      Format.pp_print_string fmt "registry resize too large"

let () =
  register_error_kind
    `Permanent
    ~id:"riscv_nds_disk.invalid_argument"
    ~title:"Invalid argument for on-disk durable storage"
    ~description:
      "An invalid argument was provided to the on-disk durable storage."
    ~pp:(fun ppf err ->
      Format.fprintf
        ppf
        "Invalid argument for on-disk durable storage: %a"
        pp_invalid_argument_error
        err)
    Data_encoding.(obj1 (req "error" invalid_argument_error_encoding))
    (function Invalid_argument e -> Some e | _ -> None)
    (fun e -> Invalid_argument e)
