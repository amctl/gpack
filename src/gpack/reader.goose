// Read-only archive handles. All GPack validation stays in Goose; native I/O
// uses positional reads so independent calls never share a file cursor.
namespace reader;
import std;
import gpack;
import format;

let DEFAULT_MAX_ASSET_SIZE:   u64 = 32 * 1024 * 1024;
let SMALL_FRAME_ONE_SHOT_MAX: u64 = 1024 * 1024;
let STREAM_CHUNK_SIZE:        i64 = 1024 * 1024;

struct RuntimeEntry {
    path_start:     i64, path_len: i64, codec: u8, uncompressed_size: u64,
    payload_offset: u64, stored_size: u64, content_crc32: u32,
}
struct ArchiveInfo {
    format_major:       u16, format_minor: u16, file_size: u64, entry_count: u64,
    index_offset:       u64, index_size: u64, index_crc32: u32,
    raw_count:          u64, zstd_count: u64, empty_count: u64,
    uncompressed_bytes: u64, stored_bytes: u64,
}
struct ReadRequest { handle: u64, payload_offset: u64, size: u64, stored_size: u64, content_crc32: u32, codec: u8, ticket: u64 }
struct ReadResult { ticket: u64, ok: bool, bytes: u8[], error: u8[] }
struct VerifyJob { stop: bool, request: ReadRequest }
struct VerifyResult { ticket: u64, ok: bool, error: u8[] }

root struct Archive {
    handle:     u64               = 0,
    file_size:  u64               = 0,
    header:     format::Header    = format::Header { 0, 0, 0, 0 },
    path_bytes: u8[>..]           = [],
    entries:    RuntimeEntry[>..] = [],
}

fn set_error(error: u8[>..]&, message: const u8[:]) {
    error.clear();
    error.append(message);
}

fn close(archive: Archive&) {
    if archive.handle != 0 { gpack::native_file_close(archive.handle); }
    archive.handle = 0;
    archive.file_size = 0;
    archive.entries.clear();
    archive.path_bytes.clear();
    archive.header = format::Header { 0, 0, 0, 0 };
}

fn open(path: const u8[:], archive: Archive&, error: u8[>..]&) -> bool {
    error.clear();
    if archive.handle != 0 || archive.entries.len != 0 || archive.path_bytes.len != 0 {
        set_error(error, "archive struct is already open");
        return false;
    }
    let handle = gpack::native_file_open_read(path);
    if handle == 0 {
        set_error(error, "cannot open archive file");
        return false;
    }
    let size = gpack::native_file_size(handle);
    if size == 0xffffffffffffffff || size < 68 {
        gpack::native_file_close(handle);
        set_error(error, "archive is unreadable or smaller than minimum v1 size");
        return false;
    }

    var header_bytes: u8[>..] = [];
    header_bytes.resize(format::HEADER_SIZE, 0);
    if gpack::native_file_read_at(handle, 0, header_bytes) != format::HEADER_SIZE {
        gpack::native_file_close(handle);
        set_error(error, "cannot read archive header");
        return false;
    }
    let header, header_ok = format::decode_header(header_bytes, size);
    if !header_ok {
        gpack::native_file_close(handle);
        set_error(error, "invalid v1 header or header CRC32 mismatch");
        return false;
    }
    var index_bytes: u8[>..] = [];
    index_bytes.resize(header.index_size as i64, 0);
    if gpack::native_file_read_at(handle, header.index_offset, index_bytes) != header.index_size as i64 {
        gpack::native_file_close(handle);
        set_error(error, "cannot read archive index");
        return false;
    }
    var parsed_entries: format::Entry[>..] = [];
    if !format::decode_index(index_bytes, header, parsed_entries) {
        parsed_entries.clear();
        gpack::native_file_close(handle);
        set_error(error, "invalid archive index or index CRC32 mismatch");
        return false;
    }
    for entry in parsed_entries {
        let path_start = archive.path_bytes.len;
        archive.path_bytes.append(entry.path);
        let owned: RuntimeEntry[1] = [RuntimeEntry {
            path_start, entry.path.len, entry.codec, entry.uncompressed_size,
            entry.payload_offset, entry.stored_size, entry.content_crc32,
        }];
        archive.entries.append(owned);
    }
    parsed_entries.clear();
    archive.handle = handle;
    archive.file_size = size;
    archive.header = header;
    return true;
}

fn count(archive: Archive&) -> i64 {
    return archive.entries.len;
}

fn entry_at(archive: Archive&, index: i64) -> format::Entry, bool {
    if index < 0 || index >= archive.entries.len {
        return format::Entry { archive.path_bytes[..0], 0, 0, 0, 0, 0 }, false;
    }
    let entry = archive.entries[index];
    return format::Entry {
        archive.path_bytes[entry.path_start..entry.path_start + entry.path_len],
        entry.codec, entry.uncompressed_size, entry.payload_offset, entry.stored_size, entry.content_crc32,
    }, true;
}

