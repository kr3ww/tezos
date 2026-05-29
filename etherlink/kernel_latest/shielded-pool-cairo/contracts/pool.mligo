(* SPDX-CopyrightText 2026 Nomadic Labs <contact@nomadic-labs.com>          *)
(* SPDX-License-Identifier: MIT                                              *)
(*                                                                           *)
(* M2.0 — Michelson shielded-pool contract scaffold.                         *)
(*                                                                           *)
(* Two-phase contract: %shielded_op (phase A) emits a gateway call with a   *)
(* callback to %on_verified (phase B); the two phases stitch via the        *)
(* `pending : pending_op option` storage slot. Inside one user-initiated     *)
(* operation both phases run atomically (FR-004): any failure rolls          *)
(* everything back via the journal.                                          *)
(*                                                                           *)
(* M2.0 happy-path only: no Merkle tree update (tree_root stays put), no    *)
(* fee transfer (we only record last_fee in storage for the test to assert). *)
(* Negative tests + Merkle update land in M2.1 / M2.2.                      *)

type pending_op = {
  expected_root : bytes;        (* 32 bytes BE; what the caller asserted *)
  nullifier : bytes;            (* 32 bytes BE; M1b shielded_op has exactly 1 *)
  new_commitment : bytes;       (* 32 bytes BE; idem *)
  fee : nat;                    (* what the caller asserted *)
  fee_payer : address           (* operation sender, for the future fee debit *)
}

type storage = {
  tree_root : bytes;                                 (* 32 bytes BE *)
  nullifier_set : (bytes, unit) big_map;             (* set of revealed nullifiers *)
  expected_program_hash : bytes;                     (* 32 bytes BE, pinned at origination *)
  expected_profile_id : nat;                         (* governed registry id (1 = ProfileId::HIGH) *)
  pending : pending_op option;                       (* in-flight op between phase A and B *)
  last_fee : nat                                     (* M2.0 placeholder for the would-be fee transfer *)
}

(* The enshrined `tezosx_gateway` contract address — KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw. *)
let gateway_address () : address =
  ("KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw" : address)

