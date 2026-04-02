(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2022 TriliTech <contact@trili.tech>              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

exception Bad_input

type t =
  | Store_key_too_large
  | Store_invalid_key
  | Store_not_a_value
  | Store_invalid_access
  | Store_value_size_exceeded
  | Memory_invalid_access
  | Input_output_too_large
  | Generic_invalid_access
  | Store_readonly_value
  | Store_not_a_node
  | Full_outbox
  | Store_invalid_subkey_index
  | Store_value_already_exists
  | Nds_database_not_found
  | Nds_key_not_found
  | Nds_key_too_long
  | Nds_offset_too_large
  | Nds_resize_too_large
  | Nds_unavailable
  | Nds_output_buffer_too_small

let code = function
  | Store_key_too_large -> -1l
  | Store_invalid_key -> -2l
  | Store_not_a_value -> -3l
  | Store_invalid_access -> -4l
  | Store_value_size_exceeded -> -5l
  | Memory_invalid_access -> -6l
  | Input_output_too_large -> -7l
  | Generic_invalid_access -> -8l
  | Store_readonly_value -> -9l
  | Store_not_a_node -> -10l
  | Full_outbox -> -11l
  | Store_invalid_subkey_index -> -12l
  | Store_value_already_exists -> -13l
  | Nds_database_not_found -> -14l
  | Nds_key_not_found -> -15l
  | Nds_key_too_long -> -16l
  | Nds_offset_too_large -> -17l
  | Nds_resize_too_large -> -18l
  | Nds_unavailable -> -19l
  | Nds_output_buffer_too_small -> -20l
