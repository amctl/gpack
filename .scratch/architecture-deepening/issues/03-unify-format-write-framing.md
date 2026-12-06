# Unify Write-Side Archive Framing & Stop Exporting Format Internals for Tests

Type: grilling
Strength: Worth exploring
Status: open

## Files Involved

- `src/gpack/format.goose` (lines 97–104, 173–240)
- `src/gpack/pack.goose` (lines 280–297)
- `tests/format_v1.goose` (lines 51–66, 101–125)
- `tests/pack_read.goose` (lines 46–57, 94–105)

## Problem

1. **Sentinel bypass in `encode_index`**: `format::encode_index(entries)` (`format.goose:174`) calls `validate_entries(entries, 0xffffffffffffffff)` with a `UINT64_MAX` sentinel because it does not receive `index_offset`, so payload ranges exceeding `index_offset` are not caught on write.
2. **Distributed trailer ceremony**: Every Archive writer (`pack_directory_detailed` and two helpers in `tests/pack_read.goose`) manually sequences `encode_index` → `index_offset` → `crc32(index_bytes)` → `Header` construction → `encode_header`.
3. **Test-only exports**: `crc32_header` (`lines 97-104`) and `validate_entries` (`lines 220-240`) have zero production callers outside `format.goose`; they are exported solely so `tests/format_v1.goose` can construct synthetic corrupted headers (`lines 53, 59`) and test entry invariants directly (`lines 105-125`) instead of crossing `decode_header` / `decode_index`.

## Solution Direction

- Add a unified write-side Archive framing operation in `format` that accepts entries and the real `index_offset`, enforces payload bounds against `index_offset`, and emits both index and header bytes with bound CRCs.
- Keep `crc32_header` and `validate_entries` internal to `format`, and test negative header/index/entry cases across the real encode and decode interface.

## Benefits

- **Locality**: Archive header/index checksum binding and `index_offset` bounds checks stay symmetric inside `format` on both write and read.
- **Leverage**: Eliminates repeated 4-step trailer orchestration in `pack.goose` and test fixtures.
- **Testability**: Enforces "the interface is the test surface" without exposing internal validators.

## Comments
