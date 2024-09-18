(*open Eth*)

let (let>) = Lwt.bind
let (let>?) p ok = Lwt.bind p (Result.fold ~ok ~error:Lwt.return_error)

let wrap_eth p = Fun.flip Lwt.map p (Result.map_error (fun e -> `eth e))

(*
let block id =
  wrap_eth @@
  let id = match id with
    | `level l -> `level l
    | `head -> `latest
    | `hash s -> `hash (b s) in
  post (Block id)

let sleep = ref 5.

let listen f acc =
  let rec aux acc =
    let> r = wrap_eth (post (Block `latest)) in
    let> r = f acc r in
    match r with
    | `continue acc ->
      let> () = EzLwtSys.sleep !sleep in
      aux acc
    | `stop r -> Lwt.return r in
  aux acc

let hash b = (Option.get b.hash :> string)
let predecessor b = (b.parent_hash :> string)
let level b = b.number

let util = { Crawl.hash; level ; predecessor }
let chain = { Crawl.block; listen = `one listen }
*)