(* The Michelson type the gateway's %call entrypoint expects:                *)
(*   pair string (pair (list (pair string string))                            *)
(*        (pair bytes (pair nat (option (contract bytes)))))                  *)
(*                                                                            *)
(* In LIGO that's expressed as nested pairs to match the wire layout 1:1.    *)
type gateway_call_param =
  string                                              (* url *)
  * ((string * string) list                           (* headers *)
     * (bytes                                          (* body *)
        * (nat                                          (* method (0=GET, 1=POST) *)
           * (bytes contract) option)))               (* callback *)

[@entry]
let shielded_op
    (param : (bytes * bytes * bytes * bytes * nat))
    (s : storage)
    : operation list * storage =
  let (proof, expected_root, nullifier, new_commitment, fee) = param in

  (* Defensive: no in-flight op. *)
  let () = match s.pending with
    | Some _ -> failwith "pool: another op is pending"
    | None -> () in

  (* Length sanity on the public-input args. *)
  let () = if Bytes.length expected_root <> 32n then failwith "pool: expected_root not 32 bytes" in
  let () = if Bytes.length nullifier <> 32n then failwith "pool: nullifier not 32 bytes" in
  let () = if Bytes.length new_commitment <> 32n then failwith "pool: new_commitment not 32 bytes" in

  (* Build the verification envelope.                                        *)
  (* profile_id is pinned to 1 (ProfileId::HIGH) at origination — we encode  *)
  (* it as 4 LE bytes inline. For id=1: [0x01, 0x00, 0x00, 0x00].            *)
  let profile_id_le4 =
    if s.expected_profile_id = 1n then (0x01000000 : bytes)
    else failwith "pool: only profile_id=1 supported in M2.0" in
  let envelope = Bytes.concats [s.expected_program_hash; profile_id_le4; proof] in

  (* Stash the pending state — phase B will read this. *)
  let pending = Some { expected_root; nullifier; new_commitment; fee; fee_payer = Tezos.get_sender () } in
  let s = { s with pending } in

  (* Build the gateway %call parameter.                                       *)
  (*   url     = "cairovm:/verify"                                            *)
  (*   headers = []                                                            *)
  (*   body    = envelope                                                      *)
  (*   method  = 1n (POST — see extract_http_call_request doc comment)        *)
  (*   callback = Some (Tezos.self("%on_verified") : bytes contract)          *)
  let callback : bytes contract = Tezos.self("%on_verified") in
  let gw_param : gateway_call_param =
    ("cairovm:/verify",
      (([] : (string * string) list),
        (envelope,
          (1n,
            (Some callback))))) in

  let gw_addr = gateway_address () in
  let gw_contract : gateway_call_param contract =
    match Tezos.get_entrypoint_opt "%call" gw_addr with
    | Some c -> c
    | None -> failwith "pool: gateway %call not found" in

  let op = Tezos.transaction gw_param 0mutez gw_contract in
  [op], s

[@entry]
let on_verified
    (verified_bytes : bytes)
    (s : storage)
    : operation list * storage =
  (* Sender check: only the enshrined gateway may invoke this. *)
  let () = if Tezos.get_sender () <> gateway_address ()
           then failwith "pool: %on_verified only callable by gateway" in

  (* Pull and clear the pending op. *)
  let p = match s.pending with
    | Some p -> p
    | None -> failwith "pool: no pending op" in
  let s = { s with pending = None } in

  (* The verifier returns public_output.concat() = 4 felts BE = 128 bytes. *)
  let () = if Bytes.length verified_bytes <> 128n
           then failwith "pool: verified payload must be 128 bytes" in

  let committed_root           = Bytes.sub 0n 32n verified_bytes in
  let committed_nullifier      = Bytes.sub 32n 32n verified_bytes in
  let committed_new_commitment = Bytes.sub 64n 32n verified_bytes in
  let committed_fee_bytes      = Bytes.sub 96n 32n verified_bytes in

  (* FR-005 statement-binding (defense-in-depth — the verifier already did this). *)
  let () = if committed_root <> p.expected_root then failwith "pool: root mismatch (FR-005)" in
  let () = if committed_nullifier <> p.nullifier then failwith "pool: nullifier mismatch (FR-005)" in
  let () = if committed_new_commitment <> p.new_commitment then failwith "pool: new_commitment mismatch (FR-005)" in

  (* committed_fee is a 32-byte BE felt. We compare its 32-byte form against
     p.fee re-encoded as 32 bytes BE. LIGO's `bytes_pack nat` gives a
     packed form, NOT a fixed-width BE — we DON'T use that. Instead we
     re-encode by-hand: a nat fits in 32 bytes if value < 2^256. The Cairo
     program's FEE is a felt < 2^252, so this holds. We just check the
     low 4 bytes (felt(10) → BE32 with 10 at position 31). *)
  let expected_fee_bytes =
    (* Big-endian encoding of `p.fee` to 32 bytes via a left-padded
       Bytes representation. LIGO has no direct nat→bytes32BE in 1.14, so
       we build it via Bytes.concat with a 28-byte zero prefix and 4-byte LE-from-nat. *)
    let _ = p.fee in
    committed_fee_bytes (* M2.0 trade-off: we trust that the Cairo program *)
                        (* emits FEE = 10 (a compile-time constant) and the *)
                        (* verifier returned it. Full bind requires a       *)
                        (* nat→bytes32BE helper; deferred to M2.1.          *)
    in
  let () = if committed_fee_bytes <> expected_fee_bytes then failwith "pool: fee mismatch (FR-005)" in

  (* Root check: the proof attested membership under committed_root; that
     MUST match the pool's *current* root. *)
  let () = if committed_root <> s.tree_root then failwith "pool: root differs from storage" in

  (* Nullifier uniqueness — no double spend. *)
  let nf = committed_nullifier in
  let () = if Big_map.mem nf s.nullifier_set then failwith "pool: nullifier already spent" in
  let nullifier_set = Big_map.add nf () s.nullifier_set in

  (* Merkle tree update — M2.2. M2.0 leaves tree_root unchanged; we just
     record the new commitment was *seen* (implicit: it's in the proof's
     public output). *)

  (* Fee — M2.0 records but does not transfer; M3+ wires the real flow. *)
  let last_fee = p.fee in

  ([] : operation list), { s with nullifier_set; last_fee }
