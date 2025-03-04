open Tezos_protocol_plugin_alpha
module Raw_level = Tezos_protocol_alpha.Protocol.Alpha_context.Raw_level
module Directory = Tezos_rpc.Directory

module Alpha_cycle = struct
  include Tezos_protocol_alpha.Protocol.Alpha_context.Cycle

  let of_int32_exn i =
    if Compare.Int32.(i >= 0l) then add root (Int32.to_int i)
    else invalid_arg "Cycle_repr.of_int32_exn"
end

module Alpha_level = Tezos_protocol_alpha.Protocol.Alpha_context.Level

module Alpha_services = struct
  include RPC.S
end

let conv ~dst ~src value =
  let open Result_syntax in
  let* bytes =
    Data_encoding.Binary.to_bytes src value
    |> Result.map_error_e (fun _ ->
           Error_monad.error_with "TODO: better message %s" "toto")
  in
  Data_encoding.Binary.of_bytes dst bytes
  |> Result.map_error_e (fun _ ->
         Error_monad.error_with "TODO: better message %s" "toto")

module Level = struct
  type level = int32

  type level_query = Alpha_services.level_query = {offset : int32}

  let encoding =
    let open Data_encoding in
    conv
      (fun (level : level) ->
        ( Raw_level.of_int32_exn level,
          Int32.zero,
          Alpha_cycle.of_int32_exn level,
          Int32.zero,
          false ))
      (fun (level, _, _, _, _) -> Raw_level.to_int32 level)
      (obj5
         (req
            "level"
            ~description:
              "The level of the block relative to genesis. This is also the \
               Shell's notion of level."
            Raw_level.encoding)
         (req
            "level_position"
            ~description:
              "The level of the block relative to the successor of the genesis \
               block. More precisely, it is the position of the block relative \
               to the block that starts the \"Alpha family\" of protocols, \
               which includes all protocols except Genesis (that is, from 001 \
               onwards)."
            int32)
         (req
            "cycle"
            ~description:
              "The current cycle's number. Note that cycles are a \
               protocol-specific notion. As a result, the cycle number starts \
               at 0 with the first block of the Alpha family of protocols."
            Alpha_cycle.encoding)
         (req
            "cycle_position"
            ~description:
              "The current level of the block relative to the first block of \
               the current cycle."
            int32)
         (req
            "expected_commitment"
            ~description:
              "Tells whether the baker of this block has to commit a seed \
               nonce hash."
            bool))

  let convert : level -> Alpha_level.t tzresult =
    conv ~dst:Alpha_level.encoding ~src:encoding
end

let current_level = Alpha_services.current_level

(* TODO *)
type tezlink_rpc_context = {
  block : Tezos_shell_services.Block_services.block;
  chain : Tezos_shell_services.Chain_services.chain;
}

let wrap conv impl p q i =
  let open Lwt_result_syntax in
  let* res = impl p q i in
  let*? result = conv res in
  return result

type ('meth, 'query, 'input, 'output) protocol_service =
  ( 'meth,
    Tezos_protocol_environment.rpc_context,
    Tezos_protocol_environment.rpc_context,
    'query,
    'input,
    'output )
  Tezos_rpc.Service.t

type ('meth, 'query, 'input, 'output) tezlink_service =
  ( 'meth,
    tezlink_rpc_context,
    tezlink_rpc_context,
    'query,
    'input,
    'output )
  Tezos_rpc.Service.t

let import_service :
    (([< Resto.meth] as 'm), 'q, 'i, 'o) protocol_service ->
    ('m, 'q, 'i, 'o) tezlink_service =
 fun s -> Tezos_rpc.Service.subst0 s

let register_protocol_service ~dir ~service ~impl ~convert_output =
  Tezos_rpc.Directory.register
    dir
    (import_service service)
    (wrap convert_output impl)

let make_env (chain : Tezos_shell_services.Chain_services.chain)
    (block : Tezos_shell_services.Block_services.block) :
    tezlink_rpc_context Lwt.t =
  (* PLACEHOLDER? *)
  Format.printf
    "WE HAVE REACHED THE MAKE ENV \n block %s chain %s %!"
    (Tezos_shell_services.Block_services.to_string block)
    (Tezos_shell_services.Chain_services.to_string chain) ;
  Lwt.return {block; chain}

let impl_current_level (_context : tezlink_rpc_context)
    (_query : Level.level_query) _input : Level.level tzresult Lwt.t =
  (* TODO *)
  Lwt_result.return 42l

let helper_dir =
  let dir : tezlink_rpc_context Tezos_rpc.Directory.t =
    Tezos_rpc.Directory.empty
  in
  register_protocol_service
    ~dir
    ~service:current_level
    ~impl:impl_current_level
    ~convert_output:Level.convert

let directory_path =
  Tezos_rpc.Path.subst2
  @@ Tezos_rpc.Path.prefix
       Tezos_shell_services.Chain_services.path
       Tezos_shell_services.Block_services.path

let dir : unit Tezos_rpc.Directory.t =
  Tezos_rpc.Directory.prefix
    directory_path
    (Tezos_rpc.Directory.map
       (fun (((), chain), block) -> make_env chain block)
       helper_dir)

(*
    So, to have a rpc_context, we're going to need a Context.t
    The interface of a type registered as Context.t is defined in Environment_context
    and it contains a LOT of stuff, including a TREE representation or a partial state,
    a cache for read and write, proofs (that should not be used)
    the way it does that is by implementing a module Ops which implements the V7.S interface,
    that explains how a type t and tree are related.

    we could very probably NOT define all of that, because our need for the context is so tiny...
    so we migth be able to provide a ops that is noop and bypass everything...
    maybe...

    Tezos_rpc.Directory.register_dynamic_directory
        Tezos_rpc.Directory.empty
        (path)
        (fun (empty,rpc_context) -> rpc_context Directory.t)



    GOOD NEWS EVERYONE, maybe ?
    there might be a way to avoid rpc_context completely
    using Resto.substX which turns a (p,p * a) path into a (p2,p2 * a) path
    so that we don't need to bother with p

    see resto.mli and lib_shell/block_directory

    [subst0 p] is a path akin to [p] but with a different type for the prefix
      parameter. This is useful when declaring a service in a part of the code
      where the type of the prefix parameters are not available.


   *)
