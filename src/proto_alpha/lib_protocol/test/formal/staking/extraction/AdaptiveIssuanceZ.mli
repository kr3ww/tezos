
type comparison =
| Eq
| Lt
| Gt

module Pos :
 sig
  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add_carry : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val compare_cont :
    comparison -> Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool
 end

module Coq_Pos :
 sig
  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add_carry : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int
 end

module Z :
 sig
  val double : Big_int_Z.big_int -> Big_int_Z.big_int

  val succ_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pos_sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val opp : Big_int_Z.big_int -> Big_int_Z.big_int

  val sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val leb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool
 end

type adaptive_rewards_params = { ai_initial_period : Big_int_Z.big_int;
                                 ai_transition_period : Big_int_Z.big_int;
                                 ai_issuance_ratio_initial_min : Q.t;
                                 ai_issuance_ratio_initial_max : Q.t;
                                 ai_issuance_ratio_final_min : Q.t;
                                 ai_issuance_ratio_final_max : Q.t }

val truncate_reward_coeff : Q.t -> Q.t -> Q.t -> Q.t

val compute_extremum :
  Big_int_Z.big_int option -> Big_int_Z.big_int -> Big_int_Z.big_int ->
  Big_int_Z.big_int -> Q.t -> Q.t -> Q.t

val compute_min :
  adaptive_rewards_params -> Big_int_Z.big_int option -> Big_int_Z.big_int ->
  Q.t

val dyn_max : Q.t -> Q.t

val compute_max :
  adaptive_rewards_params -> Big_int_Z.big_int option -> Big_int_Z.big_int ->
  Q.t -> Q.t -> Q.t

val compute_reward_coeff_ratio_without_bonus : Q.t -> Q.t -> Q.t -> Q.t

val ai_coefficient_static :
  adaptive_rewards_params -> Big_int_Z.big_int option -> Big_int_Z.big_int ->
  Q.t -> Q.t

val compute_bonus :
  Q.t -> Big_int_Z.big_int -> Q.t -> Q.t -> Q.t -> Q.t -> Q.t -> Q.t -> Q.t
  -> Q.t

val compute_coeff : Q.t -> Q.t -> Q.t -> Q.t -> Q.t -> Q.t -> Q.t

val ai_coefficient_full :
  adaptive_rewards_params -> Big_int_Z.big_int option -> Big_int_Z.big_int ->
  Q.t -> Q.t -> Q.t -> Q.t -> Q.t
