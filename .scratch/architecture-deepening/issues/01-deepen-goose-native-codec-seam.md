# Deepen the Goose–Native Codec & Streaming I/O Seam

Type: grilling
Strength: Strong
Status: resolved

## Files Involved

- `src/gpack/gpack.goose` (lines 1–32)
- `src/gpack/native/gpack_native.h` (lines 31–52)
- `src/gpack/native/gpack_native.c` (lines 279–381)
- `src/gpack/pack.goose` (lines 110–166)
- `src/gpack/reader.goose` (lines 212–354)
- `cmd/gpack.goose` (line 547)
- `tests/pack_read.goose` (line 40)

## Problem

1. **`gpack.goose` fails the deletion test**: Aside from `VERSION`, `FORMAT_MAJOR`, `FORMAT_MINOR`, and a 3-line `zstd_version()` pass-through, `src/gpack/gpack.goose` is a 1:1 mirror of 21 C `extern fn`s with zero invariants, sentinel handling, or resource cleanup. Callers must interpret raw sentinels (`0`, `0xffffffffffffffff`, `-1`, `0`/`1`, `0`/`1`/`2`) and pair `begin`/`end` or `open`/`close` on every early return.
2. **Bit-packed FFI protocol leaks into 3 Goose loops**: `gpack_zstd_result` (`gpack_native.c:279-282`) packs `(consumed, produced, done)` into one `u64`, forcing `pack_one` (`pack.goose:131-140`, `149-159`) and `zstd_stream_decode` (`reader.goose:248-255`) to replicate bit-masks (`0x7fffffff`, `0x8000000000000000`), two-phase `finish=false`/`true` loops, and stall detection (`consumed == 0 && produced == 0`).
3. **Split `window_log` policy & duplicated bounds clamping**: `reader.goose:349-354` computes `window_log(request.size)` in Goose, while `gpack_native.c` clamps `max_window_log` against `ZSTD_dParam_getBounds(ZSTD_d_windowLogMax)` twice (`lines 312-316` and `342-346`).
4. **Mode-flagged `zstd_stream_decode` & split CRC32 paths**: `reader::zstd_stream_decode` (`reader.goose:212-279`) takes `full_output: bool` to switch between in-place buffer slicing (`read_request`) and reused-scratch streaming (`verify_request`). `read_request` (`lines 293-320`) splits between `native_zstd_decompress_one_shot` (`format::crc32(out)` at `line 315`) and `zstd_stream_decode` (`crc32_update` inside the loop, relying on an early `return true` at `line 313` to avoid double-hashing).
5. **Cross-seam leakage**: `cmd/gpack.goose:547` calls `gpack::native_write_stdout` directly and `tests/pack_read.goose:40` calls `gpack::native_file_read_at(archive.handle, ...)`.

## Solution Direction

Keep Archive policy, Asset paths, and CRC32 in Goose (`docs/product/spec.md`, `docs/product/architecture.md`), while deepening the Goose–native seam:
- Move `window_log` sizing and `ZSTD_d_windowLogMax` clamping behind one native responsibility, and replace the bit-packed `u64` step return with a flat C struct or `T&` out-parameters.
- Encapsulate Zstandard streaming loops, buffer staging, single-frame/stall checks, and context cleanup behind a deep Goose codec/I/O module.
- Isolate raw `extern fn` bindings out of `gpack.goose` (since Goose v1 lacks `private` namespace visibility).
- Unify `read_request` and `verify_request` around a shared verified-decode flow without `full_output: bool` or split CRC32 logic.

## Benefits

- **Leverage**: Packing, Runtime lookup, and Verification callers no longer duplicate Zstandard streaming loops, sentinel decoding, or context cleanup.
- **Locality**: Frame-completeness, stall guards, window-log bounds, and cleanup invariants live in one module rather than across 3 loops and 2 C functions.
- **Testability**: Codec framing invariants become testable across one deepened Goose seam; native C ABI and OS I/O checks stay focused in `tests/native_abi.goose`.

## Open Design Frontier (Round 1)

