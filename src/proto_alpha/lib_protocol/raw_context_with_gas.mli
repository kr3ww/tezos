(*

(* include module type of Raw_context *)

type t = Raw_context.t

type gas = Raw_context_intf.gas

type t_with_gas = t * gas

type root = t_with_gas

type local_context = Raw_context.local_context

module type T =
  Raw_context_intf.T_with_gas
    with type root := root
     and type key := Raw_context.key
     and type value := Raw_context.value
     and type tree := Raw_context.tree

include
  T
    with type t := t
     and type t_with_gas := t_with_gas
     and type local_context := local_context

val gas_level : t_with_gas -> Gas_limit_repr.t

val gas_consumed :
  since:t_with_gas -> until:t_with_gas -> Gas_limit_repr.Arith.fp

val set_gas_limit : t -> 'a Gas_limit_repr.Arith.t -> t_with_gas

val set_gas_unlimited : t -> t_with_gas

(* val remaining_operation_gas : t -> Gas_limit_repr.Arith.fp
 * 
 * val update_remaining_operation_gas : t -> Gas_limit_repr.Arith.fp -> t *)

 *)
