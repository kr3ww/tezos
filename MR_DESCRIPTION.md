## Summary
- Add `decrement_cell_unsafe`: combined peek-and-decrement that reads bytes once and writes once (instead of separate peek + poke reading bytes twice)
- Switch `fill_percentage` and `life_expectancy_histogram` from `peek` to `peek_unsafe` (bounds checking is redundant since loop indices are provably valid)
- 18-33% faster at production configuration (index_bits=16, 65K cells)

## Benchmark Results

| Config | Cells | Function | Before (us) | After (us) | Speedup |
|--------|------:|----------|------------:|-----------:|--------:|
| small | 4K | countdown | 41.85 | 34.21 | **1.22x** |
| small | 4K | fill_pct | 67.93 | 42.56 | **1.60x** |
| **medium** | **65K** | **countdown** | **780.4** | **663.2** | **1.18x** |
| **medium** | **65K** | **fill_pct** | **783.5** | **612.5** | **1.28x** |
| **medium** | **65K** | **histogram** | **689.3** | **520.1** | **1.33x** |
| large | 1M | countdown | 10426 | 8429 | **1.24x** |
| large | 1M | fill_pct | 10325 | 7423 | **1.39x** |
| large | 1M | histogram | 12401 | 8122 | **1.53x** |

Medium config (index_bits=16, countdown_bits=4, hashes=5) matches typical Octez P2P ACL bloomer.

## Technical Details

`decrement_cell_unsafe` combines the byte read/write operations of `peek` and `poke` into a single pass. For each cell, the original code reads the overlapping bytes (peek), checks bounds, extracts the value, then reads the same bytes again (poke), checks bounds again, and writes. The combined operation reads once, decrements, and writes once.

The bounds checking in `peek`/`poke` involves string formatting (`Printf.sprintf`) and multiple comparisons per call. Since `countdown`, `fill_percentage`, and `life_expectancy_histogram` iterate over indices `0` to `2^index_bits - 1` which are provably within bounds, the unsafe variants are safe here.

## Test Plan
- [ ] `dune build @src/lib_stdlib/runtest` passes (bloomer expect tests verify correctness)
- [ ] `consistent_add_mem_countdown` test confirms countdown semantics unchanged
- [ ] `consistent_add_countdown_count` test confirms count tracking still works
