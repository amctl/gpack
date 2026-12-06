# Retire `gpack_native_abi_probe` & Align Tests with Real Module Seams

Type: grilling
Strength: Speculative
Status: open
Blocked by: 01, 02, 03, 05

## Files Involved

- `tests/native_abi.goose` (lines 1–7)
- `src/gpack/gpack.goose` (line 7)
- `src/gpack/native/gpack_native.h` (line 31)
- `src/gpack/native/gpack_native.c` (lines 356–358)
- `tests/format_v1.goose` (lines 5–17)
- `tests/pack_read.goose` (lines 30–75, 208)

## Problem

1. **Test-only probe in production binaries**: `gpack_native_abi_probe` is compiled into production `gpack` and `cmd/gpack` purely for `tests/native_abi.goose`, which currently exercises only 2 of 22 functions in `gpack_native.h`. Native edge cases (`O_NOFOLLOW`/reparse rejection, `open_exclusive`, `file_replace`, `file_stamp`, `>64 MiB` `gpack_transfer` chunking, `write_stdout`, `zstd_decompress_one_shot` errors) lack direct native-seam tests.
2. **Tests reaching past interfaces**: `tests/pack_read.goose` reads `archive.handle` (`line 40`) and `SMALL_FRAME_ONE_SHOT_MAX` (`line 208`) directly, and duplicates `assert_golden` from `tests/format_v1.goose`.

## Solution Direction

- Expand `tests/native_abi.goose` to test real native I/O and Zstandard functions directly at the native seam, and delete `gpack_native_abi_probe`.
- Route test fixture builders through public `Archive` inspection rather than reading `archive.handle` directly. (Retain `scripts/gpack.py`'s independent Python sparse-archive generator for cross-implementation Verification of `>2 GiB` archives.)

## Benefits

- **Locality & Testability**: Exercises real POSIX/Win32 native behaviors directly ahead of macOS/Windows CI (`issue 23`), removes test-only symbols from release binaries, and keeps tests aligned with real module interfaces.

## Comments
