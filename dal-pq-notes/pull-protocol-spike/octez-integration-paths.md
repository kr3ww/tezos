# Pull-protocol integration paths for the DAL node (Octez)

> ℹ️ **Point-in-time research input.** Code-scoping dossier for the spike. It
> weighs two candidate paths (new transport req/resp vs. `lib_requester`); the
> outcome is settled in [recommendation.md](recommendation.md) — **D4** = the
> transport-arm wrapper, **D3** = a **bespoke** fetch engine (not `lib_requester`,
> settled by the prototype). Where this doc says "candidate / lean," the decision
> record supersedes it; the file:line scoping below remains accurate.

Scoping dossier for adding a REQUEST/RESPONSE (targeted peer-pull) protocol to the
DAL node, so that ZODA per-line repair can fetch specific cells/lines/shards from
specific peers. Today the DAL node is **gossipsub push-only**: there is no
targeted peer-to-peer pull.

All paths below are grounded in `file:line` references against this repo
(`/home/eugen/git/_branches/zodal`). Two candidate paths are scoped:

- **Path 1** — add new `Request_*`/`Response_*` variants to the *existing* DAL
  gossipsub transport message type.
- **Path 2** — reuse `src/lib_requester/` (the generic fetch/notify/backoff
  scheduler) behind a DAL adapter.

---

## 0. Background: how the DAL node moves data today

### 0.1 Push-only gossipsub

The DAL transport carries a single P2P message variant, defined by the gossipsub
*Worker* functor in `src/lib_gossipsub/gossipsub_intf.ml:1175-1183`:

```ocaml
type p2p_message =
  | Graft of {topic}
  | Prune of {topic; px; backoff}
  | IHave of {topic; message_ids}
  | IWant of {message_ids}
  | Subscribe of {topic}
  | Unsubscribe of {topic}
  | Message_with_header of message_with_header   (* a "full message" = a shard *)
  | Ping
```

The wire encoding (tags `0x10`..`0x16`) lives in
`src/lib_dal_node/gossipsub/transport_layer_interface.ml:52-142`. There is **no**
request/response variant. `IHave`/`IWant` are gossip *hints* internal to the
automaton — they advertise/ask for `message_id`s within the mesh; they are not a
caller-driven targeted pull and the application layer never issues them directly.

### 0.2 The only non-gossip way to obtain missing data: backup URI

When a node lacks a slot's data it does **not** ask peers; it reads from a
configured backup location in `src/lib_dal_node/slot_manager.ml`:

- `fetch_slot_from_backup_uri` (`slot_manager.ml:297-378`) dispatches on the URI
  scheme: `file://` reads a local file (`:315-339`); `http`/`https` does a
  `Cohttp_lwt_unix.Client.get` (`:340-378`).
- `try_fetch_slot_from_backup` (`slot_manager.ml:382`) wraps it, then
  reconstructs shards via `read_minimal_shards_for_reconstruction`
  (`slot_manager.ml:194`) / erasure decoding.

This is operator-provisioned redundancy (an HTTP mirror), **not** a peer-to-peer
pull. Confirmed: `grep -rln requester src/lib_dal_node*` returns **nothing** —
the DAL node does not use `lib_requester` at all.

### 0.3 Custodian discovery — what the node knows about "who holds what"

Two independent sources:

1. **L1 committee assignment (pkh → shard indices).** The committee is
   `(shard_indexes * tb_attestation_slot) Signature.Public_key_hash.Map.t`
   (`src/lib_dal_node/committee_cache.mli:39-40`). Fetched/cached per level via
   `Node_context.fetch_committees ctxt ~level`
   (`src/lib_dal_node/node_context.mli:237-238`) and
   `fetch_assigned_shard_indices ... ~pkh` (`node_context.mli:219`). So the node
   can compute **which delegate (pkh) is assigned which shard indices** at a
   level. Topic = `{slot_index; pkh}` (`types.mli:70`), Message_id =
   `{commitment; level; slot_index; shard_index; pkh}` (`types.mli:92-98`), so a
   target shard/row maps deterministically to a Topic.

2. **Topic → connected peers (pkh-topic → peer_id).** The gossipsub worker
   tracks, per topic, which connected peers are subscribed:
   `Introspection.Connections.peers_per_topic_map`, surfaced by
   `Node_context...get_topics_peers` (`src/lib_dal_node/node_context.ml:491-505`)
   and `get_slot_indexes_peers` (`node_context.ml:519-545`). These return
   `(Topic.t * Types.Peer.t list)` / `(slot_index * Peer.t list)`.
   `Types.Peer.t = {maybe_reachable_point; peer_id}`
   (`transport_layer_interface.ml:30,37-42`).

