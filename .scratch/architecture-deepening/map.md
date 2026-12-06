# GPack Architecture Deepening

## Destination

A decision-complete architecture deepening spec across `gpack`'s module seams ([`spec.md`](spec.md)), resolving interface boundaries, ownership, and test surfaces across all six candidates before implementation begins.

## Notes

- **Domain & invariants:** Follow [`GLOSSARY.md`](../../GLOSSARY.md) (`Asset`, `Asset path`, `Archive`, `Packing`, `Runtime lookup`, `Verification`), [`ADR-0001`](../../docs/adr/0001-verify-before-emit-on-read.md), [`docs/product/spec.md`](../../docs/product/spec.md), and [`docs/product/architecture.md`](../../docs/product/architecture.md) (including the 10% median Runtime lookup throughput gate vs. C and Goose v2026.4 toolchain constraints).
- **Skills for every session:** `grilling`, `domain-modeling`, and `codebase-design` (with `tdd` once implementation tickets are spun out).
- **Planning before execution:** Tickets in this map resolve design decisions into [`spec.md`](spec.md) and ticket `## Answer` sections; do not edit production code until the destination is clear or a follow-on implementation phase is explicitly opened.
- **Sibling map:** [`gpack-foundation`](../gpack-foundation/map.md) remains separate, with only [`Validate cross-platform archives and release artifacts`](../gpack-foundation/issues/23-platform-release-gate.md) deferred for hosted CI runners.

## Decisions so far

<!-- One line per resolved ticket: - [Title](issues/NN-slug.md): gist -->
- [Deepen the Goose–Native Codec & Streaming I/O Seam](issues/01-deepen-goose-native-codec-seam.md): split internal `native.goose` (raw FFI + `write_stdout`) and `codec.goose` (Zstd loops + CRC32), keep `gpack.goose` public-only, replace bit-packed step `u64` with `bool` + scalar out-parameters, move `window_log` sizing/clamping into one C helper taking `uncompressed_size: u64`, unify `read`/`verify` streaming via trailing-block `OnChunk` while keeping `<= 1 MiB` one-shot internal, and encapsulate `pack` Zstd compression/fallback detection.

## Not yet specified

- Implementation sequencing, PR/commit slicing, and benchmark re-verification gate (`python scripts/gpack.py ci` and `v1-runtime-throughput` check) once all six deepening decisions are settled.
- Any follow-on ADR updates if a deepened interface changes a public `docs/api.md` signature or hard-to-reverse module boundary.

## Out of scope

- Changing the GPack v1 binary wire layout ([`docs/format/v1.md`](../../docs/format/v1.md)) or relaxing [`ADR-0001`](../../docs/adr/0001-verify-before-emit-on-read.md).
- Moving Archive policy, Asset path rules, or IEEE CRC32 ownership into C.
- Modifying `goose-bin/` or running hosted macOS/Windows CI (`gpack-foundation` release gate).
