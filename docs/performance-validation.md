# Memory-copy optimization validation

Target hardware: RTX 4060 8 GB, Ryzen 5 5600X, 16 GB RAM. **60 FPS has not
been demonstrated.** These checks run in a Linux VM without the game or D3D12
hardware. They establish algorithm behavior and compilation, not gameplay,
texture correctness, save/load reliability, or an FPS prediction.

## Changes reviewed

- Default stale-page copying streams runs without allocating a run list.
  Parallel uploads remain opt-in with `VICTORY_WIDE_UP=1`; their elapsed time
  is now included in the copy diagnostics instead of the page-walking time.
- Idle snapshot capacity obeys `VICTORY_SNAPSHOT_POOL_MB`, including individual
  oversized buffers. Low-memory returns release the existing idle pool too.
  Active snapshots and game allocations are outside this budget. A smaller
  cache can require more allocations; its gameplay tradeoff is unmeasured.
- The upload/hash command list binds its unchanged root signature, pipeline
  and result-buffer view once. Buffer-specific views and barriers remain.
- Stable completed-submission scans return narrowed changed spans. Concurrent
  relay scans retain whole pieces for their locked recheck, because later
  flights can still write. Both scan modes have scalar-reference tests.
- The difference-search test fixture now covers all requested lengths.

## Reproducible checks

With the pinned Rust toolchain, Python 3 and Bash:

```sh
bash tools/check-shadow.sh
bash tools/check-shadow.sh --bench
cargo check --locked --target x86_64-pc-windows-msvc -p victory --features diagnostics,blake3/pure --tests
cargo check --locked --target x86_64-pc-windows-msvc -p victory-gpu --features blake3/pure
cargo clippy --locked --target x86_64-pc-windows-msvc -p victory-gpu --features diagnostics,blake3/pure --tests
```

The native harness extracts production Rust helpers and their existing test
modules directly from `shadow.rs`; it does not reimplement them. Generated
sources and executables live in ignored `target/shadow-native`. Thirteen tests
passed: scalar-equivalent difference searches including unaligned 64 KiB
pieces, bounded pool retention, parallel jobs/copies/scans, changed-byte runs,
and modeled relay merges with overlapping GPU submissions and CPU writes.
These are CPU tests; the model tests do not exercise real GPU concurrency.

The optional benchmark compares the working search code with committed HEAD.
On 2026-12-07 against `8604369`, seven alternating-order rounds of 20,000
first/last-search pairs on synthetic 64 KiB buffers gave these medians:

| Input | Committed ns/pair | Working ns/pair | Ratio |
|---|---:|---:|---:|
| Equal | 6718.1 | 3520.2 | 1.91× |
| Middle byte changed | 3658.2 | 1726.5 | 2.12× |
| Both ends changed | 50.4 | 41.9 | 1.20× |
| Last byte changed | 3651.5 | 1880.8 | 1.94× |

This isolated result applies to the search functions on the VM CPU. It does
not measure the whole copy path, Windows memory syscalls, GPU time or FPS.
Both Windows compile configurations passed. Clippy with tests passed with
four existing warnings in unchanged code (pipeline documentation, two modulo
checks, and a test vector). PowerShell execution and real D3D12 command-list
validation remain untested here.
