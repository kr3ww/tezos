(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>               *)
(*                                                                           *)
(*****************************************************************************)

type 'a id = 'a Equality_witness.t

type 'a repr = {id : 'a id; mutable contents : 'a}

type 'a t = Ref_tag of 'a repr [@@ocaml.unboxed]

let make contents = Ref_tag {id = Equality_witness.make (); contents}

let get (Ref_tag repr) = repr.contents [@@ocaml.inline always]

let set (Ref_tag repr) new_contents = repr.contents <- new_contents

let id (Ref_tag repr) = repr.id [@@ocaml.inline always]

let uid t = Equality_witness.hash (id t) [@@ocaml.inline always]

let phys_equal t1 t2 = Compare.Int.(uid t1 = uid t2)

module S = Set.Make (Compare.Int)

module Set = struct
  type t = S.t

  let empty = S.empty

  let mem ref t = S.mem (uid ref) t

  let add ref t = S.add (uid ref) t

  let remove ref t = S.remove (uid ref) t
end
