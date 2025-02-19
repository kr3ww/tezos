open Tezos_base
open TzPervasives

let () =
  let instance =
    Profiler.instance
      Tezos_profiler_backends.Simple_profiler.auto_write_as_txt_to_file
      ("/tmp/test.txt", Profiler.Notice)
  in
  Profiler.plug Profiler.main instance

module Profiler = (val Profiler.wrap Profiler.main)

let record_f msg = Profiler.record_f Profiler.Notice (msg, [])

let record msg = Profiler.record Profiler.Notice (msg, [])

let aggregate_f msg = Profiler.aggregate_f Profiler.Notice (msg, [])

let msg_size = 138 + 4

let number = 200

let missing = 20

let _main algo =
  let mk_msg i =
    let buf = Bytes.create msg_size in
    Bytes.set_int64_be buf 0 (Int64.of_int i) ;
    buf
  in
  let bls_keys =
    record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let _pkh, pk, sk =
          aggregate_f "generate key" @@ fun () ->
          Signature.generate_key ~algo ()
        in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        aggregate_f "sign single message" @@ fun () ->
        (pk, sk, msg, Signature.sign sk msg))
      bls_keys
  in
  let () =
    record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all
        (fun (pk, _sk, msg, signature) ->
          aggregate_f "verify single message" @@ fun () ->
          Signature.check pk signature msg)
        bls_keys_and_signatures)
  in
  ()

let _bls_minsig () =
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
    record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let thing = mk_thing i in
        let sk = aggregate_f "generate_sk" @@ fun () -> generate_sk thing in
        (* let proof = Pop.pop_prove sk in *)
        let pk = aggregate_f "derive_pk" @@ fun () -> derive_pk sk in
        let _ = aggregate_f "pop_prove" @@ fun () -> Pop.pop_prove sk in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        aggregate_f "Basic sign single message" @@ fun () ->
        (pk, sk, msg, Basic.sign sk msg))
      bls_keys
  in
  let () =
    record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all
        (fun (pk, _sk, msg, signature) ->
          aggregate_f "Basic verify single message" @@ fun () ->
          Basic.verify pk msg signature)
        bls_keys_and_signatures)
  in
  let signatures =
    List.map (fun (_, _, _, signature) -> signature) bls_keys_and_signatures
  in
  let aggregated_signature =
    record_f "aggregate signatures" @@ fun () ->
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
    record_f "Basic aggregate signature check" @@ fun () ->
    assert (Basic.aggregate_verify pks_and_msg aggregated_signature)
  in
  ()

let _bls_minpk () =
  let open Bls12_381_signature in
  let open MinPk in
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
    record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let thing = mk_thing i in
        let sk = aggregate_f "generate_sk" @@ fun () -> generate_sk thing in
        (* let proof = Pop.pop_prove sk in *)
        let pk = aggregate_f "derive_pk" @@ fun () -> derive_pk sk in
        let _ = aggregate_f "pop_prove" @@ fun () -> Pop.pop_prove sk in
        let msg = mk_msg i in
        (i, (pk, sk, msg)))
      (1 -- number)
  in
  let bls_keys_and_signatures =
    List.map
      (fun (_i, (pk, sk, msg)) ->
        aggregate_f "Basic sign single message" @@ fun () ->
        (pk, sk, msg, Basic.sign sk msg))
      bls_keys
  in
  let () =
    record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all
        (fun (pk, _sk, msg, signature) ->
          aggregate_f "Basic verify single message" @@ fun () ->
          Basic.verify pk msg signature)
        bls_keys_and_signatures)
  in
  let signatures =
    List.map (fun (_, _, _, signature) -> signature) bls_keys_and_signatures
  in
  let aggregated_signature =
    record_f "aggregate signatures" @@ fun () ->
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
    record_f "Basic aggregate signature check" @@ fun () ->
    assert (Basic.aggregate_verify pks_and_msg aggregated_signature)
  in
  ()

