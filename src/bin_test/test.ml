open Tezos_base
open TzPervasives

let () =
  let instance =
    Profiler.instance
      Tezos_base_unix.Simple_profiler.default_driver
      ("/tmp/test", Info)
  in
  Profiler.plug Profiler.main instance

module Profiler = (val Profiler.wrap Profiler.main)

let msg_size = 138 + 46

let number = 2000

let _main () =
  let bls_keys =
    Profiler.record_f "generate all keys" @@ fun () ->
    List.map (fun i -> (i, Aggregate_signature.generate_key ())) (1 -- 1000)
  in
  let mk_msg i =
    let buf = Bytes.create 8 in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let signatures =
    List.map
      (fun (i, (_pkh, _pk, sk)) ->
        let b = mk_msg i in
        Profiler.aggregate_f "sign single message" @@ fun () ->
        Aggregate_signature.sign sk b)
      bls_keys
  in
  let aggregated_signature =
    Profiler.record_f "aggregate signatures" @@ fun () ->
    Aggregate_signature.aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let pks =
    List.map (fun (i, (_pkh, pk, _sk)) -> (pk, None, mk_msg i)) bls_keys
  in
  let () =
    Profiler.record_f "aggregate signature check" @@ fun () ->
    assert (Aggregate_signature.aggregate_check pks aggregated_signature)
  in
  let () =
    assert (
      Stdlib.List.for_all2
        (fun (pk, _, msg) signature ->
          Profiler.aggregate_f "check single signature" @@ fun () ->
          Aggregate_signature.check pk signature msg)
        pks
        signatures)
  in
  ()

let main2 () =
  let open Bls12_381_signature in
  let open MinSig in
  let mk_msg i =
    let buf = Bytes.create 8 in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let mk_thing i =
    let buf = Bytes.create 32 in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let bls_keys =
    Profiler.record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let sk = generate_sk (mk_thing i) in
        let proof = Pop.pop_prove sk in
        let pk = derive_pk sk in
        (i, (proof, pk, sk)))
      (1 -- number)
  in
  let the_msg = mk_msg 12345678 in
  let signatures =
    List.map
      (fun (_i, (_proof, _pk, sk)) ->
        Profiler.aggregate_f "sign single message" @@ fun () ->
        Pop.sign sk the_msg)
      bls_keys
  in
  let () =
    Profiler.record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all2
        (fun (_i, (_proof, pk, _sk)) signature ->
          Profiler.aggregate_f "sign single message" @@ fun () ->
          Pop.verify pk the_msg signature)
        bls_keys
        signatures)
  in
  let aggregated_signature =
    Profiler.record_f "aggregate signatures" @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let pks_and_proofs =
    List.map (fun (_i, (proof, pk, _sk)) -> (pk, proof)) bls_keys
  in
  let () =
    Profiler.record_f "pop aggregate signature check" @@ fun () ->
    assert (Pop.aggregate_verify pks_and_proofs the_msg aggregated_signature)
  in
  let () =
    Profiler.record_f "my pop aggregate signature check" @@ fun () ->
    assert (
      Pop.my_aggregate_verify
        (List.map fst pks_and_proofs)
        the_msg
        aggregated_signature)
  in
  ()

let bls () =
  let open Bls12_381_signature in
  let open MinSig in
  let mk_msg i =
    let buf = Bytes.create msg_size in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let mk_thing i =
    let buf = Bytes.create 32 in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let bls_keys =
    Profiler.record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let sk = generate_sk (mk_thing i) in
        (* let proof = Pop.pop_prove sk in *)
        let pk = Profiler.aggregate_f "derive_pk" @@ fun () -> derive_pk sk in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        Profiler.aggregate_f "Basic sign single message" @@ fun () ->
        (pk, sk, msg, Basic.sign sk msg))
      bls_keys
  in
  let () =
    Profiler.record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all
        (fun (pk, _sk, msg, signature) ->
          Profiler.aggregate_f "Basic verify single message" @@ fun () ->
          Basic.verify pk msg signature)
        bls_keys_and_signatures)
  in
  let signatures =
    List.map (fun (_, _, _, signature) -> signature) bls_keys_and_signatures
  in
  let aggregated_signature =
    Profiler.record_f "aggregate signatures" @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let pks_and_msg =
    List.map
      (fun (pk, _sk, msg, _signatures) -> (pk, msg))
      bls_keys_and_signatures
  in
  let () =
    Profiler.record_f "Basic aggregate signature check" @@ fun () ->
    assert (Basic.aggregate_verify pks_and_msg aggregated_signature)
  in

  (* let () = *)
  (*   Profiler.record_f "my pop aggregate signature check" @@ fun () -> *)
  (*   assert ( *)
  (*     Pop.my_aggregate_verify *)
  (*       (List.map fst pks_and_proofs) *)
  (*       the_msg *)
  (*       aggregated_signature) *)
  (* in *)
  ()

let main algo =
  let mk_msg i =
    let buf = Bytes.create msg_size in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let bls_keys =
    Profiler.record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let _pkh, pk, sk = Signature.generate_key ~algo () in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        Profiler.aggregate_f "sign single message" @@ fun () ->
        (pk, sk, msg, Signature.sign sk msg))
      bls_keys
  in
  let () =
    Profiler.record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all
        (fun (pk, _sk, msg, signature) ->
          Profiler.aggregate_f "verify single message" @@ fun () ->
          Signature.check pk signature msg)
        bls_keys_and_signatures)
  in

  ()

let () =
  Profiler.record "Secp256k1" ;
  main Signature.Secp256k1 ;
  Profiler.stop () ;
  Profiler.record "Ed25519" ;
  main Signature.Ed25519 ;
  Profiler.stop () ;
  Profiler.record "P256" ;
  main Signature.P256 ;
  Profiler.stop () ;
  Profiler.record "BLS" ;
  main Signature.Bls ;
  Profiler.stop () ;
  Profiler.record "BLS aggregated Basic" ;
  bls () ;
  Profiler.stop () ;
  Profiler.record "BLS aggregated POP" ;
  main2 () ;
  Profiler.stop ()
