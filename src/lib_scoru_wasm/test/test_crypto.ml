open Tezos_webassembly_interpreter
open Tezos_scoru_wasm
open Wasm_utils

let test_ec_pairing_check ~version () =
  let open Lwt_syntax in
  let paring_check_with_point point1_x point1_y point2_x point2_y =
    let* durable = make_durable [] in
    let addr1 = 10l in
    let addr2 = Int32.add addr1 48l in
    let addr3 = Int32.add addr2 96l in
    let addr4 = Int32.add addr3 48l in

    let src = 10l in
    let key = List.repeat 240 "a" |> String.concat "" |> ( ^ ) "/" in
    let module_reg, module_key, host_funcs_registry =
      make_module_inst ~version [key] src
    in
    let* memory = retrieve_memory module_reg in

    (* Format.printf
       "Content: %a\n"
       Hex.pp
       (Hex.of_bytes (Bls12_381.G1.to_compressed_bytes point1_x)) ; *)

    (* (Option.value ~default:"INVALID CONVERSION"
       @@ Hex.to_string
       @@ Hex.of_bytes (Bls12_381.G1.to_compressed_bytes point1_x)) ; *)
    let* _ =
      Memory.store_bytes
        memory
        addr1
        (Bytes.to_string (Bls12_381.G1.to_compressed_bytes point1_x))
    in

    let* _ =
      Memory.store_bytes
        memory
        addr2
        (Bytes.to_string (Bls12_381.G2.to_compressed_bytes point1_y))
    in

    let* _ =
      Memory.store_bytes
        memory
        addr3
        (Bytes.to_string (Bls12_381.G1.to_compressed_bytes point2_x))
    in
    let* _ =
      Memory.store_bytes
        memory
        addr4
        (Bytes.to_string (Bls12_381.G2.to_compressed_bytes point2_y))
    in
    let values =
      Values.
        [Num (I32 addr1); Num (I32 addr2); Num (I32 addr3); Num (I32 addr4)]
    in

    let* _, res =
      Eval.invoke
        ~module_reg
        ~caller:module_key
        ~durable
        host_funcs_registry
        Host_funcs.Internal_for_tests.ec_pairing_check_bls12_381
        values
    in

    let expected_result =
      if
        Bls12_381.Pairing.pairing_check
          [(point1_x, point1_y); (point2_x, point2_y)]
      then 1l
      else 0l
    in

    assert (res = [Num (I32 expected_result)]) ;

    Lwt.return_ok ()
  in

  let* _ =
    paring_check_with_point
      Bls12_381.G1.zero
      Bls12_381.G2.zero
      Bls12_381.G1.zero
      Bls12_381.G2.zero
  in

  let* _ =
    paring_check_with_point
      Bls12_381.G1.one
      Bls12_381.G2.one
      Bls12_381.G1.one
      Bls12_381.G2.one
  in

  Lwt.return_ok ()

let tests =
  Tztest_helper.tztests_with_all_pvms
    [("ec_pairing_check", `Quick, test_ec_pairing_check)]

let () =
  Alcotest_lwt.run ~__FILE__ "test lib scoru wasm" [("Crypto", tests)]
  |> Lwt_main.run
