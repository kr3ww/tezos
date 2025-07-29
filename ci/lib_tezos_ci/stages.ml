let failwith fmt = Format.kasprintf (fun s -> failwith s) fmt

module Stage = struct
  type t = Stage of {name : string; index : int}

  let stages : t list ref = ref []

  let register name =
    let stage = Stage {name; index = List.length !stages} in
    if
      List.exists
        (fun (Stage {name = name'; index = _}) -> name' = name)
        !stages
    then failwith "[Stage.register] attempted to register stage %S twice" name
    else (
      stages := stage :: !stages ;
      stage)

  let name (Stage {name; index = _}) = name

  let index (Stage {name = _; index}) = index
end

(* Define [stages:]

   The "manual" stage exists to fix a UI problem that occurs when mixing
   manual and non-manual jobs. *)
module Stages = struct
  let start = Stage.register "start"

  (* All automatic image creation is done in the stage [images]. *)
  let images = Stage.register "images"

  let sanity = Stage.register "sanity"

  let build = Stage.register "build"

  let test = Stage.register "test"

  let test_coverage = Stage.register "test_coverage"

  let packaging = Stage.register "packaging"

  let publish = Stage.register "publish"

  let publishing_tests = Stage.register "publishing_tests"

  let manual = Stage.register "manual"
end
