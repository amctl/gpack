# Verify complete assets before returning or emitting bytes on read

GPack's `read` interface and `gpack read` CLI decode and verify the complete
asset's Zstandard frame and IEEE CRC32 checksum before returning bytes to
callers or writing to `stdout`, rather than streaming unverified chunks directly
to `stdout`. This guarantees corrupt payloads never reach `stdout` or callers
even when a trailing checksum fails, at the cost of buffering the decoded asset
in memory (up to `max_asset_size`) and building `cmd/gpack.goose` with
`--stack-reserve 16G` for multi-GiB assets.
