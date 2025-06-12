(** copy/pasted/modified from protocol : [Delegate_sampler_state]  *)

(* [init_random_state] initialize a random sequence drawing state
   that's unique for a given (seed, level, index) triple. Elements
   from this sequence are drawn using [take_int64], updating the
   state for the next draw. The initial state is the Blake2b hash of
   the three randomness sources, and an offset set to zero
   (indicating that zero bits of randomness have been
   consumed). When drawing random elements, bits are extracted from
   the state until exhaustion (256 bits), at which point the state
   is rehashed and the offset reset to 0. *)

open Tezos_protocol_022_PsRiotum.Protocol
open Tezos_protocol_022_PsRiotum.Environment

let init_random_state seed level index =
  ( Raw_hashes.blake2b
      (Data_encoding.Binary.to_bytes_exn
         Data_encoding.(tup3 Seed_repr.seed_encoding int32 int32)
         (seed, level.Level_repr.cycle_position, Int32.of_int index)),
    0 )

let take_int64 bound state =
  let drop_if_over =
    (* This function draws random values in [0-(bound-1)] by drawing
       in [0-(2^63-1)] (64-bit) and computing the value modulo
       [bound]. For the application of [mod bound] to preserve
       uniformity, the input space must be of the form
       [0-(n*bound-1)]. We enforce this by rejecting 64-bit samples
       above this limit (in which case, we draw a new 64-sample from
       the sequence and try again). *)
    Int64.sub Int64.max_int (Int64.rem Int64.max_int bound)
  in
  let rec loop (bytes, n) =
    let consumed_bytes = 8 in
    let state_size = Bytes.length bytes in
    if Compare.Int.(n > state_size - consumed_bytes) then
      loop (Raw_hashes.blake2b bytes, 0)
    else
      let r = TzEndian.get_int64 bytes n in
      (* The absolute value of min_int is min_int.  Also, every
         positive integer is represented twice (positive and negative),
         but zero is only represented once.  We fix both problems at
         once. *)
      let r = if Compare.Int64.(r = Int64.min_int) then 0L else Int64.abs r in
      if Compare.Int64.(r >= drop_if_over) then loop (bytes, n + consumed_bytes)
      else
        let v = Int64.rem r bound in
        (v, (bytes, n + consumed_bytes))
  in
  loop state

let owner ~sampler_state ~seed ~level ~slot =
  let offset = slot in
  let open Lwt_result_syntax in
  let sample ~int_bound ~mass_bound =
    let state = init_random_state seed level offset in
    let i, state = take_int64 (Int64.of_int int_bound) state in
    let elt, _ = take_int64 mass_bound state in
    (Int64.to_int i, elt)
  in
  let pk = Sampler.sample sampler_state sample in
  return pk