let pop_bls_minsig () =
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
    record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let sk =
          aggregate_f "generate sk" @@ fun () -> generate_sk (mk_thing i)
        in
        let proof = aggregate_f "pop prove" @@ fun () -> Pop.pop_prove sk in
        let pk = aggregate_f "derive pk" @@ fun () -> derive_pk sk in
        (i, (proof, pk, sk)))
      (1 -- number)
  in
  let the_msg = mk_msg 12345678 in
  let signatures =
    List.map
      (fun (_i, (_proof, _pk, sk)) ->
        aggregate_f "sign single message" @@ fun () -> Pop.sign sk the_msg)
      bls_keys
  in
  let () =
    record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all2
        (fun (_i, (_proof, pk, _sk)) signature ->
          aggregate_f "sign single message" @@ fun () ->
          Pop.verify pk the_msg signature)
        bls_keys
        signatures)
  in
  let aggregated_signature =
    record_f (Format.asprintf "aggregate all %d signatures (master)" number)
    @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let _aggregated_signature =
    record_f "aggregate signatures (in C, with check)" @@ fun () ->
    aggregate_signature_opt_in_c ~subgroup_check:true signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let _aggregated_signature =
    record_f "aggregate signatures (in C, no check)" @@ fun () ->
    aggregate_signature_opt_in_c ~subgroup_check:false signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let pks_and_proofs =
    List.map (fun (_i, (proof, pk, _sk)) -> (pk, proof)) bls_keys
  in
  let () =
    record_f "pop aggregate signature check (in C, with check and pop checks)"
    @@ fun () ->
    assert (Pop.aggregate_verify pks_and_proofs the_msg aggregated_signature)
  in
  let () =
    record_f "my pop aggregate signature check (no pop checks)" @@ fun () ->
    assert (
      Pop.my_aggregate_verify
        (List.map fst pks_and_proofs)
        the_msg
        aggregated_signature)
  in
  let pks = List.map fst pks_and_proofs in
  let aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (add_bulk)" number)
    @@ fun () -> Pop.aggregate pks
  in
  let _aggregated_pks =
    record_f
      (Format.asprintf "aggregate all %d pks (add_bulk, no check)" number)
    @@ fun () -> Pop.aggregate_opti pks
  in
  let _aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (in C, with check)" number)
    @@ fun () ->
    Bls12_381_signature.MinSig.aggregate_public_key_opt_in_c
      ~subgroup_check:true
      pks
  in
  let _aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (in C, no check)" number)
    @@ fun () ->
    Bls12_381_signature.MinSig.aggregate_public_key_opt_in_c
      ~subgroup_check:false
      pks
  in
  let aggregated_pks =
    record_f (Format.asprintf "verify aggregated all %d pks" number)
    @@ fun () ->
    match aggregated_pks with
    | None -> assert false
    | Some aggregated_pks ->
        assert (
          Pop.verify_aggregated aggregated_pks the_msg aggregated_signature) ;
        aggregated_pks
  in
  let aggregated_signature_missing =
    let signatures = List.take_n (number - missing) signatures in
    record_f (Format.asprintf "aggregate signatures with %d missing" missing)
    @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let missing_pk = List.drop_n (number - missing) pks in
  let aggregated_pks_with_missing =
    record_f (Format.asprintf "Aggregate %d missing to %d pk" missing number)
    @@ fun () ->
    match Pop.aggregate_missing missing_pk aggregated_pks with
    | None -> assert false
    | Some pks -> pks
  in
  let () =
    record_f
      (Format.asprintf "verify %d aggregated with %d missing" number missing)
    @@ fun () ->
    assert (
      Pop.verify_aggregated
        aggregated_pks_with_missing
        the_msg
        aggregated_signature_missing)
  in
  ()

