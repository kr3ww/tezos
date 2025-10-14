(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Int_set = Set.Make (Int)
module Int_map = Map.Make (Int)
module String_set = Set.Make (String)
module String_map = Map.Make (String)

let ( // ) = Filename.concat

let sf = Printf.sprintf

let echo x = Printf.ksprintf print_endline x

let echo_e x = Printf.ksprintf prerr_endline x

let error x =
  Printf.ksprintf
    (fun s ->
      prerr_string "Error: " ;
      prerr_endline s)
    x

let warning x =
  Printf.ksprintf
    (fun s ->
      prerr_string "Warning: " ;
      prerr_endline s)
    x

let default x = function None -> x | Some x -> x

let range a b =
  let rec range ?(acc = []) a b =
    if b < a then acc else range ~acc:(b :: acc) a (b - 1)
  in
  range a b

(* TODO — this version wouldn't work from outside the repository,
   even if the script itself is in the repository and we could use argv0
   to find where the repository is *)
(* TODO: could have script_dir as well, easier to do with argv0.
   Maybe the user could write:
     cd (find_repository_root_from script_dir) *)

(* let find_project_root_and_relativize path = *)
(*   let rec find cwd path = *)
(*     let dot_git = cwd // ".git" in *)
(*     if Sys.file_exists dot_git && Sys.is_directory dot_git then Some (cwd, path) *)
(*     else *)
(*       let parent = Filename.dirname cwd in *)
(*       if String.length parent < String.length cwd then *)
(*         find parent (Filename.basename cwd // path) *)
(*       else None *)
(*   in *)
(*   find (Sys.getcwd ()) path *)

(* let find_project_root () = *)
(*   find_project_root_and_relativize "" |> Option.map fst *)
