#import "./2048.mligo" "Tfe"

module RankedTFE = struct
  type leader_board_item =
    (nat, "max_tile", (int, "elapsed_time", address, "owner") michelson_pair, "")
      michelson_pair

  type storage =
    {
     games : (address, address) map;
     players : (address, address) map;
     owners : (address, address) map;
     names : (address, string) map;
     scores : (address, Tfe.TwentyFortyEight.score) map;
     leader_board : leader_board_item set
    }

  type return_ = operation list * storage

  [@entry]
  let create (owner_and_name : address * string) (st : storage) : return_ =
    let owner, name = owner_and_name in
    let init_storage : Tfe.TwentyFortyEight.storage =
      {
       grid = List.empty;
       start_time = Tezos.get_now ();
       creator = Tezos.get_self_address ();
       player = Tezos.get_sender ();
       score = 0n, 0
      } in
    let (op, contract_addr : operation * address) =
      Tezos.Next.Operation.create_contract
        Tfe.TwentyFortyEight.main
        (None : key_hash option)
        0mutez
        init_storage in
    let player = Tezos.get_sender () in
    let games = Map.add player contract_addr st.games in
    let players = Map.add contract_addr player st.players in
    let names = Map.update owner (Some name) st.names in
    let owners = Map.add player owner st.owners in
    let previous_score = Map.find_opt owner st.scores in
    let score =
      match previous_score with
        None -> 0n, 0
      | Some score -> score in
    let scores = Map.add owner score st.scores in
    ([op], {st with players; games; names; owners; scores})

  [@entry]
  let update_score (score : Tfe.TwentyFortyEight.score) (st : storage) : return_ =
    let game = Tezos.get_sender () in
    let player = Map.find_opt game st.players in
    let player =
      match player with
        None -> failwith "Could not find associated player to game"
      | Some player -> player in
    let owner = Map.find_opt player st.owners in
    let owner =
      match owner with
        None -> failwith "Could not find associated owner to player"
      | Some owner -> owner in
    let previous_score = Map.find_opt owner st.scores in
    let max_tile, time_elapsed =
      match previous_score with
        None -> failwith "Could not find associated score to owner"
      | Some (max_tile, time_elapsed) -> max_tile, time_elapsed in
    if score <= (max_tile, time_elapsed)
    then [], st
    else
      let removed_leader_board =
        Set.update (max_tile, (time_elapsed, owner)) false st.leader_board in
      let scores = Map.update owner (Some score) st.scores in
      let new_max_tile, new_time_elapsed = score in
      let leader_board =
        Set.update
          (new_max_tile, (new_time_elapsed, owner))
          true
          removed_leader_board in
      [], {st with scores; leader_board}

  [@entry]
  (* For test purposes *)
  let set_game (player_and_game : address * address) (st : storage) : return_ =
    let player, game = player_and_game in
    let games = Map.add player game st.games in
    let players = Map.add game player st.players in
    [], {st with games; players}
  end