**Key gap:** there is **no direct `pkh → peer_id` table.** The discovery chain is
`target shard → Topic{slot_index;pkh} → peers_per_topic_map → Peer.t (peer_id)`.
The mapping is only as good as the mesh: a peer must be *connected and subscribed*
to that topic to be discoverable. A pkh whose custodian is not in our mesh for
that topic is invisible. For ZODA per-line repair this is usually fine (we repair
from peers we already mesh with), but it is a real constraint to note.

### 0.4 Targeted send already exists at the transport level

Although the *protocol* is push-only, the *transport* already routes per-peer.
`gs_callback_worker.ml:118-145` handles `Out_message {to_peer; p2p_message}` by
`P2p.find_connection_by_peer_id state.p2p_layer to_peer.peer_id`
(`gs_callback_worker.ml:124-125`) then `P2p.send state.p2p_layer conn p2p_message`
(`gs_callback_worker.ml:140`). `P2p.send` (`src/lib_p2p/p2p.mli:280-284`) enqueues
to a *specific* connection. So **targeted, peer-addressed delivery is a solved
problem**; what's missing is a request↔response *correlation* layer on top.

### 0.5 The single inbound demux point

All inbound transport messages arrive on **one shared queue**:
`transport_layer_inputs_handler` (`gs_transport_connection.ml:119-133`) loops
`P2p.recv_any p2p_layer` (`p2p.mli:274-276`) and feeds *every* message into the GS
worker via `Worker.p2p_input` (`gs_transport_connection.ml:130`). It also derives
the sender `Types.Peer.t` from the connection (`peer_of_connection`,
`gs_transport_connection.ml:31-46`). Any new message kind on this transport must
be demultiplexed **here** before/instead of being handed to the GS automaton — the
automaton will not understand `Request_*`/`Response_*` variants.

---

## Path 1 — new req/resp variants on the existing DAL gossipsub transport

### Idea
Extend the `p2p_message` type with `Request_shards`/`Response_shards`
(or per-line/per-cell granularity) variants, route them with the existing
`Out_message` → `P2p.send` machinery, and demux responses out of the shared
inbound loop into an in-flight request map.

### Where each change lands

1. **The variant type is defined in the gossipsub *library*, not the DAL node:**
   `src/lib_gossipsub/gossipsub_intf.ml:1175-1183` (and the implementation in
   `gossipsub_worker.ml:179`). This is the first friction point — `p2p_message`
   is the gossipsub automaton's message type, shared by all gossipsub users. You
   **cannot** add DAL-specific `Request_*` arms there without polluting the
   generic library and forcing the automaton to handle them. Two sub-options:
   - **1a.** Add the variants to the generic `p2p_message` and teach the automaton
     to pass them through untouched (intrusive to a shared lib; bad).
   - **1b.** Define a *separate* DAL-only message type and a *second* logical
     channel multiplexed over the same `P2p.t`. But the `P2p.t` is instantiated
     with exactly one `'msg` type (= `p2p_message`,
     `gs_callback_worker.ml:55-58`), so "separate type" still means widening the
     single `'msg` carried by the transport. In practice this becomes: wrap the
     transport `'msg` in `Gossip of p2p_message | Dal_pull of dal_pull_message`.
     That touches the `'msg` type the whole DAL P2p stack is parameterised on.

2. **Wire encoding:** add cases (new tags `0x17`, `0x18`, …) in
   `transport_layer_interface.ml:52-142` (`p2p_message_app_encoding`) and the
   pretty-printer `pp_p2p_message` (`:162-200`). Bumping the message set is a
   **network-version / `Distributed_db_version`** change
   (`transport_layer_interface.ml:202-220`) — backward-compat / negotiation
   concern across the DAL network.

3. **Inbound demux (net-new logic):** in `transport_layer_inputs_handler`
   (`gs_transport_connection.ml:119-133`) intercept `Request_*`/`Response_*`
   *before* `Worker.p2p_input`. A `Request_*` must be served (read shard from
   `Store.Shards`, send a `Response_*`); a `Response_*` must resolve a pending
   request keyed by `(from_peer, request_id/key)`.

4. **Outbound:** reuse `Out_message`-style sends. Either push through the existing
   `gs_callback_worker` `Out_message` handler (`gs_callback_worker.ml:122-145`),
   or call `P2p.find_connection_by_peer_id` + `P2p.send` directly from a new
   DAL pull module. The latter is cleaner (keeps gossip and pull separate).