fn info(archive: Archive&) -> ArchiveInfo {
    var raw_count:          u64 = 0;
    var zstd_count:         u64 = 0;
    var empty_count:        u64 = 0;
    var uncompressed_bytes: u64 = 0;
    var stored_bytes:       u64 = 0;
    for entry in archive.entries {
        uncompressed_bytes += entry.uncompressed_size;
        stored_bytes += entry.stored_size;
        if entry.uncompressed_size == 0 { empty_count += 1; }
        else if entry.codec == format::ZSTD { zstd_count += 1; }
        else { raw_count += 1; }
    }
    return ArchiveInfo {
        gpack::FORMAT_MAJOR, gpack::FORMAT_MINOR, archive.file_size,
        archive.header.entry_count, archive.header.index_offset,
        archive.header.index_size, archive.header.index_crc32,
        raw_count, zstd_count, empty_count, uncompressed_bytes, stored_bytes,
    };
}

fn find(archive: Archive&, path: const u8[:]) -> i64 {
    if !format::valid_path(path) { return -1; }
    var lo = 0;
    var hi = archive.entries.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        let entry = archive.entries[mid];
        let candidate = archive.path_bytes[entry.path_start..entry.path_start + entry.path_len];
        if candidate == path { return mid; }
        if format::path_less(candidate, path) { lo = mid + 1; }
        else { hi = mid; }
    }
    return -1;
}

fn request(archive: Archive&, path: const u8[:], error: u8[>..]&, ticket: u64 = 0, max_asset_size: u64 = DEFAULT_MAX_ASSET_SIZE) -> ReadRequest, bool {
    let empty = ReadRequest { 0, 0, 0, 0, 0, 0, 0 };
    error.clear();
    if archive.handle == 0 {
        set_error(error, "archive is not open");
        return empty, false;
    }
    if !format::valid_path(path) {
        set_error(error, str("invalid canonical asset path: ", path));
        return empty, false;
    }
    let i = find(archive, path);
    if i < 0 {
        set_error(error, str("asset not found: ", path));
        return empty, false;
    }
    let entry = archive.entries[i];
    if entry.uncompressed_size > max_asset_size || entry.uncompressed_size > 0x7fffffffffffffff {
        set_error(error, str("asset exceeds configured max size: ", path));
        return empty, false;
    }
    if entry.codec != format::RAW && entry.codec != format::ZSTD {
        set_error(error, str("unsupported asset codec: ", path));
        return empty, false;
    }
    return ReadRequest { archive.handle, entry.payload_offset, entry.uncompressed_size, entry.stored_size, entry.content_crc32, entry.codec, ticket }, true;
}

fn valid_read_request(request: ReadRequest, error: u8[>..]&) -> bool {
    if request.handle == 0 || request.size > 0x7fffffffffffffff || request.stored_size > 0x7fffffffffffffff ||
       (request.codec != format::RAW && request.codec != format::ZSTD) {
        set_error(error, "invalid asset read request");
        return false;
    }
    if request.size == 0 && (request.codec != format::RAW || request.stored_size != 0 || request.content_crc32 != 0) {
        set_error(error, "invalid empty asset metadata");
        return false;
    }
    if request.codec == format::RAW && request.stored_size != request.size {
        set_error(error, "raw asset stored size does not match uncompressed size");
        return false;
    }
    if request.codec == format::ZSTD && request.stored_size == 0 {
        set_error(error, "empty compressed payload");
        return false;
    }
    return true;
}

