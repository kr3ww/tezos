open Tezos_base.TzPervasives
module Context = Tezos_context_memory.Context_binary

let main () =
  let open Tezos_error_monad.Error_monad.Lwt_result_syntax in
  let*? list =
    List.init ~when_negative_length:[] (1024 * 1024) (fun i ->
        ( Int.to_string i,
          Bytes.init 1024 (fun _i ->
              let bits = Random.bits () in
              Char.chr (Int.logand bits 255)) ))
  in
  let tree = Context.make_empty_tree () in
  print_endline "> start" ;
  let t0 = Sys.time () in
  let*! tree =
    List.fold_left_s (fun tree (k, v) -> Context.Tree.add tree [k] v) tree list
  in
  let hash = Context.Tree.hash tree in
  let hash = Tezos_crypto.Hashed.Context_hash.to_b58check hash in
  let t1 = Sys.time () in
  Printf.printf "> %f\n" (t1 -. t0) ;
  print_endline hash ;
  return_unit

let () =
  Random.init 1337 ;
  match Lwt_main.run (main ()) with
  | Ok () -> ()
  | Error _err -> print_endline "Error"
