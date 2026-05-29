(* cont.69: verify the hand-constructed static-inductiveness CE for J3
   (= at_most_one_near2S0).  If it checks out, at_most_one_near2S0 is NOT
   statically inductive (the 200k-uniform screen was a false negative). *)
open SwrrModel

let proto_tick state s0 =
  match state with
  | [] -> None
  | _ ->
      let best_opt, updated =
        List.fold_left
          (fun (best_opt, updated) d ->
            let new_d = {d with d_credit = Z.add d.d_credit d.d_stake} in
            match best_opt with
            | None -> (Some new_d, updated)
            | Some pb when Z.compare new_d.d_credit pb.d_credit > 0 ->
                (Some new_d, pb :: updated)
            | Some _ as x -> (x, new_d :: updated))
          (None, []) state
      in
      match best_opt with
      | None -> None
      | Some best -> Some ({best with d_credit = Z.sub best.d_credit s0} :: updated)

let near2 st two = List.filter (fun d -> Z.geq (Z.add d.d_credit d.d_stake) two) st
let show st =
  String.concat " "
    (List.map (fun d -> Printf.sprintf "(id%d s%s c%s)" d.d_id (Z.to_string d.d_stake) (Z.to_string d.d_credit)) st)

let () =
  let s0 = 30 in
  let s0z = Z.of_int s0 and two = Z.of_int 60 in
  (* A,B,C: id 0,1,2  s=1 c=58 ; 7 fillers id 3..9 s=4,4,4,4,4,4,3 (sum 27)
     credits sum to -174, each > -30 *)
  let highs = [ (0,1,58); (1,1,58); (2,1,58) ] in
  let fill_s = [4;4;4;4;4;4;3] in
  let fill_c = [-24;-25;-25;-25;-25;-25;-25] in (* sum -174 *)
  let fillers = List.mapi (fun i s -> (3+i, s, List.nth fill_c i)) fill_s in
  let spec = highs @ fillers in
  let st = List.map (fun (id,s,c) -> mk_delegate_state ~id ~stake:(Z.of_int s) ~credit:(Z.of_int c)) spec in
  let sumc = List.fold_left (fun a d -> Z.add a d.d_credit) Z.zero st in
  let sums = List.fold_left (fun a d -> Z.add a d.d_stake) Z.zero st in
  let maxs = List.fold_left (fun a d -> Z.max a d.d_stake) Z.zero st in
  Printf.printf "PRE : %s\n" (show st);
  Printf.printf "  Sum c = %s (want 0)   Sum s = %s (want %d)   max_stake_third: 3*%s<=%d ? %b\n"
    (Z.to_string sumc) (Z.to_string sums) s0 (Z.to_string maxs) s0 (Z.leq (Z.mul (Z.of_int 3) maxs) s0z);
  Printf.printf "  c<2S0 all? %b   near2S0 count = %d (J3 needs <=1)\n"
    (List.for_all (fun d -> Z.lt d.d_credit two) st) (List.length (near2 st two));
  (match proto_tick st s0z with
   | None -> Printf.printf "no tick\n"
   | Some st' ->
       Printf.printf "POST: %s\n" (show st');
       let n = near2 st' two in
       Printf.printf "  near2S0 count POST = %d  -> %s\n" (List.length n)
         (if List.length n >= 2 then "*** ¬J3: at_most_one_near2S0 NOT statically inductive ***"
          else "J3 preserved"))
