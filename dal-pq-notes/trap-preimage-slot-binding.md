# TODO: bind the ZODA trap preimage to the slot

## Problem

`src/lib_crypto_zodal/trap.ml` decides whether a line is a trap for attester
`pkh` as

    Blake2b-256(pkh_bin ‖ kind(1B) ‖ index(int32 LE) ‖ cells) ≤ traps_fraction · 2^256

Nothing in this preimage identifies the slot: no commitment, no published level,
no slot index. Two lines with the same position and the same cells give the
same draw in every slot. The comment in `line_preimage` says that binding the
position keeps zero lines independent. That is true inside one slot, but not
across slots.

In practice many lines are identical from slot to slot: the zero padding of any
slot that isn't full, and the dummy slots of `publish_slots_regularly`
(about 40 bytes followed by zeros). An attester whose draw is a trap on such a
line has a **permanent trap**. It abstains from that dimension every time the
line is in its assignment, which is about `k / n_bakers` of the slots.

Seen on pqnet-10-16 (2026-10-16): 8 bakers, slot_size 983040, k = 4,
traps_fraction 1/15000, thresholds 70/70. Four bakers kept skipping one fixed
dimension in 40–57% of the slots, and DAL attestation dropped to about 85%.
Computing the draws offline for the all-zero lines predicted exactly which
baker skips which dimension: baker-2 col 369, baker-3 row 363, baker-6 rows 14
and 783, baker-7 col 85.

The predictability also weakens the purpose of traps. For padding lines, a
trap can be computed before downloading anything, since the content is known.

## Proposed change

Add a slot-specific input to the preimage, for example the slot's publication
commitment (row and column roots) or `(published_level, slot_index)`:

    Blake2b-256(pkh_bin ‖ slot_binding ‖ kind ‖ index ‖ cells)

The commitment is the better choice. It is known to every attester, and it is
only fixed once the producer has committed to the content.

## Where

- `lib_crypto_zodal/trap.ml`: `line_preimage` and `line_is_trap` need a new
  argument.
- `lib_zodal_node/attestable.ml`: `dimension_has_trap` must pass it. The
  `slot_id` and the publication bundle are already in scope there.
- `lib_zodal_node/accuser.ml`: the denunciation construction must pass it too.
- The protocol-side denunciation check must use the same layout. This change is
  protocol-visible, so it only applies to a new network or protocol.
- Tests: add a regression test showing that a zero line with the same position
  and pkh gives independent draws in two slots with different commitments.

## Related

The dummy-slot content was changed to a header followed by pseudorandom fill
(`publish_dummy_slot` in `lib_zodal_node/daemon.ml`). That avoids the problem
for the test producer only, not for real slots with padding. Even for the test
producer it only works when `slot_size` fills the n×n data square exactly
(61440, 245760, 983040). Otherwise, for example at 380832, the cryptobox
zero-pads the rest of the square itself, and those lines repeat from slot to
slot whatever the content.
