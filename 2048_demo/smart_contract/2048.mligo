// This module borrows the standard List module implementations needed
module StdList = struct
  [@inline]
  let rec rev_append (l1 : nat list) (l2 : nat list) : nat list =
    match l1 with
      [] -> l2
    | a :: l -> rev_append l (a :: l2)

  [@inline]
  let rev l = rev_append l []

  [@inline]
  let rec find_all (p : nat -> bool) (input : nat list) : nat list =
    match input with
      [] -> []
    | x :: l -> if p x then x :: find_all p l else find_all p l

  [@inline]
  let filter = find_all

  [@inline]
  let nth_nat l n =
    if n < 0
    then failwith "invalid argument for nth"
    else
      let rec nth_aux (l : nat list) (n : int) : nat =
        match l with
          [] -> failwith "nth"
        | a :: l -> if n = 0 then a else nth_aux l (n - 1) in
      nth_aux l n

  [@inline]
  let nth_nat_nat l n =
    if n < 0
    then failwith "invalid argument for nth"
    else
      let rec nth_aux (l : (nat * nat) list) (n : int) : (nat * nat) =
        match l with
          [] -> failwith "nth"
        | a :: l -> if n = 0 then a else nth_aux l (n - 1) in
      nth_aux l n

  [@inline]
  let nth_list_nat l n =
    if n < 0
    then failwith "invalid argument for nth"
    else
      let rec nth_aux (l : nat list list) (n : int) : (nat list) =
        match l with
          [] -> failwith "nth"
        | a :: l -> if n = 0 then a else nth_aux l (n - 1) in
      nth_aux l n

  [@inline]
  let rec init_nat (i : nat) (last : int) (f : nat -> nat) : nat list =
    if last < 0
    then failwith "invalid argument init"
    else
      let last = abs last in
      if i > last
      then []
      else
        if i = last
        then [f i]
        else
          let r1 = f i in
          let r2 = f (i + 1n) in
          r1 :: r2 :: init_nat (i + 2n) (int last) f

  [@inline]
  let init_nat len f = init_nat 0n (len - 1n) f

  [@inline]
  let rec init_list_nat (i : nat) (last : int) (f : nat -> nat list)
  : nat list list =
    if last < 0
    then failwith "invalid argument init"
    else
      let last = abs last in
      if i > last
      then []
      else
        if i = last
        then [f i]
        else
          let r1 = f i in
          let r2 = f (i + 1n) in
          r1 :: r2 :: init_list_nat (i + 2n) (int last) f

  [@inline]
  let init_list_nat len f = init_list_nat 0n (len - 1n) f
  end

// This module borrows many things from https://rosettacode.org/wiki/2048#OCaml
module TwentyFortyEightLogic = struct
  [@inline]
  let pad_right n line =
    let len = List.length line in
    let x = n - len in
    let rev_line = StdList.rev line in
    let rec pad_left (acc : nat list) (i : int) : nat list =
      if i <= 0
      then acc
      else pad_left (0n :: acc) (i - 1) in
    pad_left rev_line x |> StdList.rev

  [@inline]
  let _move_left line =
    let n = List.length line in
    let is_zero input = input <> 0n in
    let line = StdList.filter is_zero line in
    let rec aux (acc : nat list) (input : nat list) : nat list =
      match input with
        x :: y :: tl ->
          if x = y
          then aux (x + y :: acc) tl
          else aux (x :: acc) (y :: tl)
      | x :: [] -> aux (x :: acc) []
      | [] -> StdList.rev acc in
    pad_right n (aux [] line)

  [@inline]
  let move_left grid = List.map _move_left grid

  [@inline]
  let move_right grid =
    grid |> List.map StdList.rev |> List.map _move_left |> List.map StdList.rev

  [@inline]
  let rec replace_cell (g : nat list) (n : int) (v : nat) : nat list =
    match g with
      x :: xs -> if n = 0 then v :: xs else x :: (replace_cell xs (n - 1) v)
    | [] -> failwith "Invalid_argument for replace_cell"

  [@inline]
  let rec replace_line (g : nat list list) (n : int) (v : nat list)
  : nat list list =
    match g with
      x :: xs -> if n = 0 then v :: xs else x :: (replace_line xs (n - 1) v)
    | [] -> failwith "Invalid_argument for replace_line"

  [@inline]
  let collect_zero_coords (grid : nat list list) : (nat * nat) list =
    let rec loop_y (y : nat) (rows : nat list list) (acc : (nat * nat) list)
    : (nat * nat) list =
      match rows with
        [] -> acc
      | line :: rest ->
          let rec loop_x (x : nat) (xs : nat list) (acc2 : (nat * nat) list)
          : (nat * nat) list =
            match xs with
              [] -> acc2
            | v :: tl ->
                let acc2 = if v = 0n then (x, y) :: acc2 else acc2 in
                loop_x (x + 1n) tl acc2 in
          loop_y (y + 1n) rest (loop_x 0n line acc) in
    loop_y 0n grid []

  [@inline]
  let random_nat (addr : address) : nat =
    let level = Tezos.get_level () in
    let address_bytes = Bytes.pack (addr) in
    let level_bytes = Bytes.pack (level) in
    let seed = Bytes.concat address_bytes level_bytes in
    let random_bytes = Crypto.blake2b seed in
    nat random_bytes

  [@inline]
  (* add a new value in a random cell containing zero *)
  let rec new_value (grid : (nat list) list) (addr : address) : nat list list =
    let zeros = collect_zero_coords grid in
    let n = List.length zeros in
    let x, y = StdList.nth_nat_nat zeros (int ((random_nat addr) mod n)) in
    let v = if (random_nat addr) mod 10n = 0n then 4n else 2n in
    let line = StdList.nth_list_nat grid (int y) in
    let new_line = replace_cell line (int x) v in
    replace_line grid (int y) new_line

  [@inline]
  (* turn counterclockwise *)
  let turn_ccw grid =
    let y = List.length grid in
    let x = List.length (StdList.nth_list_nat grid 0) in
    StdList.init_list_nat
      x
      (fun i -> StdList.init_nat
           y
           (fun j -> StdList.nth_nat
                (StdList.nth_list_nat grid (int j))
                (x - i - 1)))

  [@inline]
  // (* turn clockwise *)
  let turn_cw grid =
    let y = List.length grid in
    let x = List.length (StdList.nth_list_nat grid 0) in
    StdList.init_list_nat
      x
      (fun i -> StdList.init_nat
           y
           (fun j -> StdList.nth_nat
                (StdList.nth_list_nat grid (y - j - 1))
                (int i)))

  [@inline]
  let move_up grid = grid |> turn_ccw |> move_left |> turn_cw

  [@inline]
  let move_down grid = grid |> turn_cw |> move_left |> turn_ccw

  [@inline]
  let max_in_list_list (ll : nat list list) : nat =
    let max (x, y : nat * nat) : nat = if x >= y then x else y in
    let rec max_list (lst : nat list) : nat = List.fold_left max 0n lst in
    List.fold_left (fun (acc, lst) -> max (acc, (max_list lst))) 0n ll
  end