5. **Activation wiring:** the hooks are activated in `daemon.ml:347-351`
   (`Gossipsub.Transport_layer_hooks.activate ... ~app_out_callback ~app_in_callback`,
   declared in `gossipsub.mli:204-215`). A pull subsystem would need a parallel
   activation entry (a new loop + handler set passed alongside the GS hooks),
   started in the same `Lwt.pick` as the existing loops
   (`gs_transport_connection.ml:171-178`).

### What the transport gives you for free
- **Routing / connections:** `P2p.find_connection_by_peer_id` + `P2p.send`
  (`gs_callback_worker.ml:124,140`; `p2p.mli:280`) — targeted delivery to a
  `peer_id`. Connection lifecycle, handshake, banning, ACLs all reused
  (`gossipsub.mli:87-199`).
- **Sender identity:** `peer_of_connection` (`gs_transport_connection.ml:31-46`)
  already attaches the sending `Types.Peer.t` to every inbound message.
- **Custodian discovery:** `peers_per_topic_map` via
  `node_context.ml:491-545` (see §0.3).

### What is strictly net-new
- **Request↔response correlation:** an in-flight map keyed by request id (or by
  `key = (slot_id, shard_index)`), per-peer. This does **not** exist anywhere on
  the gossipsub path — gossipsub is fire-and-forget.
- **Timeouts / retries / peer fan-out / backoff:** none of this exists for pull;
  must be written from scratch (or borrowed — which is exactly what Path 2 gives).
- **A request-server handler** (answer incoming `Request_*` from local store).
- **Message-set version bump** and its compatibility handling.
- **Bounding / DoS protection** on request volume (the existing FIXME at
  `transport_layer_interface.ml:49-51` about bounding lists already applies, and
  a request flood is a new attack surface).

### Effort: **Medium-High.**
The intrusive part is widening the transport `'msg` type that is owned by the
generic `lib_gossipsub` and threaded through the whole DAL P2p instantiation
(`gs_callback_worker.ml:55-58`, `transport_layer_interface.ml`), plus a
network-version bump. The correlation/timeout/retry state machine is also
non-trivial and would essentially re-implement `lib_requester`.

### Pros
- Single transport, single connection pool — no second socket/handshake.
- Reuses targeted `P2p.send` and the peers-per-topic discovery directly.
- Full control over wire format (can carry ZODA-specific cell/line addressing).

### Cons
- Touches the shared `lib_gossipsub` message type, or forces a wrapper `'msg`
  type across the entire DAL P2p stack — invasive, affects a frozen-ish lib.
- Network-version bump + cross-version compatibility.
- Re-implements correlation/timeout/backoff that `lib_requester` already has.

---

## Path 2 — adapt `src/lib_requester/`

### What the library is

`lib_requester` is a **generic read-through fetch service with a built-in request
scheduler**. Two interfaces in `requester.mli`:

- **`REQUESTER`** (restricted, for callers) — `requester.mli:62-123`:
  - `known`, `read`, `read_opt`, `inject` (`:76-94`)
  - `fetch t ?peer ?timeout key param : value tzresult Lwt.t` (`:111-117`) — the
    core call. Looks up memory → disk; if missing and not pending, **schedules a
    network request and blocks** until notified. `?peer` biases which peer is
    queried; multiple `fetch`es with different peers let the scheduler pick.
  - `clear_or_cancel` (`:122`), errors `Missing_data | Canceled | Timeout`
    (`:78-82`).
- **`FULL_REQUESTER`** (for the owner/notifier) — `requester.mli:125-176`:
  adds `pending`, `watch`, **`notify t peer key notified_value`** (`:152`),
  `create` (`:168-173`), `shutdown`. The notifying component (a loop reading
  inbound network messages) calls `notify` to deliver a received value.

Built by the `Make` functor (`requester.mli:266-279`) from five inputs:
`HASH` (key), `DISK_TABLE` (persistent store), `MEMORY_TABLE` (cache),
**`REQUEST`** (the network sender), **`PROBE`** (validation).

### The REQUEST interface — the only network coupling

`requester.mli:215-232`:
```ocaml
module type REQUEST = sig
  type key
  type param
  val initial_delay : Time.System.Span.t          (* base retry delay *)
  val active : param -> P2p_peer.Set.t            (* peers eligible to be asked *)
  val send : param -> P2p_peer.Id.t -> key list -> unit   (* fire a request *)
end
```
`send` is **completely abstract** — it is just "given a peer id and some keys,
emit a request somehow." The library never touches a socket itself.