let pop_bls_minpk () =
  let open Bls12_381_signature in
  let open MinPk in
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
    record_f "generate all keys" @@ fun () ->
    List.map
      (fun i ->
        let sk =
          aggregate_f "generate sk" @@ fun () -> generate_sk (mk_thing i)
        in
        let proof = aggregate_f "pop prove" @@ fun () -> Pop.pop_prove sk in
        let pk = aggregate_f "derive pk" @@ fun () -> derive_pk sk in
        (i, (proof, pk, sk)))
      (1 -- number)
  in
  let the_msg = mk_msg 12345678 in
  let signatures =
    List.map
      (fun (_i, (_proof, _pk, sk)) ->
        aggregate_f "sign single message" @@ fun () -> Pop.sign sk the_msg)
      bls_keys
  in
  let () =
    record_f "check verify single message" @@ fun () ->
    assert (
      Stdlib.List.for_all2
        (fun (_i, (_proof, pk, _sk)) signature ->
          aggregate_f "sign single message" @@ fun () ->
          Pop.verify pk the_msg signature)
        bls_keys
        signatures)
  in
  let aggregated_signature =
    record_f (Format.asprintf "aggregate all %d signatures (master)" number)
    @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let _aggregated_signature =
    record_f "aggregate signatures (in C, with check)" @@ fun () ->
    aggregate_signature_opt_in_c ~subgroup_check:true signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let _aggregated_signature =
    record_f "aggregate signatures (in C, no check)" @@ fun () ->
    aggregate_signature_opt_in_c ~subgroup_check:false signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let pks_and_proofs =
    List.map (fun (_i, (proof, pk, _sk)) -> (pk, proof)) bls_keys
  in
  let () =
    record_f "pop aggregate signature check (in C, with check and pop checks)"
    @@ fun () ->
    assert (Pop.aggregate_verify pks_and_proofs the_msg aggregated_signature)
  in
  let () =
    record_f "my pop aggregate signature check (no pop checks)" @@ fun () ->
    assert (
      Pop.my_aggregate_verify
        (List.map fst pks_and_proofs)
        the_msg
        aggregated_signature)
  in
  let pks = List.map fst pks_and_proofs in
  let aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (add_bulk)" number)
    @@ fun () -> Pop.aggregate pks
  in
  let _aggregated_pks =
    record_f
      (Format.asprintf "aggregate all %d pks (add_bulk, no check)" number)
    @@ fun () -> Pop.aggregate_opti pks
  in
  let _aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (in C, with check)" number)
    @@ fun () ->
    Bls12_381_signature.MinPk.aggregate_public_key_opt_in_c
      ~subgroup_check:true
      pks
  in
  let _aggregated_pks =
    record_f (Format.asprintf "aggregate all %d pks (in C, no check)" number)
    @@ fun () ->
    Bls12_381_signature.MinPk.aggregate_public_key_opt_in_c
      ~subgroup_check:false
      pks
  in
  let aggregated_pks =
    record_f (Format.asprintf "verify aggregated all %d pks" number)
    @@ fun () ->
    match aggregated_pks with
    | None -> assert false
    | Some aggregated_pks ->
        assert (
          Pop.verify_aggregated aggregated_pks the_msg aggregated_signature) ;
        aggregated_pks
  in
  let aggregated_signature_missing =
    let signatures = List.take_n (number - missing) signatures in
    record_f (Format.asprintf "aggregate signatures with %d missing" missing)
    @@ fun () ->
    aggregate_signature_opt signatures |> function
    | None -> assert false
    | Some x -> x
  in
  let missing_pk = List.drop_n (number - missing) pks in
  let aggregated_pks_with_missing =
    record_f (Format.asprintf "Aggregate %d missing to %d pk" missing number)
    @@ fun () ->
    match Pop.aggregate_missing missing_pk aggregated_pks with
    | None -> assert false
    | Some pks -> pks
  in
  let () =
    record_f
      (Format.asprintf "verify %d aggregated with %d missing" number missing)
    @@ fun () ->
    assert (
      Pop.verify_aggregated
        aggregated_pks_with_missing
        the_msg
        aggregated_signature_missing)
  in
  ()

let () =
  (* record "Secp256k1" ; *)
  (* main Signature.Secp256k1 ; *)
  (* Profiler.stop () ; *)
  (* record "Ed25519" ; *)
  (* main Signature.Ed25519 ; *)
  (* Profiler.stop () ; *)
  (* record "P256" ; *)
  (* main Signature.P256 ; *)
  (* Profiler.stop () ; *)
  (* record "BLS" ; *)
  (* main Signature.Bls_aug ; *)
  (* Profiler.stop () ; *)
  (* record "BLS aggregated Basic (MINSIG)" ; *)
  (* bls_minsig () ; *)
  (* Profiler.stop () ; *)
  (* record "BLS aggregated Basic (MINPK)" ; *)
  (* bls_minpk () ; *)
  (* Profiler.stop () ; *)
  record "BLS aggregated POP (MINSIG)" ;
  pop_bls_minsig () ;
  Profiler.stop () ;
  record "BLS aggregated POP (MINPK)" ;
  pop_bls_minpk () ;
  Profiler.stop ()
