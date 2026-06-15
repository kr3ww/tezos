# Authenticator dispatch — design choice

Companion note to `poc-vs-sa-v1-differences.md` and
`stateful-addresses-v1-draft.md`. Records the design decision for the
runtime dispatch refactor that landed SA-V1 item 9: the protocol's
view-dispatch and admin-entrypoint paths read authenticator state from
`Storage.Authenticator` directly (no KT1 indirection). The commits
that landed this work — `8145c78176` (C2a, dual-write storage prep),
`ff97cad81d` (C2b.1, broaden the loader), `baf1fe0e71` (C2b.2, switch
dispatch), `ebb057a089` (C2b-cleanup, drop legacy origination) — are
referenced by their internal stage labels below.

## Decision

**Option C — extend `Contract_storage.get_script` and `Script_cache` to
accept `Contract.t` (Implicit and Originated) and dispatch by address
kind.** For Implicit destinations, the loader consults the
`Storage.Authenticator` namespace (added in C2a). Both
`Script_interpreter.iview` (view dispatch) and
`apply_transaction_to_smart_contract` (admin-entrypoint dispatch)
automatically pick up implicit-attached scripts through the unified
loader; neither needs an SA-V1-specific branch.

For `step_constants.self : Contract_hash.t` — which has no natural value
when the running script lives at an implicit address — **sub-option (iii)**:
the authenticator template is audited to not use `SELF` /
`SELF_ADDRESS`; the runtime passes a sentinel `Contract_hash.zero` (or
similar) and the value is structurally unreachable from the template
body.

## Why C over the alternatives considered

The choice was between three structurally-different shapes (a fourth,
"don't do C2b at all," fell out because items 1, 2, 3 of SA-V1 §3
require the runtime / addressing properties C2b delivers — see
`poc-vs-sa-v1-differences.md` for the property breakdown):

### Option A — extend `Script_interpreter.iview`

Add a parallel branch in the `iview` opcode handler that, when the
target address is `Implicit pkh`, looks up `Storage.Authenticator` and
runs the named view. The synthetic viewer script keeps using the
Michelson `VIEW` opcode; only the pushed address changes from KT1 to
implicit pkh.

**Why not.** Puts protocol-feature-specific knowledge
(`Storage.Authenticator` is an SA-V1 concept) into the Michelson
runtime. Future work in this area — SA-V2 with a second template,
item 6 counterfactual `tzx` addresses, cross-VM addresses under
Tezos X — would each accrete another branch inside `iview`. The
obvious end-state refactor is "move this out of the runtime and
generalise" — i.e., Option C. Doing A now means undoing it later.

Also: admin-entrypoint dispatch in `apply.ml` would need its own
parallel script-loading code, so A would leave two dispatch sites that
both load from `Storage.Authenticator` and have to stay in sync.

### Option B — bypass `VIEW`; new public `Script_interpreter` API

Drop the synthetic-viewer-script pattern at the authenticator
dispatch site. In `Authenticator_contract.check_via_view`, load
`Storage.Authenticator.{Code,Storage}` directly, expand constants,
parse via `Script_ir_translator.parse_script` to get an `Ex_script`,
locate the `Lambda` implementation's named view, typecheck via
`parse_view`, then run the view body's `kinstr` via a *new public*
`Script_interpreter.execute_view_body :
  ctxt -> step_constants -> Ex_script -> name:string ->
  input:Micheline.expr -> input_ty -> output_ty -> result`
entry point. The new API would also let `/run_script_view`
(`src/proto_alpha/lib_plugin/RPC.ml:1968`) simplify away its own
synthetic-viewer construction.