### Fetch / notify / timeout / backoff behaviour (from `requester.ml`)

The scheduler (`Make_request_scheduler`, `requester.ml`) runs as an
`Lwt_utils.worker` (`requester.ml:513-518`). Per-key pending state holds
`{unrequested_peers; requested_peers; next_request; delay}`
(`requester.ml:224-227`). On each timeout tick (`requester.ml:380-497`):
- recomputes `active_peers = Request.active param` (`:382`);
- for each due key, picks a peer — preferring an *unrequested* active peer, else
  a previously-requested one, else a random active peer
  (`requester.ml:426-456`);
- **exponential backoff ×1.5**: `delay = Time.System.Span.multiply_exn 1.5 delay`
  (`requester.ml:465`), initial `Request.initial_delay` (`requester.ml:315`);
- batches keys per chosen peer and calls `Request.send param peer keys`
  (`requester.ml:488`).
`notify` (signature `requester.mli:152`) validates the received value through
`Probe.probe` and wakes the blocked `fetch`. Timeout/cancel resolve `fetch` with
`Timeout`/`Canceled`.

So **fan-out across peers, retry, backoff, batching, timeout, dedup of concurrent
fetches, and read-through caching all already exist.**

### Dependencies / coupling — is it usable standalone?

`src/lib_requester/dune` libraries:
`octez-shell-libs.shell-services`, `octez-libs.base`, `octez-libs.stdlib-unix`,
`octez-libs.octez-profiler`, `lwt-watcher`.

- **No `lib_p2p` dependency**, **no `Distributed_db`**, **no L1 shell logic.**
- The only "p2p" surface is the *types* `P2p_peer.Id.t` / `P2p_peer.Set.t`
  (`requester.mli:113,152,227,231`), which come from `octez-libs.base`, not from
  the p2p networking lib. These are exactly the ids the DAL node already uses
  (`Types.Peer.t.peer_id`, `transport_layer_interface.ml:30`).
- `shell-services` is pulled in for `Time.System` and event types; it is a
  leaf-ish services lib, not the shell node.

**Verdict: yes, usable standalone by the DAL node.** The DAL node already links
shell-services-style deps; adding `octez-shell-libs.requester` to
`src/lib_dal_node/dune` is mechanically trivial.

### The canonical adapter to copy: `distributed_db_requester`

`src/lib_shell/distributed_db_requester.ml` shows the intended usage pattern:
- `request_param = {p2p; data; active; send}` (`:29-34`) — note `active` and
  `send` are **injected closures**, so the library stays p2p-agnostic.
- `Request.send` just forges a wire message and calls the injected
  `state.send gid msg` (`:82-99`); the message is a request variant in the DDB's
  own `Message.t` (`Get_operations`, `Get_block_headers`, …).
- A **separate reader** (the DDB `P2p_reader`) receives the matching `Operation`/
  `Block_header` responses off the wire and calls `Requester.notify`. The
  requester does **not** read responses itself.

This makes explicit the division of labour: **`lib_requester` owns scheduling;
the integrator owns one request-message arm, one response-message arm, and the
reader loop that calls `notify`.**

### What a DAL adapter entails (net-new, but small and well-contained)

1. **`HASH` / key type:** `cell/line/shard as key`, e.g.
   `key = {slot_id : Types.slot_id; shard_index : int}` (or a ZODA line/cell
   coordinate). Needs `name`, `encoding`, `pp` (`requester.mli:256-264`). Trivial
   from existing `Types.Slot_id` (`types.mli:44`) + index.
2. **`DISK_TABLE`:** wrap the existing shard store — `Store.Shards.read_opt` /
   `known` (already used in `daemon.ml:124,142`). `known`/`read`/`read_opt`
   (`requester.mli:178-190`).
3. **`MEMORY_TABLE`:** a `Hashtbl.SeededS` over the key (standard, copy from DDB).
4. **`REQUEST`** — the only network glue:
   - `active param` = the set of `peer_id`s that can serve the target topic,
     computed from `peers_per_topic_map` / `get_slot_indexes_peers`
     (`node_context.ml:491-545`) intersected with the L1 committee for that pkh
     (§0.3).
   - `send param peer keys` = forge a `Request_shards` message and deliver it via
     `P2p.find_connection_by_peer_id` + `P2p.send`
     (`gs_callback_worker.ml:124,140`) — **but this still requires a request
     message arm on the transport `'msg`** (the same widening as Path 1, step 1).
