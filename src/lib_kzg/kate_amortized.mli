open Bls

type public_parameters = {
  max_polynomial_length : int;
  shard_length : int;
  srs_g1 : Srs_g1.t;
  number_of_shards : int;
}

type preprocess

val preprocess_encoding : preprocess t

type commitment = Commitment.Single_G1.t

type proof = Commitment.Single_G1.t

val preprocess_equal : preprocess -> preprocess -> bool

val commit : public_parameters -> Poly.t -> commitment

val interpolation_poly :
  root:scalar -> domain:Domain.t -> evaluations:scalar array -> Poly.t

val preprocess_multiple_multi_reveals : public_parameters -> preprocess

val multiple_multi_reveals :
  public_parameters ->
  preprocess:preprocess ->
  coefficients:scalar array ->
  proof array

val verify_page :
  public_parameters ->
  commitment:commitment ->
  srs_point:G2.t ->
  domain:Domain.t ->
  root:scalar ->
  evaluations:scalar array ->
  proof:proof ->
  bool

val verify_shard :
  commitment:commitment ->
  commitment_remainder:commitment ->
  srs_point:G2.t ->
  domain_length:int ->
  root:scalar ->
  proof:proof ->
  pi_kzg:proof ->
  challenge_point:scalar ->
  batching_alpha:scalar ->
  eval:scalar ->
  x_g2:G2.t ->
  bool

val verify_shard_multi :
  commitment:commitment ->
  commitment_remainder_list:commitment list ->
  srs_point:G2.t ->
  domain_length:int ->
  root_list:scalar list ->
  proof_list:G1.t list ->
  pi_kzg_list:G1.t list ->
  challenge_point_list:scalar list ->
  batching_alpha:scalar ->
  eval_list:scalar list ->
  x_g2:G2.t ->
  bool
