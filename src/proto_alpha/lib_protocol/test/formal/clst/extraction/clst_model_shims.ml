(** Clst_model_shims — Arithmetic shims for Rocq-extracted code.

    Maps Rocq [Z] operations to [Int64] operations.
    All CLST values fit in int64 (mutez scale, max ~9.2 * 10^18). *)

(** Z arithmetic *)
let z_add = Int64.add
let z_sub = Int64.sub
let z_mul = Int64.mul
let z_div = Int64.div
let z_mod = Int64.rem
let z_leb a b = Int64.compare a b <= 0
let z_ltb a b = Int64.compare a b < 0
let z_gtb a b = Int64.compare a b > 0
let z_eqb a b = Int64.equal a b

(** Z comparison -> int (matching extraction of [comparison]) *)
let z_compare a b = Int64.compare a b

(** Z case analysis: Z0, Zpos p, Zneg p *)
let z_case fZ0 fZpos fZneg z =
  let c = Int64.compare z 0L in
  if c = 0 then fZ0 ()
  else if c > 0 then fZpos z
  else fZneg (Int64.neg z)

(** Positive case analysis: xI p, xO p, xH *)
let pos_succ_double p = Int64.add (Int64.mul 2L p) 1L
let pos_double p = Int64.mul 2L p

let pos_case fxI fxO fxH p =
  if p = 1L then fxH ()
  else if Int64.rem p 2L = 0L then fxO (Int64.div p 2L)
  else fxI (Int64.div p 2L)
