# Extract a Testable CLI Module from `cmd/gpack.goose`

Type: grilling
Strength: Worth exploring
Status: open
Blocked by: 01, 02, 05

## Files Involved

- `cmd/gpack.goose` (lines 15–33, 60–116, 206–597)
- `scripts/gpack.py` (lines 89–295)

## Problem

1. **Duplicated CLI loops & JSON assembly**: `cmd_pack`, `cmd_list`, `cmd_info`, `cmd_verify`, and `cmd_read` repeat identical `--`, `-h`/`--help`, `-v`/`--verbose`, `-q`/`--quiet`, `--json`, and `-*` rejection loops (mixing `for` and `while` loops because `parse_opt_value` mutates `index: i64&` with `-1/0/1` codes). JSON keys and `"zstd"`/`"raw"` labels are built inline in 6 places (`lines 17-22, 230-244, 282-310, 378-394, 460-471, 486-494`), and `cmd_verify` duplicates JSON error emission (`lines 460-484`).
2. **Seam leakage**: `cmd/gpack.goose` imports `gpack.format` only for `MAX_ASSET_SIZE` (`line 88`), `ZSTD` (`lines 298, 317`), and a third redundant `valid_path` check (`line 531`), and calls `gpack::native_write_stdout` directly (`line 547`).
3. **Subprocess-only testability**: Because all parsing, `parse_size`, and formatting live inside the unimportable binary root `cmd/gpack.goose`, `scripts/gpack.py:test_cli()` can only test a subset via subprocesses—leaving SI/IEC suffix edges (`KB`, `MB`, `GB`, `KiB`, `MiB`, `GiB`, `> 8G`), `=` flag forms, and `--verbose` outputs untested in Goose.

## Solution Direction

- Extract CLI argument parsing, `parse_size`, JSON/table rendering, and subcommand execution into an importable module parameterized by output adapters (one process stdout/stderr adapter for `cmd/gpack.goose`, one in-memory buffer adapter for Goose tests).
- Keep `cmd/gpack.goose` as a thin process entrypoint wrapping `args()`, output adapters, and `exit()`.

## Benefits

- **Locality**: Flag semantics, exit codes (`0`/`1`/`2`), size-suffix rules, and JSON schemas live in one place.
- **Leverage**: Eliminates 5× option loops and 6× inline JSON builders.
- **Testability**: Two real adapters justify the output seam and enable fast, thorough Goose tests over CLI edge cases.

## Comments