// Shared Zstandard streaming decoder: when full_output is true, buffer is sized
// to request.size and filled in-place; otherwise buffer is a bounded scratch slice.
fn zstd_stream_decode(request: ReadRequest, buffer: u8[>..]&, input_buffer: u8[>..]&, full_output: bool, error: u8[>..]&) -> bool {
    let context = gpack::native_zstd_decompress_begin(window_log(request.size));
    if context == 0 {
        set_error(error, "cannot initialize Zstandard decompressor");
        return false;
    }
    var input_offset:  u64 = 0;
    var decoded_total: u64 = 0;
    var in_pos:        i64 = 0;
    var in_len:        i64 = 0;
    var crc_state:     u32 = 0xffffffff;
    var done = false;
    var failed = false;
    while !done && !failed {
        if in_pos == in_len && input_offset < request.stored_size {
            let count = min((request.stored_size - input_offset) as i64, input_buffer.len);
            if gpack::native_file_read_at(request.handle, request.payload_offset + input_offset, input_buffer[..count]) != count {
                set_error(error, "I/O error reading compressed asset payload");
                failed = true;
                break;
            }
            in_pos = 0;
            in_len = count;
        }
        let dst = if full_output {
            let start = decoded_total as i64;
            buffer[start..min(start + STREAM_CHUNK_SIZE, buffer.len)]
        } else {
            buffer[..]
        };
        let result = gpack::native_zstd_decompress_step(context, input_buffer[in_pos..in_len], dst);
        if result == 0xffffffffffffffff {
            set_error(error, "corrupt Zstandard frame");
            failed = true;
            break;
        }
        let consumed = ((result >> 32) & 0x7fffffff) as i64;
        let produced = (result & 0x7fffffff) as i64;
        done = result & 0x8000000000000000 != 0;
        if consumed == 0 && produced == 0 && !done {
            set_error(error, "stalled or truncated Zstandard frame");
            failed = true;
            break;
        }
        if produced > 0 {
            if (produced as u64) > request.size - decoded_total {
                set_error(error, "Zstandard frame exceeds declared uncompressed size");
                failed = true;
                break;
            }
            crc_state = format::crc32_update(crc_state, dst[..produced]);
            decoded_total += produced as u64;
        }
        in_pos += consumed;
        input_offset += consumed as u64;
    }
    gpack::native_zstd_decompress_end(context);
    if failed { return false; }
    if !done || input_offset != request.stored_size || decoded_total != request.size {
        set_error(error, "Zstandard payload is not one complete frame matching declared size");
        return false;
    }
    if ~crc_state != request.content_crc32 {
        set_error(error, "asset content CRC32 mismatch");
        return false;
    }
    return true;
}

fn read_request(request: ReadRequest, out: u8[>..]&, error: u8[>..]&) -> bool {
    out.clear();
    error.clear();
    if !valid_read_request(request, error) { return false; }
    out.resize(request.size as i64, 0);
    if request.codec == format::RAW {
        if request.size == 0 { return true; }
        if gpack::native_file_read_at(request.handle, request.payload_offset, out) != request.size as i64 {
            out.clear();
            set_error(error, "I/O error reading raw asset payload");
            return false;
        }
    } else if request.stored_size <= SMALL_FRAME_ONE_SHOT_MAX {
        var encoded: u8[>..] = [];
        encoded.resize(request.stored_size as i64, 0);
        if gpack::native_file_read_at(request.handle, request.payload_offset, encoded) != request.stored_size as i64 {
            out.clear();
            set_error(error, "I/O error reading compressed asset payload");
            return false;
        }
        if gpack::native_zstd_decompress_one_shot(encoded, out, window_log(request.size)) == 0 {
            out.clear();
            set_error(error, "corrupt or non-single-frame Zstandard payload");
            return false;
        }
    } else {
        var input_buffer: u8[>..] = [];
        input_buffer.resize(min(request.stored_size as i64, STREAM_CHUNK_SIZE), 0);
        if !zstd_stream_decode(request, out, input_buffer, true, error) {
            out.clear();
            return false;
        }
        return true;
    }
    if format::crc32(out) != request.content_crc32 {
        out.clear();
        set_error(error, "asset content CRC32 mismatch");
        return false;
    }
    return true;
}

fn verify_request(request: ReadRequest, scratch: u8[>..]&, input_buffer: u8[>..]&, error: u8[>..]&) -> bool {
    error.clear();
    if !valid_read_request(request, error) { return false; }
    if request.size == 0 { return true; }
    if request.codec == format::RAW {
        var crc_state: u32 = 0xffffffff;
        var offset:    u64 = 0;
        while offset < request.size {
            let count = min((request.size - offset) as i64, scratch.len);
            let chunk = scratch[..count];
            if gpack::native_file_read_at(request.handle, request.payload_offset + offset, chunk) != count {
                set_error(error, "I/O error reading raw asset payload");
                return false;
            }
            crc_state = format::crc32_update(crc_state, chunk);
            offset += count as u64;
        }
        if ~crc_state != request.content_crc32 {
            set_error(error, "asset content CRC32 mismatch");
            return false;
        }
        return true;
    }
    return zstd_stream_decode(request, scratch, input_buffer, false, error);
}

fn window_log(size: u64) -> i32 {
    var power: u64 = 1;
    var log:   i32 = 0;
    while power < size && log < 31 { power <<= 1; log++; }
    return max(10, log);
}

// A flat request can cross Goose's typed worker queues, so callers can read one
// open handle concurrently without sharing mutable Goose state.
thread_fn read_worker(request: ReadRequest) {
    var bytes: u8[>..] = [];
    var error: u8[>..] = [];
    let ok = read_request(request, bytes, error);
    assert(qput(ReadResult { request.ticket, ok, copy(bytes), copy(error) }));
}