**Properties.** Clean separation: the Michelson runtime gains a
genuinely-general primitive ("execute a named view on a parsed script
with given inputs"); SA-V1-specific dispatch stays in
`Authenticator_contract`. The `VIEW` opcode stays untouched — its
semantics are unchanged for code that lives in the wild. Caching for
implicit-attached scripts is on us (add a parallel
`Authenticator pkh` cache key or skip).

For admin-entrypoint dispatch, B would add a new
`Authenticator_contract.apply_admin_entrypoint` that mirrors
`apply_transaction_to_smart_contract` but loads from
`Storage.Authenticator` and persists back there. Two related
helpers (`check_via_view` and `apply_admin_entrypoint`) co-located in
the same module.

**Why not (over C).** B is the cleanest *scoped-to-authenticator*
choice — it doesn't commit to a Tezos-wide architectural principle
about "addresses can carry scripts." But the SA-V1 spec (and the
broader Tezos X / Canonical Rollup direction) implies exactly that
principle: an account's address is the addressable identity, and the
script (or kernel, or wasm, or whatever) is what lives at it.
Committing to that principle now — i.e., teaching the script loader
to understand it — produces an end state that matches the design
vision and doesn't have to be revisited. B is a valid fallback if C's
`Script_cache` refactor proves too invasive, but it leaves the
"loader knows about all script-bearing address kinds" abstraction
un-built.

If implementation reveals C is heavier than budgeted, falling back
to B is a clean retreat. The reverse — landing B and then later
generalising to C — would require renaming or deprecating the
B-introduced API.

### Option C (chosen)

Extend `Contract_storage.get_script` to take `Contract.t` instead of
`Contract_hash.t`; for Originated KT1, existing behaviour (read
`Storage.Contract.{Code,Storage}`); for Implicit pkh, read
`Storage.Authenticator.{Code,Storage}`. Mirror the broadening in
`Script_cache` so the cache works for both kinds via the same
`identifier_of_contract` / `contract_of_identifier` pair (the
identifier is just `Contract.to_b58check`).

After the loader change, `Script_interpreter.iview`'s Implicit branch
stops returning `None` unconditionally — it falls through to the same
`Script_cache.find` path the Originated branch uses today; the unified
loader does the rest. `apply_transaction_to_smart_contract` similarly
accepts `Contract.t`, so apply.ml's `Transaction { destination =
Implicit pkh; entrypoint }` arm can fall through to it for
non-reserved entrypoints when the authenticator is installed.

Cost: signature changes in `Contract_storage.get_script` and
`Script_cache.{find, ...}` ripple through callers. Each callsite needs
a `Contract.Originated kt1` wrap (or accepts the new `Contract.t`
directly). Risk concentrated in `Script_cache`'s typed-cache machinery
(`Cache.register_exn`, `value_of_identifier`).

## Sub-questions resolved alongside the option choice

- **Storage key for `Storage.Authenticator`**: `Implicit_hash.t`
  (= `Public_key_hash | Tzx_id`). Keeps the PoC's `Tzx_reveal` / tzx
  support intact without forcing item 6 into scope. Tzx_id installs
  are blocked at the `pkh_of_implicit_hash_when_pkh_backed` step in
  `install_at_implicit`, matching the existing PoC posture.

- **Admin-entrypoint dispatch in `apply.ml`**: generic predicate
  (`Storage.Authenticator.Code.mem`), not a hardcoded list of admin
  entrypoint names. Future template versions (e.g., a v2 KeyRing with
  `weighted_add_key`) need zero `apply.ml` changes.

- **RPC `/contracts/<pkh>/authenticator_contract` after C2b**: returns
  `Some pkh` (identity-collapsed) when an authenticator is installed,
  `None` otherwise. Preserves the RPC's shape (`Contract_hash.t
  option`) for indexers; the value semantically becomes "the address
  where the authenticator's state lives," which is just the implicit
  pkh.

- **`apply_results` for install**: the `Internal_origination_result`
  field is dropped. The Reveal's existing `Old_reveal_result
  {consumed_gas}` / `Tzx_reveal_result {consumed_gas}` captures
  everything — the install is a storage side-effect of Reveal, not a
  separate logical step (matches SA-V1 §3.5 step 7).

- **`step_constants.self` for implicit-attached scripts**: sentinel
  (`Contract_hash.zero` or similar). The authenticator template is
  audited to not use `SELF` / `SELF_ADDRESS`, so the value is
  unreachable. A regression test pinning the template hash + a grep
  in the template source keeps the audit honest.

- **C4 (delete `Manager[pkh]` on install)**: deferred to a follow-up
  commit after C2b. Requires `Contract_manager_storage` readers
  (`is_manager_key_revealed`, `reveal_manager_key`, `get_manager_key`)
  to consult the authenticator first — dropping the slot without that
  redirection makes every account look unrevealed and triggers
  cascading Reveal-then-fail errors (verified empirically while
  attempting C4 alongside C3; see the C3 commit message for the
  trace).

## Sub-commit structure for C2b

1. **C2b.1** — refactor `Contract_storage.get_script` and
   `Script_cache` to take `Contract.t`; add the Implicit dispatch
   reading from `Storage.Authenticator`. Behaviour-neutral at this
   boundary because no existing caller passes Implicit destinations.

2. **C2b.2** — switch authenticator view dispatch (push implicit pkh
   instead of KT1 in `make_viewer_script`) and add the apply.ml admin
   fallback for non-reserved entrypoints to installed implicit
   destinations. Drop the legacy KT1 origination in
   `install_at_implicit` (was `Authenticator_origination.originate`).
   Drop `Storage.Contract.Authenticator_contract` namespace. Update
   RPC plugin endpoints. Drop the `Internal_origination_result` from
   the install receipt. Rewrite ~5 Tezt scenarios.

C2b.1 lands as a clean API refactor independent of SA-V1; C2b.2 is the
SA-V1-specific behaviour flip. The Tezt suite stays green at each
commit boundary.
