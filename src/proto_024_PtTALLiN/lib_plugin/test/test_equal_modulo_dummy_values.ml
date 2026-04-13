(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Plugin.Mempool, Block_validation
    Invocation:   dune exec src/proto_024_PtTALLiN/lib_plugin/test/main.exe \
                  -- --file test_equal_modulo_dummy_values.ml
    Subject:      Property-based tests for Plugin.Mempool.equal_modulo_dummy_values
                  and integration tests for Block_validation.same_block_header
*)

open Alpha_context

(* Disambiguate: use protocol's Block_header, not shell's *)
module Block_header = Alpha_context.Block_header
module Block_validation = Tezos_validation.Block_validation

let register_test =
  Helpers.register_test
    ~__FILE__
    ~file_title:"equal_modulo_dummy_values"
    ~file_tags:["mempool"; "equal_modulo_dummy_values"; "already_cached"]

(** QCheck2 generators for Block_header.protocol_data components *)

let per_block_vote_gen =
  QCheck2.Gen.oneofl
    Per_block_votes_repr.
      [Per_block_vote_on; Per_block_vote_off; Per_block_vote_pass]

let per_block_votes_gen =
  let open QCheck2.Gen in
  let* liquidity_baking_vote = per_block_vote_gen in
  return Per_block_votes_repr.{liquidity_baking_vote}

let round_gen =
  let open QCheck2.Gen in
  let* i = int_range 0 100_000 in
  match Round.of_int32 (Int32.of_int i) with
  | Ok round -> return round
  | Error _ -> (* unreachable for non-negative values *) assert false

let nonce_hash_gen =
  let open QCheck2.Gen in
  let* opt = bool in
  if opt then
    let* bytes = bytes_size (return 32) in
    return (Some (Nonce_hash.hash_bytes [bytes]))
  else return None

let block_payload_hash_gen =
  let open QCheck2.Gen in
  let* bytes = bytes_size (return 32) in
  return (Block_payload_hash.hash_bytes [bytes])

let proof_of_work_nonce_gen =
  let open QCheck2.Gen in
  bytes_size (return 8)

let signature_gen =
  let open QCheck2.Gen in
  (* Generate distinct signatures to ensure the test verifies that
     signature differences are indeed ignored by equal_modulo_dummy_values. *)
  let alt_sig =
    match
      Tezos_crypto.Signature.Ed25519.of_bytes_opt (Bytes.make 64 '\001')
    with
    | Some s -> Signature.of_ed25519 s
    | None -> Signature.zero
  in
  oneofl [Signature.zero; alt_sig]

let protocol_data_gen =
  let open QCheck2.Gen in
  let* payload_hash = block_payload_hash_gen in
  let* payload_round = round_gen in
  let* seed_nonce_hash = nonce_hash_gen in
  let* proof_of_work_nonce = proof_of_work_nonce_gen in
  let* per_block_votes = per_block_votes_gen in
  let* signature = signature_gen in
  let contents : Block_header.contents =
    {
      payload_hash;
      payload_round;
      seed_nonce_hash;
      proof_of_work_nonce;
      per_block_votes;
    }
  in
  return ({contents; signature} : Block_header.protocol_data)

(* ===== Tests for equal_modulo_dummy_values ===== *)

(** Test: reflexivity - equal_modulo_dummy_values d d = true *)
let () =
  register_test ~title:"reflexivity" ~additional_tags:["pbt"; "reflexivity"]
  @@ fun () ->
  let data_list = QCheck2.Gen.(generate ~n:1000 protocol_data_gen) in
  List.iter
    (fun d -> assert (Plugin.Mempool.equal_modulo_dummy_values d d))
    data_list ;
  Lwt.return_unit

