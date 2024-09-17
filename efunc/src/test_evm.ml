(*
open Eth

let c_evm_value =
  let rec pp_evm_value ppf = function
    | `int z -> Fmt.string ppf (Z.to_string z)
    | `bool b -> Fmt.bool ppf b
    | `address (s : address) -> Fmt.string ppf (s :> string)
    | `bytes (by : b) -> Fmt.fmt "%S" ppf (by :> string)
    | `string s -> Fmt.string ppf s
    | `array a -> (Fmt.Dump.list pp_evm_value) ppf a in
  Alcotest.testable pp_evm_value ( = )

let decode_slot0_0 () =
  let expected =
    `array [
      `int Z.zero ; `bool false ; `int Z.zero ;
      `int Z.one ; `int Z.one ; `int Z.zero ;
      `int (Z.of_int 201371) ;
      `int (Z.of_string "1868019891353594293353100275660786") ] in
  let typ : evm_type =
    `tuple (List.rev [
      `uint 160 ; (* sqrtPriceX96 *)
      `int 24 ; (* tick *)
      `uint 16 ; (* observationIndex *)
      `uint 16 ; (* observationCardinality *)
      `uint 16 ; (* observationCardinalityNext *)
      `uint 8 ; (* feeProtocol *)
      `bool ; (* unlocked *)
      `uint 8 ; (* empty *)
    ]) in
  let b = b "00000000010001000003129b0000000000005c19b9cdfdb925078aa91b58b7f2" in
  Alcotest.(check c_evm_value) "same list" expected (Evm.decode ~storage:true typ b)

let decode_slot0_1 () =
  let expected =
    `array [
      `int Z.zero ; `bool true ; `int Z.zero ;
      `int (Z.of_int 720) ; `int (Z.of_int 720) ; `int (Z.of_int 416) ;
      `int (Z.of_int 201406) ;
      `int (Z.of_string "1871356570553896111369695209337369")
 ] in
  let typ : evm_type =
    `tuple (List.rev [
      `uint 160 ; (* sqrtPriceX96 *)
      `int 24 ; (* tick *)
      `uint 16 ; (* observationIndex *)
      `uint 16 ; (* observationCardinality *)
      `uint 16 ; (* observationCardinalityNext *)
      `uint 8 ; (* feeProtocol *)
      `bool ; (* unlocked *)
      `uint 8 ; (* empty *)
    ]) in
  let b = b "00010002d002d001a00312be0000000000005c43d73255fdddb0f03271523219" in
  Alcotest.(check c_evm_value) "same list" expected (Evm.decode ~storage:true typ b)

let () =
  Alcotest.run "Evm"
    [
      ( "unsiswap3",
        [
          Alcotest.test_case "slot0-0" `Quick decode_slot0_0 ;
          Alcotest.test_case "slot0-1" `Quick decode_slot0_1;
        ] );
    ]

*)
