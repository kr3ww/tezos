type t = Time.Protocol.t

val to_rlp : t -> Rlp.item

val of_rlp : Rlp.item -> t