(** Test: symmetry *)
let () =
  register_test ~title:"symmetry" ~additional_tags:["pbt"; "symmetry"]
  @@ fun () ->
  let data_pairs =
    QCheck2.Gen.(generate ~n:1000 (pair protocol_data_gen protocol_data_gen))
  in
  List.iter
    (fun (d1, d2) ->
      let result1 = Plugin.Mempool.equal_modulo_dummy_values d1 d2 in
      let result2 = Plugin.Mempool.equal_modulo_dummy_values d2 d1 in
      assert (result1 = result2))
    data_pairs ;
  Lwt.return_unit

(** Test: dummy field insensitivity - changing signature, payload_hash, or
    proof_of_work_nonce should not affect equality *)
let () =
  register_test
    ~title:"dummy field insensitivity"
    ~additional_tags:["pbt"; "dummy_fields"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(
      generate
        ~n:1000
        (quad
           protocol_data_gen
           block_payload_hash_gen
           proof_of_work_nonce_gen
           signature_gen))
  in
  List.iter
    (fun ( (d : Block_header.protocol_data),
           new_payload_hash,
           new_pow_nonce,
           new_signature )
       ->
      let d_modified : Block_header.protocol_data =
        {
          contents =
            {
              d.contents with
              payload_hash = new_payload_hash;
              proof_of_work_nonce = new_pow_nonce;
            };
          signature = new_signature;
        }
      in
      assert (Plugin.Mempool.equal_modulo_dummy_values d d_modified))
    test_data ;
  Lwt.return_unit

(** Test: sensitive field change breaks equality - changing payload_round,
    seed_nonce_hash, or per_block_votes should cause equal_modulo_dummy_values
    to return false. *)
let () =
  register_test
    ~title:"sensitive field change breaks equality"
    ~additional_tags:["pbt"; "sensitive_fields"]
  @@ fun () ->
  let gen_different_rounds =
    let open QCheck2.Gen in
    let* r1 = round_gen in
    let* r2 = round_gen in
    (* Ensure r1 and r2 are different *)
    if Round.equal r1 r2 then
      let* offset = 1 -- 10 in
      let r1_int32 = Round.to_int32 r1 in
      let r2_int32 = Int32.add r1_int32 (Int32.of_int offset) in
      match Round.of_int32 r2_int32 with
      | Ok r2_diff -> return (r1, r2_diff)
      | Error _ -> return (r1, r2) (* fallback, though unlikely *)
    else return (r1, r2)
  in
  let gen_different_nonce_hashes =
    let open QCheck2.Gen in
    let* bytes1 = bytes_size (return 32) in
    let* bytes2 = bytes_size (return 32) in
    let nh1 = Some (Nonce_hash.hash_bytes [bytes1]) in
    let nh2 = Some (Nonce_hash.hash_bytes [bytes2]) in
    return (nh1, nh2)
  in
  let gen_different_per_block_votes =
    let open QCheck2.Gen in
    let* v1 = per_block_vote_gen in
    let* v2 = per_block_vote_gen in
    let pbv1 = Per_block_votes_repr.{liquidity_baking_vote = v1} in
    let pbv2 = Per_block_votes_repr.{liquidity_baking_vote = v2} in
    (* Ensure they differ *)
    if v1 = v2 then
      let v2_diff =
        match v1 with
        | Per_block_vote_on -> Per_block_votes_repr.Per_block_vote_off
        | Per_block_vote_off -> Per_block_votes_repr.Per_block_vote_on
        | Per_block_vote_pass -> Per_block_votes_repr.Per_block_vote_on
      in
      return (pbv1, Per_block_votes_repr.{liquidity_baking_vote = v2_diff})
    else return (pbv1, pbv2)
  in
  (* Test changing payload_round *)
  let test_data_rounds =
    QCheck2.Gen.(generate ~n:300 (pair protocol_data_gen gen_different_rounds))
  in
  List.iter
    (fun ((d : Block_header.protocol_data), (r1, r2)) ->
      let d1 : Block_header.protocol_data =
        {d with contents = {d.contents with payload_round = r1}}
      in
      let d2 : Block_header.protocol_data =
        {d with contents = {d.contents with payload_round = r2}}
      in
      if not (Round.equal r1 r2) then
        assert (not (Plugin.Mempool.equal_modulo_dummy_values d1 d2)))
    test_data_rounds ;
  (* Test changing seed_nonce_hash *)
  let test_data_nonces =
    QCheck2.Gen.(
      generate ~n:300 (pair protocol_data_gen gen_different_nonce_hashes))
  in
  List.iter
    (fun ((d : Block_header.protocol_data), (nh1, nh2)) ->
      let d1 : Block_header.protocol_data =
        {d with contents = {d.contents with seed_nonce_hash = nh1}}
      in
      let d2 : Block_header.protocol_data =
        {d with contents = {d.contents with seed_nonce_hash = nh2}}
      in
      let equal_nonces =
        match (nh1, nh2) with
        | None, None -> true
        | Some h1, Some h2 -> Nonce_hash.equal h1 h2
        | _ -> false
      in
      if not equal_nonces then
        assert (not (Plugin.Mempool.equal_modulo_dummy_values d1 d2)))
    test_data_nonces ;
  (* Test changing per_block_votes *)
  let test_data_votes =
    QCheck2.Gen.(
      generate ~n:300 (pair protocol_data_gen gen_different_per_block_votes))
  in
  List.iter
    (fun ((d : Block_header.protocol_data), (pbv1, pbv2)) ->
      let d1 : Block_header.protocol_data =
        {d with contents = {d.contents with per_block_votes = pbv1}}
      in
      let d2 : Block_header.protocol_data =
        {d with contents = {d.contents with per_block_votes = pbv2}}
      in
      let Per_block_votes_repr.{liquidity_baking_vote = lbv1} = pbv1 in
      let Per_block_votes_repr.{liquidity_baking_vote = lbv2} = pbv2 in
      if lbv1 <> lbv2 then
        assert (not (Plugin.Mempool.equal_modulo_dummy_values d1 d2)))
    test_data_votes ;
  Lwt.return_unit

(* ===== Full-path tests via Block_validation.same_block_header ===== *)

let same_block_header ~result ~block_header =
  Block_validation.Internal_for_tests.same_block_header
    ~block_header_data_encoding:Block_header.protocol_data_encoding
    ~equal_modulo_dummy_values:Plugin.Mempool.equal_modulo_dummy_values
    ~result
    ~block_header

let protocol_data_to_bytes (pd : Block_header.protocol_data) =
  Data_encoding.Binary.to_bytes_exn Block_header.protocol_data_encoding pd

let block_hash_gen =
  let open QCheck2.Gen in
  let* bytes = bytes_size (return 32) in
  return (Block_hash.hash_bytes [bytes])

let context_hash_gen =
  let open QCheck2.Gen in
  let* bytes = bytes_size (return 32) in
  return (Context_hash.hash_bytes [bytes])

let timestamp_gen =
  let open QCheck2.Gen in
  let* offset = int_range 0 1_000_000 in
  return (Time.Protocol.add Time.Protocol.epoch (Int64.of_int offset))

let shell_header_gen =
  let open QCheck2.Gen in
  let* level = map Int32.of_int (int_range 0 1_000_000) in
  let* proto_level = 0 -- 255 in
  let* predecessor = block_hash_gen in
  let* timestamp = timestamp_gen in
  let* validation_passes = 0 -- 10 in
  let* operations_hash_bytes = bytes_size (return 32) in
  let operations_hash =
    Operation_list_list_hash.hash_bytes [operations_hash_bytes]
  in
  let* fitness_value = int_range 0 1_000_000 in
  let fitness = [Bytes.of_string (string_of_int fitness_value)] in
  let* context = context_hash_gen in
  return
    Tezos_base.Block_header.
      {
        level;
        proto_level;
        predecessor;
        timestamp;
        validation_passes;
        operations_hash;
        fitness;
        context;
      }

let make_result ~shell_header ~protocol_data_bytes =
  let shell_header_hash =
    Block_validation.Internal_for_tests.hash_shell_header shell_header
  in
  Block_validation.
    {
      shell_header_hash;
      protocol_data = protocol_data_bytes;
      validation_store =
        {
          resulting_context_hash = Context_hash.zero;
          timestamp = Time.Protocol.epoch;
          message = None;
          max_operations_ttl = 0;
          last_finalized_block_level = 0l;
          last_preserved_block_level = 0l;
        };
      block_metadata = (Bytes.empty, None);
      ops_metadata = No_metadata_hash [];
    }

let make_block_header ~shell_header ~protocol_data_bytes =
  Tezos_base.Block_header.
    {shell = shell_header; protocol_data = protocol_data_bytes}

(** Test: same shell header, same protocol data returns true *)
let () =
  register_test
    ~title:"same shell same protocol data returns true"
    ~additional_tags:["full_path"; "same_shell"; "cache_hit"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(generate ~n:100 (pair shell_header_gen protocol_data_gen))
  in
  List.iter
    (fun (shell_header, protocol_data) ->
      let protocol_data_bytes = protocol_data_to_bytes protocol_data in
      let result = make_result ~shell_header ~protocol_data_bytes in
      let block_header = make_block_header ~shell_header ~protocol_data_bytes in
      match same_block_header ~result ~block_header with
      | Ok true -> ()
      | Ok false ->
          Stdlib.failwith
            "same_block_header with identical shells and protocol data should \
             return true"
      | Error _ ->
          Stdlib.failwith "same_block_header should not fail with valid data")
    test_data ;
  Lwt.return_unit

(** Test: same shell header, different protocol data returns false *)
let () =
  register_test
    ~title:"same shell different protocol data returns false"
    ~additional_tags:["full_path"; "same_shell"; "different_data"]
  @@ fun () ->
  let gen_different_protocol_data =
    let open QCheck2.Gen in
    let* pd1 = protocol_data_gen in
    let* pd2 = protocol_data_gen in
    (* Force them to be different in a compared field *)
    let* round_offset = 1 -- 100 in
    let round1 = pd1.contents.payload_round in
    let round2_int32 =
      Int32.add (Round.to_int32 round1) (Int32.of_int round_offset)
    in
    match Round.of_int32 round2_int32 with
    | Ok round2 ->
        let pd2_modified =
          {pd2 with contents = {pd2.contents with payload_round = round2}}
        in
        return (pd1, pd2_modified)
    | Error _ -> return (pd1, pd2)
  in
  let test_data =
    QCheck2.Gen.(
      generate ~n:100 (pair shell_header_gen gen_different_protocol_data))
  in
  List.iter
    (fun (shell_header, (pd1, pd2)) ->
      (* Only test if they actually differ in compared fields *)
      if not (Plugin.Mempool.equal_modulo_dummy_values pd1 pd2) then
        let pd1_bytes = protocol_data_to_bytes pd1 in
        let pd2_bytes = protocol_data_to_bytes pd2 in
        let result = make_result ~shell_header ~protocol_data_bytes:pd1_bytes in
        let block_header =
          make_block_header ~shell_header ~protocol_data_bytes:pd2_bytes
        in
        match same_block_header ~result ~block_header with
        | Ok false -> ()
        | Ok true ->
            Stdlib.failwith
              "same_block_header with same shell but different protocol data \
               should return false"
        | Error _ ->
            Stdlib.failwith "same_block_header should not fail with valid data")
    test_data ;
  Lwt.return_unit

(** Test: different shell headers returns false *)
let () =
  register_test
    ~title:"different shell headers returns false"
    ~additional_tags:["full_path"; "different_shells"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(
      generate
        ~n:100
        (triple shell_header_gen shell_header_gen protocol_data_gen))
  in
  List.iter
    (fun (shell1, shell2, protocol_data) ->
      (* Ensure shells are different *)
      if
        not
          (Tezos_base.Block_header.equal
             {shell = shell1; protocol_data = Bytes.empty}
             {shell = shell2; protocol_data = Bytes.empty})
      then
        let protocol_data_bytes = protocol_data_to_bytes protocol_data in
        let result = make_result ~shell_header:shell1 ~protocol_data_bytes in
        let block_header =
          make_block_header ~shell_header:shell2 ~protocol_data_bytes
        in
        match same_block_header ~result ~block_header with
        | Ok false -> ()
        | Ok true ->
            Stdlib.failwith
              "same_block_header with different shells should return false"
        | Error _ ->
            Stdlib.failwith "same_block_header should not fail with valid data")
    test_data ;
  Lwt.return_unit

(** Test: same shell, equal modulo dummy returns true *)
let () =
  register_test
    ~title:"same shell equal modulo dummy returns true"
    ~additional_tags:["full_path"; "equal_modulo_dummy"; "cache_hit"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(
      generate
        ~n:100
        (triple
           shell_header_gen
           protocol_data_gen
           (triple block_payload_hash_gen proof_of_work_nonce_gen signature_gen)))
  in
  List.iter
    (fun ( shell_header,
           (pd_base : Block_header.protocol_data),
           (new_payload_hash, new_pow_nonce, new_signature) )
       ->
      (* Create pd2 with same compared fields but different dummy fields *)
      let pd2 : Block_header.protocol_data =
        {
          contents =
            {
              pd_base.contents with
              payload_hash = new_payload_hash;
              proof_of_work_nonce = new_pow_nonce;
            };
          signature = new_signature;
        }
      in
      let pd1_bytes = protocol_data_to_bytes pd_base in
      let pd2_bytes = protocol_data_to_bytes pd2 in
      (* Verify the bytes are actually different *)
      if not (Bytes.equal pd1_bytes pd2_bytes) then
        let result = make_result ~shell_header ~protocol_data_bytes:pd1_bytes in
        let block_header =
          make_block_header ~shell_header ~protocol_data_bytes:pd2_bytes
        in
        match same_block_header ~result ~block_header with
        | Ok true -> ()
        | Ok false ->
            Stdlib.failwith
              "same_block_header with same shell, different bytes, but equal \
               modulo dummy should return true"
        | Error _ ->
            Stdlib.failwith "same_block_header should not fail with valid data")
    test_data ;
  Lwt.return_unit

(** Test: encoding roundtrip via same_block_header *)
let () =
  register_test
    ~title:"encoding roundtrip via same_block_header"
    ~additional_tags:["full_path"; "roundtrip"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(generate ~n:100 (pair shell_header_gen protocol_data_gen))
  in
  List.iter
    (fun (shell_header, protocol_data) ->
      let protocol_data_bytes = protocol_data_to_bytes protocol_data in
      let result = make_result ~shell_header ~protocol_data_bytes in
      let block_header = make_block_header ~shell_header ~protocol_data_bytes in
      match same_block_header ~result ~block_header with
      | Ok true -> ()
      | Ok false ->
          Stdlib.failwith
            "encoding roundtrip should preserve equality modulo dummy values"
      | Error _ ->
          Stdlib.failwith "same_block_header should not fail with valid data")
    test_data ;
  Lwt.return_unit

(** Test: transitivity - if equal_modulo_dummy_values a b and
    equal_modulo_dummy_values b c, then equal_modulo_dummy_values a c *)
let () =
  register_test ~title:"transitivity" ~additional_tags:["pbt"; "transitivity"]
  @@ fun () ->
  let test_data =
    QCheck2.Gen.(
      generate
        ~n:1000
        (triple protocol_data_gen protocol_data_gen protocol_data_gen))
  in
  List.iter
    (fun (a, b, c) ->
      let ab = Plugin.Mempool.equal_modulo_dummy_values a b in
      let bc = Plugin.Mempool.equal_modulo_dummy_values b c in
      if ab && bc then
        let ac = Plugin.Mempool.equal_modulo_dummy_values a c in
        assert ac)
    test_data ;
  Lwt.return_unit
