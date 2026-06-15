# Caching parsed view kinstr — upstream item

## Context

Phase 6 (commit `a485ee3e772`) wired `Script_cache.find` into the
interpreter's `iview` instruction so the **target contract's parsed
`Ex_script`** is no longer re-elaborated on every VIEW call. That
delivered the headline win: the authenticator-contract hook's view
gas dropped from ~102 100 → ~4 100 atomic-step per manager op
(commit `a485ee3e772`'s message has the breakdown), enabling the cap
to drop from ~100 000 → 5 000 atomic-step gas
(commit `e84f9364d0b`).

But `Ex_script` only stores views in a *partially-parsed* form: the
view body sits as Micheline, and `iview` calls
`Script_ir_translator.parse_view ctxt ~elab_conf:legacy storage_type
view` on every call to turn that Micheline into typed kinstr that the
interpreter can step through. So even after Phase 6, every manager op
re-parses the view body's instruction tree.

## What's left on the table

Bench numbers from `test_bench_view_gas` in
`tezt/tests/authenticator_contract.ml` (Ed25519,
`%authenticate_manager` view, default 5 000 atomic-step cap):

| scenario                              | gas    |
|---------------------------------------|--------|
| cold cache, 1-key authenticator       | ~1 590 |
| hot cache, 1-key authenticator        | ~322   |
| hot cache, +1 key (per-key ITER)      | +0.16  |
| hot cache, 10-key authenticator       | ~324   |

The hot-cache cost (~322 gas) is dominated by `parse_view` on a
~50-instruction view body. If the parsed kinstr were cached too, the
hot path would drop to ~50–100 gas (just storage decode + ITER +
CHECK_SIGNATURE). That's a 3–6× hot-path reduction; the cap could
follow it down from 5 000 → ~2 500–3 000 atomic-step gas, lowering
the per-op fee impact from ~0.5 mutez to ~0.25 mutez.

## Implementation routes

Three options, ordered by intrusiveness:

### (a) Extend `Script_cache` to memoise parsed views

`Script_cache.cached_contract` shape grows from `(Script.t *
Ex_script)` to also carry a `view_map` of typed views.  `iview`
consults it before falling back to `parse_view`. Cache-invalidation
is comparatively easy here: views aren't mutable post-origination
(only `code` and `storage` are; views are part of `code`), so the
parsed kinstr is valid for as long as the script entry is.

Effort: high. Touches Tezos core infra used by every contract.

Benefits every VIEW caller, not just us.

### (b) Hand-roll a per-call cache in `Authenticator_contract.check_via_view`

Use `Script_cache.find` to get the parsed `Ex_script`, look up
`authenticate_manager` in `views`, call `parse_view` *once per node
session*, stash the parsed kinstr in a module-level ref / context
entry, and run subsequent calls via `Script_interpreter.Internals.kstep`
directly — bypassing `iview` entirely.

Effort: medium-high. Uses `Script_interpreter.Internals` which the
`.mli` warns is "implementation details that may change in the
future." Builds the step state manually.

Benefits only the authenticator hook.

### (c) Pre-compile the authenticator's view at protocol activation

The view body is constant across every authenticator KT1 (they share
`Authenticator_template.script`), so its parsed kinstr is identical
for everyone. Parse once during `Init_storage`, store the kinstr in
a global, reuse.

Effort: high. Cleanest in principle but the parsed kinstr's type
depends on `storage_type`, and routing the typed AST through the
protocol's deterministic state is awkward in practice (you'd be
holding a `('input, _, _, _) kinstr` whose shape is parameterised by
GADT types — not friendly to `Lazy.t` or context-cell storage).

Benefits only the authenticator hook.

## Recommendation

This is best done at the Tezos-core level (option a) as a general
improvement to `Script_cache` that the authenticator contract
benefits from along with every other contract that exposes views.
The PoC's cap stays a bit looser than it would be after that landed,
but the behaviour is unaffected; this is purely a fee-efficiency
improvement.

Options (b) and (c) buy a 3–6× gas reduction at the price of the
protocol holding a non-deterministic-looking cache or reaching into
interpreter internals. The win-to-risk ratio is poor for the PoC.

## Owner / next steps

- This note: park the topic for an upstream MR proposal to Tezos
  core.
- Until that lands, the PoC sits at cap = 5 000 atomic-step gas
  (≈ 0.5 mutez fee impact at the default 100 nanotez/gas mempool
  filter).
- The bench tezt (`test_bench_view_gas`) re-asserts that the cap
  bounds reality whenever the view body changes; a future drop in
  the cap (e.g. after option (a) lands) needs only that test
  re-run + cap update.
