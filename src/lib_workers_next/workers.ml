type t = {mutable state : string; mutable run : (unit -> unit) option}

let workers : t list ref = ref []

let init () = {state = ""; run = None}

let register t = workers := t :: !workers

let update t v run =
  t.state <- v ;
  t.run <- run

let create clock env t =
  Eio.Domain_manager.run env (fun () ->
      let i = ref 0 in
      while true do
        Eio.traceln "%s: %d" t.state !i ;
        incr i ;
        Eio.Time.sleep clock 1. ;
        match t.run with
        | Some r ->
            Eio.Domain_manager.run env r ;
            t.run <- None
        | None -> ()
      done
      |> ignore)
