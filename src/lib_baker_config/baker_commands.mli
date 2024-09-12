open Client_context

type command = full Tezos_clic.command

type network = [`Mainnet | `Testnet]

exception Version_not_found

val register : Protocol_hash.t -> (network option -> command list) -> unit

val commands_for_version : Protocol_hash.t -> network option -> command list

val get_versions :
  unit -> (Protocol_hash.t * (network option -> command list)) Seq.t