thread_fn verify_worker() {
    var scratch: u8[>..] = [];
    scratch.resize(STREAM_CHUNK_SIZE, 0);
    var input_buffer: u8[>..] = [];
    input_buffer.resize(STREAM_CHUNK_SIZE, 0);
    var error: u8[>..] = [];
    loop {
        let job = qget<VerifyJob>();
        if job.stop { return; }
        let ok = verify_request(job.request, scratch, input_buffer, error);
        assert(qput(VerifyResult { job.request.ticket, ok, copy(error) }));
    }
}

// Reads one complete asset into out with a diagnostic error message on failure.
fn read(archive: Archive&, path: const u8[:], out: u8[>..]&, error: u8[>..]&, max_asset_size: u64 = DEFAULT_MAX_ASSET_SIZE) -> bool {
    out.clear();
    let req, ok = request(archive, path, error, 0, max_asset_size);
    if !ok { return false; }
    return read_request(req, out, error);
}

fn verify(path: const u8[:], verified_count: u64&, total_bytes: u64&,
          failed_path: u8[>..]&, error: u8[>..]&,
          workers: i64 = 4, max_asset_size: u64 = DEFAULT_MAX_ASSET_SIZE) -> bool {
    verified_count = 0;
    total_bytes = 0;
    failed_path.clear();
    error.clear();
    if workers < 1 || workers > 16 {
        set_error(error, "worker count must be between 1 and 16");
        return false;
    }
    var archive = Archive { .. };
    if !open(path, archive, error) { return false; }
    let total = archive.entries.len;
    if workers == 1 || total <= 1 {
        var scratch:      u8[>..] = [];
        var input_buffer: u8[>..] = [];
        if total > 0 {
            scratch.resize(STREAM_CHUNK_SIZE, 0);
            input_buffer.resize(STREAM_CHUNK_SIZE, 0);
        }
        var verify_err: u8[>..] = [];
        for i in total {
            let entry, _ = entry_at(archive, i);
            let req, req_ok = request(archive, entry.path, verify_err, i as u64, max_asset_size);
            if !req_ok {
                failed_path.append(entry.path);
                set_error(error, verify_err);
                close(archive);
                return false;
            }
            if !verify_request(req, scratch, input_buffer, verify_err) {
                failed_path.append(entry.path);
                set_error(error, verify_err);
                close(archive);
                return false;
            }
            verified_count += 1;
            total_bytes += entry.uncompressed_size;
        }
        close(archive);
        return true;
    }

    let pool_size = min(workers, total);
    qlimit<VerifyJob>(pool_size);
    qlimit<VerifyResult>(pool_size);
    var handles: i64[>..] = [];
    for _ in pool_size { handles.push(thread_spawn(verify_worker)); }
    var next_index: i64 = 0;
    var in_flight:  i64 = 0;
    var pre_failed = false;
    var pre_failed_index: i64 = 0;
    var failed = false;
    var bad_ticket: u64     = 0;
    var bad_error:  u8[>..] = [];
    var verify_err: u8[>..] = [];
    while (next_index < total && !failed && !pre_failed) || in_flight > 0 {
        while !failed && !pre_failed && in_flight < pool_size && next_index < total {
            let entry, _ = entry_at(archive, next_index);
            let req, req_ok = request(archive, entry.path, verify_err, next_index as u64, max_asset_size);
            if !req_ok {
                pre_failed = true;
                pre_failed_index = next_index;
                break;
            }
            assert(qput(VerifyJob { false, req }));
            in_flight += 1;
            next_index += 1;
        }
        if in_flight > 0 {
            let result = qget<VerifyResult>();
            in_flight -= 1;
            if !result.ok {
                if !failed || result.ticket < bad_ticket {
                    bad_ticket = result.ticket;
                    bad_error.clear();
                    bad_error.append(result.error);
                }
                failed = true;
            } else {
                verified_count += 1;
                total_bytes += archive.entries[result.ticket as i64].uncompressed_size;
            }
        }
    }
    let stop_req = ReadRequest { 0, 0, 0, 0, 0, 0, 0 };
    for _ in pool_size { assert(qput(VerifyJob { true, stop_req })); }
    for handle in handles { thread_wait(handle); }
    if failed || pre_failed {
        if failed && (!pre_failed || bad_ticket < pre_failed_index as u64) {
            let failed_entry, _ = entry_at(archive, bad_ticket as i64);
            failed_path.append(failed_entry.path);
            set_error(error, if bad_error.len > 0 { bad_error } else { "payload decode or CRC32/frame verification failed" });
        } else {
            let pre_entry, _ = entry_at(archive, pre_failed_index);
            failed_path.append(pre_entry.path);
            set_error(error, if verify_err.len > 0 { verify_err } else { "asset exceeds configured max size or invalid metadata" });
        }
        close(archive);
        return false;
    }
    close(archive);
    return true;
}
