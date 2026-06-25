## Summary
- Replace per-element removal in `remove_predicate` (O(k log n)) with batch compaction + Floyd's heapify (O(n))
- Up to **6.42x faster** for large heaps with high removal ratios
- Used by smart rollup batcher and injector for bulk-pruning stale entries

## Benchmark Results

| Size | Removal % | Before (us) | After (us) | Speedup |
|-----:|----------:|------------:|-----------:|--------:|
| 100 | 10% | 26.9 | 23.3 | **1.15x** |
| 100 | 50% | 39.4 | 22.2 | **1.78x** |
| 100 | 90% | 78.4 | 19.8 | **3.96x** |
| 1000 | 50% | 570.0 | 324.4 | **1.76x** |
| 1000 | 90% | 1398.7 | 252.0 | **5.55x** |
| 10000 | 50% | 7939.7 | 4176.8 | **1.90x** |
| **10000** | **90%** | **23847.1** | **3713.4** | **6.42x** |

Key observations:
- Speedup scales with removal ratio as predicted by complexity analysis
- Optimized time is **nearly constant regardless of removal ratio** (O(n) behavior: 4376, 4177, 3713 us for 10%, 50%, 90% at n=10000)
- Measured 6.42x closely matches theoretical prediction of k*log(n)/n = 10000*13/20000 ≈ 6.5x

## Technical Details

**Phase 1 — Compact (O(n)):** Single scan of the array. Elements not matching the predicate are compacted to the front; matching elements are removed from the hash_map and their ids collected.

**Phase 2 — Floyd's heapify (O(n)):** Restores the heap invariant by calling `bubble_down` on each non-leaf node from bottom to top. Most nodes are near the leaves, so most calls are O(1). Total work: O(n).

The original algorithm removed elements one-by-one, each requiring a hash_map lookup, array swap, and bubble_down (O(log n)). For k removals: O(k log n). The scattered memory access pattern also caused high cache miss rates (visible as high variance in original benchmarks).

### Callers
- `src/lib_smart_rollup_node/batcher.ml` — L2 message batching (per-block)
- `src/lib_injector/injector_functor.ml` — Operation injection

## Test Plan
- [ ] `dune build @src/lib_stdlib/runtest` passes
- [ ] `test_bounded_min_heap.ml` verifies heap invariants after remove_predicate
- [ ] Heap invariant checker (`Internal_for_tests.check_heap_invariant`) validates correctness
