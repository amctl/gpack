# Deepen `Archive` Runtime Lookup & Unify Verification Concurrency

Type: grilling
Strength: Strong
Status: open
Blocked by: 01

## Files Involved

- `src/gpack/reader.goose` (lines 12–33, 110–208, 356–491)
- `cmd/gpack.goose` (lines 281–347, 531–546)
- `tests/pack_read.goose` (lines 40, 212–233, 262–267)

## Problem

1. **Asymmetric concurrency models & leaky `ReadRequest`**: `reader::verify` (`lines 387-491`) provides a bounded worker pool (`1..16` workers), whereas concurrent Runtime lookup exposes raw `ReadRequest` (`handle: u64`, `payload_offset`, `stored_size`, `content_crc32`, `codec`), `ReadResult`, `request()`, `read_request()`, and `read_worker()`. Callers must configure `qlimit<ReadResult>`, spawn unbounded `thread_spawn(read_worker, req)` threads, drain queues, and uphold the un-enforced invariant to keep `Archive` open until workers finish (`docs/api.md:148`).
2. **Duplicated invariant validation**: Because `ReadRequest` and `read_request` are public, `valid_read_request` (`lines 189-208`) re-checks invariants already enforced by `format::validate_entries` during `open()` and by `request()`.
3. **Duplicated `verify` loops & redundant `O(N log N)` lookup**: `verify` splits into a 29-line `workers == 1` branch (`lines 401-429`) and a 60-line pool branch (`lines 431-490`). Both iterate `i in 0..total`, call `entry_at(archive, i)`, and pass `entry.path` to `request(archive, entry.path, ...)` (`lines 411, 447`), re-running `format::valid_path` and binary-searching `archive.entries` (`find`) for an index `i` already in hand. `reader::read` → `request` → `find` validates the path twice (`lines 168, 147`), and `cmd_read` (`cmd/gpack.goose:531`) validates it a third time.
4. **Shallow `Archive` exposure**: `Archive` exposes `handle` (`tests/pack_read.goose:40`), `count` (`line 110`) is a 1-line getter, and `info` (`lines 125-144`) re-scans every entry on each call.

## Solution Direction

- Deepen `reader` around `Archive` so concurrent Runtime lookup owns its bounded worker pool and handle safety (or keeps dispatch tickets opaque if non-blocking queue integration is required by callers), allowing `valid_read_request` to be deleted.
- Unify `verify`'s single-worker and multi-worker paths around an internal index-addressed helper, removing redundant `N * (valid_path + find)` overhead.
- Preserve [`ADR-0001`](../../../docs/adr/0001-verify-before-emit-on-read.md): full Asset Verification completes before returning bytes.

## Benefits

- **Leverage**: Callers interact with one cohesive `Archive` lookup interface instead of wiring 5 low-level concurrency primitives.
- **Locality**: Worker pool bounds, lowest-index failure ordering, and handle lifetime safety live inside `reader`.
- **Testability**: Concurrent Runtime lookup and Verification are tested through the same real `Archive` seam without forging raw `ReadRequest` structs.

## Comments
