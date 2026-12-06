# GPack Architecture Deepening Spec

Status: grilling (Ticket 01 resolved; Tickets 02 & 03 unblocked on frontier)
Source review: `/tmp/architecture-review-20261202-101609.html`

## Context & Hard Invariants

This spec tracks deepening opportunities across `gpack` (`v1.1.0`) aimed at turning shallow pass-through modules and leaky seams into deep modules with higher **leverage**, stronger **locality**, and honest **testability** ("the interface is the test surface").

All candidates must preserve the following project contracts and toolchain facts:

1. **Domain glossary** ([`GLOSSARY.md`](../../GLOSSARY.md)): use `Asset`, `Asset path`, `Archive`, `Packing`, `Runtime lookup`, and `Verification`.
2. **Verify-before-emit** ([`ADR-0001`](../../docs/adr/0001-verify-before-emit-on-read.md)): Runtime lookup decodes and verifies the complete Zstandard frame and IEEE CRC32 before returning bytes or writing to `stdout`.
3. **Goose vs. native C ownership** ([`docs/product/spec.md`](../../docs/product/spec.md), [`docs/product/architecture.md`](../../docs/product/architecture.md)): Goose owns every Archive semantic decision (Asset paths, header/index parsing, deterministic ordering, raw-vs-Zstandard choice, IEEE CRC32, and errors). C (`src/gpack/native/gpack_native.c`) knows no GPack magic, versions, records, or layouts; it provides file handles, positional I/O, flush/atomic replace, and Zstandard 1.5.7 primitives.
4. **Goose v2026.4 toolchain facts** ([`docs/research/wayfinder-goose-boundary.md`](../../docs/research/wayfinder-goose-boundary.md), `goose-bin/docs/reference.md`, `goose-bin/docs/goose_spec.md`):
   - Threads (`thread_fn`) do not share Goose mutable memory; only flat values cross queues (`qput`/`qget`).
   - `extern fn` supports flat fixed-size structs by value, `T&` pointers, `T[:]` slices (`{ data, len }`), and `T[>..]&` builders.
   - Goose v1 has no namespace privacy (`private`) modifier; hiding internal symbols from external callers requires placing them in an internal module rather than the package entry file (`src/gpack/gpack.goose`).
   - Documented public `gpack` surface in [`docs/api.md`](../../docs/api.md) is only `VERSION`, `FORMAT_MAJOR`, `FORMAT_MINOR`, and `zstd_version()`.
5. **Throughput gate**: Runtime lookup must continue meeting the 10% median throughput gate against the C reference ([`docs/product/spec.md`](../../docs/product/spec.md#L133-L138)).

## Candidates Overview

| # | Strength | Ticket | Focus | Status |
|---|---|---|---|---|
| 01 | **Strong** | [01-deepen-goose-native-codec-seam](issues/01-deepen-goose-native-codec-seam.md) | Deepen the Goose–Native Codec & Streaming I/O Seam | `resolved` |
| 02 | **Strong** | [02-deepen-archive-runtime-lookup-and-verify](issues/02-deepen-archive-runtime-lookup-and-verify.md) | Deepen `Archive` Runtime Lookup & Unify Verification Concurrency | `open` |
| 03 | **Worth exploring** | [03-unify-format-write-framing](issues/03-unify-format-write-framing.md) | Unify Write-Side Archive Framing & Stop Exporting Format Internals for Tests | `open` |
| 04 | **Worth exploring** | [04-extract-testable-cli-module](issues/04-extract-testable-cli-module.md) | Extract a Testable CLI Module from `cmd/gpack.goose` | `open` |
| 05 | **Worth exploring** | [05-unify-pack-and-staged-writer](issues/05-unify-pack-and-staged-writer.md) | Unify Packing Entrypoints & Encapsulate the Staged Archive Writer | `open` |
| 06 | **Speculative** | [06-retire-abi-probe-and-align-tests](issues/06-retire-abi-probe-and-align-tests.md) | Retire `gpack_native_abi_probe` & Align Tests with Real Module Seams | `open` |

## Active Design Sequence

- **Resolved**: Ticket `01` ([`Deepen the Goose–Native Codec & Streaming I/O Seam`](issues/01-deepen-goose-native-codec-seam.md)) — split `src/gpack/native.goose` (raw FFI + OS helpers including `write_stdout`) and `src/gpack/codec.goose` (Zstandard streaming/one-shot + CRC32 + `pack` compression loop), keep `src/gpack/gpack.goose` to its documented `docs/api.md` surface, use `bool` + scalar out-parameters (`consumed`, `produced`, `done`) for Zstd steps, compute/clamp `window_log` from `uncompressed_size: u64` in one C helper, and unify `read`/`verify` streaming with a trailing-block `OnChunk` callback while preserving `<= 1 MiB` one-shot and `ADR-0001`.
- **Unblocked frontier**:
  - Ticket `02` ([`Deepen Archive Runtime Lookup & Unify Verification Concurrency`](issues/02-deepen-archive-runtime-lookup-and-verify.md)) — builds directly on Ticket `01`'s `codec` seam.
  - Ticket `03` ([`Unify Write-Side Archive Framing & Stop Exporting Format Internals for Tests`](issues/03-unify-format-write-framing.md)).
