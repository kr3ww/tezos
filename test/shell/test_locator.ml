(**************************************************************************)
(*                                                                        *)
(*    Copyright (c) 2014 - 2017.                                          *)
(*    Dynamic Ledger Solutions, Inc. <contact@tezos.com>                  *)
(*                                                                        *)
(*    All rights reserved. No warranty, explicit or implicit, provided.   *)
(*                                                                        *)
(**************************************************************************)

let (//) = Filename.concat

(** Basic blocks *)

let genesis_hash =
  Block_hash.of_b58check_exn
    "BLockGenesisGenesisGenesisGenesisGenesisGeneskvg68z"

let genesis_protocol =
  Protocol_hash.of_b58check_exn
    "ProtoDemoDemoDemoDemoDemoDemoDemoDemoDemoDemoD3c8k9"

let genesis_time = Time.of_seconds 0L

let state_genesis_block =
  {
    State.Net.time = genesis_time;
    State.Net.block= genesis_hash;
    State.Net.protocol = genesis_protocol
  }

let net_id = Net_id.of_block_hash genesis_hash

module Proto = (val State.Registred_protocol.get_exn genesis_protocol)

let incr_timestamp timestamp =
  Time.add timestamp (Int64.add 1L (Random.int64 10L))

let incr_fitness fitness =
  let new_fitness =
    match fitness with
    | [ fitness ] ->
        Pervasives.(
          Data_encoding.Binary.of_bytes Data_encoding.int64 fitness
          |> Option.unopt ~default:0L
          |> Int64.succ
          |> Data_encoding.Binary.to_bytes Data_encoding.int64
        )
    | _ -> Data_encoding.Binary.to_bytes Data_encoding.int64 1L
  in
  [ new_fitness ]


(* returns a new state with a single block, genesis *)
let init_net base_dir : State.Net.t Lwt.t =
  let store_root = base_dir // "store" in
  let context_root = base_dir // "context" in
  State.read ~store_root ~context_root () >>= function
  | Error _ -> Pervasives.failwith "read err"
  | Ok (state:State.global_state) ->
      State.Net.create state state_genesis_block


(** Test benchmark for a long chain *)
let store_block ?(context = Context_hash.zero) ?(operations=[])
    (pred:State.Block.t) block : Block_header.t =
  let operations_hash =
    Operation_list_list_hash.compute
      [Operation_list_hash.compute operations]
  in
  let pred_header = State.Block.shell_header pred in
  let timestamp = incr_timestamp pred_header.timestamp in
  let fitness = incr_fitness pred_header.fitness in
  {
    Block_header.shell =
      {
        level = Int32.add Int32.one (State.Block.level pred);
        proto_level =0;
        predecessor= State.Block.hash pred;
        timestamp = timestamp;
        validation_passes=1;
        operations_hash;
        fitness = fitness;
        context;
      }
  ;
    Block_header.proto = MBytes.of_string block
  }

let make proto : Operation.t =
  { shell = { branch = genesis_hash } ; proto }
let op = make (MBytes.of_string "Capadoce")
let oph = Operation.hash op

let make_valid_chain (net:State.Net.t) n : Block_hash.t Lwt.t =
  if n <= 1 then Lwt.return genesis_hash
  else
    let rec loop cnt pred =
      if cnt = n
      then Lwt.return pred
      else
        let rec attempt context : State.Block.t Lwt.t =
          begin
            State.Block.read net pred >>=? fun state_block ->
            State.Block.context state_block >>= fun predecessor_context ->
            let block_header =
              store_block
                ?context
                ~operations:[oph]
                state_block
                (Printf.sprintf "Block %d" n)
            in
            let predecessor_timestamp = block_header.shell.timestamp in
            let predecessor_fitness = block_header.shell.fitness in
            begin
              Proto.begin_application
                ~predecessor_context
                ~predecessor_timestamp
                ~predecessor_fitness
                block_header >>=? fun vstate ->
              Proto.finalize_block vstate
            end >>=? fun ctxt ->
            State.Block.store net block_header [[op]] ctxt >>=? fun _vblock ->
            State.Block.read net (Block_header.hash block_header) >>=? fun vblock ->
            return vblock
          end >>= function
          | Ok v -> Lwt.return v
          | Error [ State.Block.Inconsistent_hash (got, _) ] ->
              attempt (Some got)
          | Error err ->
              Error_monad.pp_print_error Format.err_formatter err;
              assert false
        in
        attempt None >>= fun vblock ->
        loop (cnt+1) (State.Block.hash vblock)
    in
    loop 1 genesis_hash



(* helper functions ***************************)

(* in ocaml 4.06 *)
let list_init n f : 'a list =
  if n<0 then invalid_arg "negative arg" else
    let rec loop cnt res =
      if cnt = n then List.rev res
      else loop (cnt+1) ((f cnt)::res)
    in
    loop 0 []

(* wall clock time of a unit function *)
let time1 (f: unit -> 'a) : 'a * float =
  let t = Unix.gettimeofday () in
  let res = f () in
  let wall_clock = Unix.gettimeofday () -. t in
  (res,wall_clock)

(* returns result from first run and average time of [runs] runs *)
let time ?(runs=1) f =
  if runs < 1 then invalid_arg "time negative arg" else
    let rec loop cnt sum =
      if cnt = (runs)
      then sum
      else
        let (_,t) = time1 f in
        loop (cnt+1) (sum+.t)
    in
    let (res,t) = time1 f in
    let sum = loop 1 t in
    (res, sum /. (float runs))


(* ------------------------ *)


let print_block b =
  Printf.printf "%6i %s\n"
    (Int32.to_int (State.Block.level b))
    (Block_hash.to_b58check (State.Block.hash b))

let print_block_h net bh =
  State.Block.read_exn net bh >|= fun b ->
  print_block b


(* returns the predecessor at distance one, reading the header *)
let linear_predecessor net (bh: Block_hash.t) : Block_hash.t option Lwt.t =
  State.Block.read_exn net bh >>= fun b ->
  State.Block.predecessor b >|= function
  | None -> None
  | Some pred -> Some (State.Block.hash pred)

let print_chain net bh =
  let rec loop bh cnt =
    let _ = print_block_h net bh in
    linear_predecessor net bh >>= function
    | Some pred -> loop pred (cnt+1)
    | None -> Lwt.return_unit
  in
  loop bh 0

(* returns the predecessors at ditance n, traversing all n intermediate blocks *)
let linear_predecessor_n (net:State.Net.t) (bh:Block_hash.t) (distance:int) : Block_hash.t option Lwt.t =
  (* let _ = Printf.printf "LP: %4i " distance; print_block_h net bh in *)
  if distance < 1 then invalid_arg "distance<1" else
    let rec loop bh distance =
      if distance = 0
      then Lwt.return_some bh   (* reached distance *)
      else
        linear_predecessor net bh >>= function
        | None -> Lwt.return_none
        | Some pred ->
            loop pred (distance-1)
    in
    loop bh distance


let rec repeat f n =
  if n<0 then invalid_arg "repeat: negative arg" else
  if n=0 then ()
  else let _ = f () in repeat f (n-1)


(* Tests that the linear predecessor defined above and the 
   exponential predecessor implemented in State.predecessor_n 
   return the same block and it is the block at the distance 
   requested  *)
let test_pred (base_dir:string) : unit tzresult Lwt.t=
  let size = 1000 in
  init_net base_dir >>= fun net ->
  make_valid_chain net size >>= fun head ->

  let test_once distance =
    linear_predecessor_n net head distance >>= fun lin_res ->
    State.Block.predecessor_n net head distance >>= fun exp_res ->
    match lin_res,exp_res with
    | None, None ->
        Lwt.return_unit
    | None,Some _ | Some _,None ->
        Assert.fail_msg "mismatch between exponential and linear predecessor_n"
    | Some lin_res, Some exp_res ->
        (* check that the two results are the same *)
        (assert (lin_res = exp_res));
        State.Block.read_exn net lin_res >>= fun pred ->
        let level_pred = Int32.to_int (State.Block.level pred) in
        State.Block.read_exn net head >>= fun head ->
        let level_start = Int32.to_int (State.Block.level head) in
        (* check distance using the level *)
        assert (level_start - distance = level_pred);
        Lwt.return_unit
  in
  let _ = Random.self_init () in
  let range = size+(size/10) in
  let repeats = 100 in
  return (repeat (fun () -> test_once (Random.int range)) repeats)



(* compute locator using the linear predecessor *)
let compute_linear_locator (net:State.Net.t) length block =
  let genesis = State.Net.genesis net in
  let block_hash = State.Block.hash block in
  let header = State.Block.header block in
  Block_locator.compute ~predecessor:(linear_predecessor_n net)
    ~genesis:genesis.block block_hash header length


(* test if the linear and exponential locator are the same and outputs their timing *)
(* testing with 10 stored locators
   size=1000000 n_avg=3 begin_size=10 step=10 n_steps=8
   took 30 minutes on my laptop
*)
let test_locator base_dir =
  let size = 10000 in
  init_net base_dir >>= fun net ->
  make_valid_chain net size >>= fun head ->

  let _ = Printf.printf "#size-chain %i\n#size new\told\n" size in
  let n_avg = 3 in              (* each locator is computed 3 times *)
  let check_locator length : unit tzresult Lwt.t =
    State.Block.read net head >>=? fun block ->
    time ~runs:n_avg (fun () ->
        State.compute_locator net ~size:length block) |>
    fun (l_new,t_new) ->
    time ~runs:n_avg (fun () ->
        compute_linear_locator net length block) |>
    fun (l_old,t_old) ->
    l_new >>= fun l_new ->
    l_old >>= fun l_old ->
    let _, l_new = (l_new : Block_locator.t :> _ * _) in
    let _, l_old = (l_old : Block_locator.t :> _ * _) in
    let _ = Printf.printf "%10i %f %f\n" length t_new t_old in
    List.iter2
      (fun hn ho ->
         if not (Block_hash.equal hn ho)
         then
           Assert.fail_msg "Invalid locator %i" length)
      l_new l_old;
    return ()
  in
  let begin_size = 10 in
  let step = 10 in
  let n_steps = 6 in
  let rec loop cnt size =
    if cnt > 0 then (
      check_locator size >>=? fun _ ->
      loop (cnt-1) (size*step)
    )
    else return ()
  in
  loop n_steps begin_size

let tests : (string * (string -> unit tzresult Lwt.t)) list =
  [
    "test pred", test_pred;
    "test locator", test_locator;
  ]

let () =
  Test.run "state." tests