[@inline]
let rec equal_int_list (xs : nat list) (ys : nat list) : bool =
  match xs, ys with
    [], [] -> true
  | x :: xs_tail, y :: ys_tail -> x = y && equal_int_list xs_tail ys_tail
  | _, _ -> false

[@inline]
let rec equal_nat_list_list (xss : nat list list) (yss : nat list list) : bool =
  match xss, yss with
    [], [] -> true
  | xs :: xss_tail, ys :: yss_tail ->
      equal_int_list xs ys && equal_nat_list_list xss_tail yss_tail
  | _, _ -> false

module TwentyFortyEight = struct
  type direction =
  | Left
  | Right
  | Up
  | Down

  type parameter =
  | New_game of unit
  | Move of direction
  | Creator of address

  type score = (nat, "max_tile", int, "elapsed_time") michelson_pair

  type storage =
    {
     grid : nat list list;
     start_time : timestamp;
     creator : address;
     player : address;
     score : score
    }

  type return_type = operation list * storage

  let new_game (_u : unit) (st : storage) : return_type =
    let line = [0n; 0n; 0n; 0n] in
    let grid = [line; line; line; line] in
    let grid = TwentyFortyEightLogic.new_value grid st.player in
    let grid = TwentyFortyEightLogic.new_value grid st.player in
    let start_time = Tezos.get_now () in
    let score = 0n, 0 in
    [], {st with grid; start_time; score}

  let move (dir : direction) (st : storage) : return_type =
    let sender = Tezos.get_sender () in
    if sender <> st.player
    then [], st
    else
      let elapsed_time = st.start_time - Tezos.get_now () in
      let grid =
        match dir with
          Left -> TwentyFortyEightLogic.move_left st.grid
        | Right -> TwentyFortyEightLogic.move_right st.grid
        | Up -> TwentyFortyEightLogic.move_up st.grid
        | Down -> TwentyFortyEightLogic.move_down st.grid in
      (* Check if movement changed the board *)
      if equal_nat_list_list grid st.grid
      then [], st
      else
        let grid = TwentyFortyEightLogic.new_value grid sender in
        let max_tile = TwentyFortyEightLogic.max_in_list_list grid in
        let current_score = max_tile, elapsed_time in
        if current_score <= st.score
        then [], {st with grid}
        else
          let creator = Tezos.Next.get_entrypoint "%update_score" st.creator in
          let op = Tezos.Next.Operation.transaction current_score 0 creator in
          [op], {st with grid; score = current_score}

  let set_creator (creator : address) (st : storage) : return_type =
    [], {st with creator}

  [@entry]
  let main (param : parameter) (s : storage) : return_type =
    match param with
      New_game u -> new_game u s
    | Move d -> move d s
    | Creator c -> set_creator c s
  end
