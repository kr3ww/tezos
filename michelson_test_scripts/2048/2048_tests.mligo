module Test = Test.Next

#import "./2048.mligo" "TFE"
#import "./ranked_2048.mligo" "RankedTFE"

let player : address = Test.Account.alice ()

let owner : address = "tz1PQ31MZXHPJuRFa7gHTMzabo3B8kEd3fpX"

let creator : address = "KT1UKZxhUT7uWXndXbz5jH9brRuzjZQcJvUW"

let wrong_player : address = "tz1WT2uXeDAVZ5D3JHGRWMgq8JxgKsTYZxxR"

// Function to check that all the positions occupied by Some value in the
// left matrix are equal to their counterparts in the right matrix
let assert_compatible (m_opt : nat option list list) (m_val : nat list list)
: unit =
  let rec check_row (row_opt : nat option list) (row_val : nat list) : unit =
    match row_opt, row_val with
      [], [] -> ()
    | Some x :: xs, v :: vs ->
        let () = Assert.assert (x = v) in
        check_row xs vs
    | None :: xs, _ :: vs -> check_row xs vs
    | _, _ -> Assert.assert false in
  let rec check_matrix (m_opt : nat option list list) (m_val : nat list list)
  : unit =
    match m_opt, m_val with
      [], [] -> ()
    | row_opt :: rows_opt, row_val :: rows_val ->
        let _ = check_row row_opt row_val in
        check_matrix rows_opt rows_val
    | _, _ -> Assert.assert false in
  check_matrix m_opt m_val

let ranked =
  let initial_storage =
    {
     games = (Map.empty : (address, address) map);
     players = (Map.empty : ((address, address) map));
     owners = Map.literal [(player, owner)];
     names = Map.literal [(owner, "foo")];
     scores = Map.literal [(owner, (0n, 0))];
     leader_board = (Set.empty : ((nat * int * address) set))
    } in
  Test.Originate.contract
    (contract_of  RankedTFE.RankedTFE)
    initial_storage
    0tez

let common_storage =
  let line = [0n; 0n; 0n; 0n] in
  let grid = [line; line; line; line] in
  let score = 0n, 0 in
  {
   grid;
   start_time = Tezos.get_now ();
   creator;
   player;
   score
  }

let run_test_non_greedy =
  let initial_grid =
    [[2n; 2n; 2n; 2n]; [0n; 0n; 0n; 0n]; [0n; 0n; 0n; 0n]; [0n; 0n; 0n; 0n]] in
  let initial_storage = {common_storage with grid = initial_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      initial_storage
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Right
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage (orig.taddr) in
    let expected_storage =
      [
        [None; None; Some (4n); Some (4n)];
        [None; None; None; None];
        [None; None; None; None];
        [None; None; None; None]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()

let run_test_direction_priority =
  let initial_grid =
    [[0n; 2n; 2n; 2n]; [0n; 0n; 0n; 0n]; [0n; 0n; 0n; 0n]; [0n; 0n; 0n; 0n]] in
  let initial_storage = {common_storage with grid = initial_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      initial_storage
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Right
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage (orig.taddr) in
    let expected_storage =
      [
        [None; None; Some (2n); Some (4n)];
        [None; None; None; None];
        [None; None; None; None];
        [None; None; None; None]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()

let busy_grid =
  [[2n; 2n; 4n; 4n]; [4n; 0n; 4n; 8n]; [2n; 2n; 8n; 8n]; [16n; 16n; 32n; 32n]]

let run_test_busy_left =
  let busy_initial = {common_storage with grid = busy_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      busy_initial
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Left
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage orig.taddr in
    let expected_storage =
      [
        [Some 4n; Some 8n; None; None];
        [Some 8n; Some 8n; None; None];
        [Some 4n; Some 16n; None; None];
        [Some 32n; Some 64n; None; None]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()

let run_test_busy_right =
  let busy_initial = {common_storage with grid = busy_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      busy_initial
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Right
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage orig.taddr in
    let expected_storage =
      [
        [None; None; Some 4n; Some 8n];
        [None; None; Some 8n; Some 8n];
        [None; None; Some 4n; Some 16n];
        [None; None; Some 32n; Some 64n]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()

let run_test_busy_up =
  let busy_initial = {common_storage with grid = busy_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      busy_initial
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Up
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage orig.taddr in
    let expected_storage =
      [
        [Some 2n; Some 4n; Some 8n; Some 4n];
        [Some 4n; Some 16n; Some 8n; Some 16n];
        [Some 2n; None; Some 32n; Some 32n];
        [Some 16n; None; None; None]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()

let run_test_busy_down =
  let busy_initial = {common_storage with grid = busy_grid} in
  let orig =
    Test.Originate.contract
      (contract_of  TFE.TwentyFortyEight)
      busy_initial
      0tez in
  let _ = Test.State.set_source player in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "creator" orig.taddr)
      (Test.Typed_address.to_address ranked.taddr)
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "set_game" ranked.taddr)
      (player, (Test.Typed_address.to_address orig.taddr))
      0tez in
  let _ =
    Test.Contract.transfer_exn
      (Test.Typed_address.get_entrypoint "move" orig.taddr)
      Down
      0tez in
  let () =
    let read_storage = Test.Typed_address.get_storage orig.taddr in
    let expected_storage =
      [
        [Some 2n; None; None; None];
        [Some 4n; None; Some 8n; Some 4n];
        [Some 2n; Some 4n; Some 8n; Some 16n];
        [Some 16n; Some 16n; Some 32n; Some 32n]
      ] in
    assert_compatible expected_storage read_storage.grid in
  ()
