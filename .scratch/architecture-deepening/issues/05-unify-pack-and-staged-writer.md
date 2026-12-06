# Unify Packing Entrypoints & Encapsulate the Staged Archive Writer

Type: grilling
Strength: Worth exploring
Status: open
Blocked by: 01, 03

## Files Involved

- `src/gpack/pack.goose` (lines 22–81, 83–312)
- `tests/pack_read.goose` (lines 12–28, 357–363)

## Problem

1. **Shallow wrapper discarding diagnostics**: `pack_directory` (`pack.goose:308-312`) is a 4-line pass-through over `pack_directory_detailed` that discards both `summary` and `error`, forcing callers that need failure diagnostics (`cmd_pack`, `tests/pack_read.goose:360`) to allocate a throwaway `PackSummary`.
2. **Repeated temporary-file cleanup**: `pack_directory_detailed` (`lines 248-303`) duplicates `native_file_close(output); native_file_remove(temporary_path); set_error(...); return false;` across 6 abort sites while threading raw `output: u64` and `output_offset: u64`.
3. **Duplicated directory-listing parsing**: `scan_directory` (`lines 29-34`) and `tests/pack_read.goose` (`lines 15-26`) duplicate manual `\n`-delimited `list_dir` parsing.

## Solution Direction

- Collapse `pack_directory` and `pack_directory_detailed` into one Packing interface that surfaces diagnostics cleanly without forcing unused summary structs.
- Encapsulate sibling-temp creation, header reservation, payload offset tracking, trailer publication, flush, atomic replace, and error cleanup inside an internal staged-Archive writer in `pack.goose`.

## Benefits

- **Locality**: Sibling-temp abort cleanup cannot drift across error paths.
- **Leverage**: Removes a pass-through wrapper that fails the deletion test and simplifies Packing callers.
- **Testability**: Guarantees clean temp removal on failure by structure rather than per-branch repetition.

## Comments