5. **`PROBE`:** validate a received shard against the expected
   commitment/`message_id` — reuse the existing shard validation hook
   (`Message_validation.gossipsub_app_messages_validation`, wired at
   `daemon.ml:780`, and the GS validate hook `gossipsub.mli:65-82`).
6. **Reader → `notify`:** intercept the `Response_shards` arm in
   `transport_layer_inputs_handler` (`gs_transport_connection.ml:119-133`) and
   call `Requester.notify t from_peer key shard`.

### What is reused vs net-new

- **Reused (free from the lib):** the entire scheduler — fan-out, peer selection
  (`requester.ml:426-456`), ×1.5 backoff (`:465`), timeout (`fetch ?timeout`,
  `requester.mli:111-117`), retry, dedup, read-through cache, `notify`/`probe`
  validation flow.
- **Net-new (the adapter):** five small functor inputs above + the
  request/response *wire* arms + the demux/notify line in the inbound loop. The
  request/response wire arms and the version bump are **the same transport-level
  work as Path 1** — Path 2 does not avoid it, it just *avoids re-implementing the
  scheduler*.

### Effort: **Low-Medium.**
The scheduler — the hard part — is done. Remaining work is the (shared with
Path 1) transport message arms + a thin functor instantiation. Net new OCaml is
modest and pattern-matches an in-tree example (`distributed_db_requester.ml`).

### Pros
- Battle-tested fan-out/backoff/timeout/dedup/caching for free.
- No coupling to L1 shell or `Distributed_db`; clean standalone use.
- Mirrors an existing, reviewed pattern (`distributed_db_requester.ml`).
- Validation (`PROBE`) is a first-class hook → easy to plug shard validation.

### Cons
- Key model is **one value per key**; ZODA "fetch a whole line/column of cells"
  may need either many keys (one per cell) or a composite key whose value is the
  line — the latter requires care in `DISK_TABLE`/`PROBE`.
- `active`/`send`/notify must still be wired to a **new transport message arm**
  (the unavoidable shared cost with Path 1) — the requester does not give you a
  wire protocol, only the scheduling brain.
- Peer selection inside the scheduler is *random among active* (`requester.ml:436`);
  ZODA may want **deterministic, custodian-targeted** selection. `?peer` on
  `fetch` biases but the scheduler can still fall back to random active peers on
  retry. Custom targeting => either constrain `active` to exactly the desired
  custodians, or accept the built-in policy.

---

## Recommendation (Path 1 vs Path 2) + residual unknowns

**Recommend Path 2 (adapt `lib_requester`) layered on a minimal transport
extension.** The two paths are **not** mutually exclusive — both require the same
unavoidable transport work (a `Request_*`/`Response_*` arm on the DAL `'msg`,
encoding cases in `transport_layer_interface.ml:52-142`, a network-version bump,
and a demux line in `gs_transport_connection.ml:119-133`). The *only* real
question is **who owns the request scheduler.** `lib_requester` already provides a
correct, tested fan-out + ×1.5 backoff + timeout + dedup + read-through-cache +
validated-notify engine (`requester.ml:380-497`, `requester.mli:111-152`) with
**no coupling to the L1 shell, Distributed_db, or p2p networking lib** (only the
`P2p_peer.Id` *types* from `base`). Re-building that under Path 1 would duplicate
~500 lines of subtle scheduler code for no benefit. So: do the transport
extension once (the Path 1 wire work), but drive it with a `lib_requester` functor
instance (the Path 2 brain), copying `distributed_db_requester.ml` as the
template. This also keeps pull traffic logically separate from the gossipsub
automaton, which never sees the new arms.

**Biggest residual unknown — custodian discovery fidelity & key/value
granularity.** (1) There is **no `pkh → peer_id` table**; discovery is
`target shard → Topic{slot_index;pkh} → peers_per_topic_map`
(`node_context.ml:491-545`), so a custodian we are *not meshed/subscribed* to for
that topic is invisible, and `Request.active` can only return peers we already
connect to — for ZODA repair from arbitrary custodians this may be too narrow and
need an explicit connect-then-request step (the GS worker can `Connect`, but
that's outside the requester). (2) The requester's **one-value-per-key** model
must be reconciled with ZODA's per-line/per-column repair unit: decide whether the
key is a single cell/shard (many small fetches, simplest fit) or a whole
line/column (composite value, more invasive `DISK_TABLE`/`PROBE`). Both questions
need a concrete ZODA-side decision before sizing the adapter precisely.