- **Q1 — Seam placement**: Keep chunked streaming loops inside a deepened Goose module + clean C FFI (flat step struct + C-owned `window_log` clamping), vs. moving file-to-file Asset payload loops into C. *(Recommended: Yes — keep loops in Goose so single-pass CRC32 stays in Goose.)*
- **Q2 — Namespace isolation**: Move raw `extern fn` declarations into an internal un-documented module and keep `gpack.goose` to its documented `docs/api.md` surface (giving `cmd/gpack.goose` a dedicated stdout helper), vs. keeping `native_*` on `gpack`. *(Recommended: Yes.)*
- **Q3 — Small-Asset fast path**: Unify `read_request` and `verify_request` streaming/CRC32 flow while keeping the `<= 1 MiB` (`SMALL_FRAME_ONE_SHOT_MAX`) one-shot fast path internal to `reader`, vs. dropping `one_shot` completely. *(Recommended: Yes.)*
- **Q4 — Test surface**: Test codec/stream invariants through the deepened Goose module interface, and focus `tests/native_abi.goose` on C-type ABI checks plus real native I/O/Zstd smoke checks (retiring `gpack_native_abi_probe`). *(Recommended: Yes.)*

## Answer

Settled across two grilling rounds:

1. **Internal module split (`native.goose` + `codec.goose`):**
   - Keep `src/gpack/gpack.goose` strictly to its documented `docs/api.md` public surface (`VERSION`, `FORMAT_MAJOR`, `FORMAT_MINOR`, `zstd_version()`).
   - Isolate all raw `extern fn` bindings and thin OS I/O helpers (including `write_stdout` for `cmd/gpack.goose`) inside an un-documented internal module `src/gpack/native.goose` (`namespace native;`).
   - Encapsulate stateful Zstandard framing, context cleanup (`compress_end`/`decompress_end`), and single-pass IEEE CRC32 inside `src/gpack/codec.goose` (`namespace codec;`).

2. **Clean C FFI contract (`gpack_native.h` / `gpack_native.c`):**
   - Replace `gpack_zstd_result`'s bit-packed `u64` step return (`0x7fffffff`, `0x8000000000000000`, `0xffffffffffffffff`) on `gpack_zstd_compress_step` and `gpack_zstd_decompress_step` with a `bool` success return and scalar out-parameters (`consumed: i64&, produced: i64&, done: bool&`), avoiding `#ifdef GPACK_NATIVE_IMPL` struct layout mirroring.
   - Replace `max_window_log: i32` on `gpack_zstd_decompress_begin` and `gpack_zstd_decompress_one_shot` with `uncompressed_size: u64`; compute `ceil_log2(max(uncompressed_size, 1024))` and clamp against `ZSTD_dParam_getBounds(ZSTD_d_windowLogMax)` in one static C helper, removing `window_log` from `reader.goose`.

3. **Unified decode & CRC32 flow in `codec.goose` (`ADR-0001` preserved):**
   - Move both `decompress_zstd_one_shot` (preserving the `<= 1 MiB` `SMALL_FRAME_ONE_SHOT_MAX` fast path for the 10% throughput gate) and a trailing-block `decompress_zstd_stream<OnChunk: fn(const u8[:]) -> bool>` into `codec.goose`.
   - `decompress_zstd_stream` decodes into a `1 MiB` scratch buffer, enforces single-frame completeness, stall detection, declared `uncompressed_size`, and incremental IEEE CRC32, and yields verified chunks to `OnChunk` (`verify_request` passes `{ _ => true }`; `read_request` for `> 1 MiB` copies chunks into `out` and clears `out` on any failure before returning). This eliminates `full_output: bool` and split CRC32 paths in `reader.goose`.

4. **Encapsulated Packing compression in `codec.goose`:**
   - Move `pack_one`'s two-phase Zstandard compression loop, `compressed_size >= size` / stall raw-fallback detection, input CRC32 pass, and `compress_end` cleanup into `codec::compress_file_zstd`, leaving `pack.goose` to handle only the `RAW` copy fallback (preserving `<= 1 MiB` `input_buffer` reuse when compression falls back to `RAW`).

5. **Test surface:**
   - Test Zstandard frame completeness, stall detection, size bounds, raw fallback, and CRC32 invariants through `codec`'s module interface.
   - Refocus `tests/native_abi.goose` on C-type ABI checks plus direct native I/O and Zstandard smoke checks (preparing `gpack_native_abi_probe` retirement in ticket `06`).

## Comments
