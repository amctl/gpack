import gpack from "../src/gpack";
import gpack.pack;
import gpack.reader;
import gpack.format;
import os;

thread_fn mutate_source() {
    sleep_ms(5);
    qput(write_file("build/pack-read-mutable-input/mutable.bin", "changed"));
}

fn has_gpack_temporary(directory: const u8[:]) -> bool {
    var names: u8[>..] = [];
    if !list_dir(directory, names) { return true; }
    var start = 0;
    while start < names.len {
        var end = start;
        while end < names.len && names[end] != '\n' { end++; }
        let name = names[start..end];
        if name.len >= 10 {
            for i in 0..name.len - 9 {
                if name[i..i + 10] == "gpack-tmp-" { return true; }
            }
        }
        start = end + 1;
    }
    return false;
}

fn write_frame_variant(source_path: const u8[:], entry_name: const u8[:], output_path: const u8[:], concatenate: bool) -> bool {
    var archive = reader::Archive { .. };
    var open_err: u8[>..] = [];
    if !reader::open(source_path, archive, open_err) { return false; }
    let index = reader::find(archive, entry_name);
    if index < 0 { reader::close(archive); return false; }
    let entry, entry_ok = reader::entry_at(archive, index);
    if !entry_ok || entry.codec != format::ZSTD { reader::close(archive); return false; }
    var frame: u8[>..] = [];
    frame.resize(entry.stored_size as i64, 0);
    if gpack::native_file_read_at(archive.handle, entry.payload_offset, frame) != frame.len {
        reader::close(archive); return false;
    }
    var payload = copy(frame);
    if concatenate { payload.append(frame); }
    else { payload.push(0); }
    let bad_entry: format::Entry[1] = [format::Entry {
        entry_name, format::ZSTD, entry.uncompressed_size, 64, payload.len as u64, entry.content_crc32,
    }];
    let index_bytes, index_ok = format::encode_index(bad_entry);
    if !index_ok { reader::close(archive); return false; }
    let header = format::encode_header(format::Header {
        1, 64 + payload.len as u64, index_bytes.len as u64, format::crc32(index_bytes),
    });
    var damaged: u8[>..] = [];
    damaged.append(header); damaged.append(payload); damaged.append(index_bytes);
    reader::close(archive);
    return write_file(output_path, damaged);
}

fn assert_archive_golden(path: const u8[:], bytes: const u8[:]) {
    let digits = "0123456789abcdef";
    var actual: u8[>..] = [];
    for byte in bytes {
        actual.append([digits[(byte >> 4) as i64]]);
        actual.append([digits[(byte & 15) as i64]]);
    }
    var expected: u8[>..] = [];
    assert(read_file(path, expected));
    let expected_bytes = expected[..];
    let expected_text = if expected.len > 0 && expected[expected.len - 1] == '\n' {
        expected_bytes[..expected.len - 1]
    } else { expected_bytes };
    assert(actual == expected_text);
}

fn write_case_unicode_archive(path: const u8[:]) -> bool {
    let upper = "uppercase path";
    let lower = "lowercase path";
    let unicode = "UTF-8 path";
    var payload: u8[>..] = [];
    payload.append(upper);
    payload.append(lower);
    payload.append(unicode);
    let entries: format::Entry[3] = [
        format::Entry { "Case.txt", format::RAW, upper.len as u64, 64,
                        upper.len as u64, format::crc32(upper) },
        format::Entry { "case.txt", format::RAW, lower.len as u64,
                        64 + upper.len as u64, lower.len as u64,
                        format::crc32(lower) },
        format::Entry { "雪/猫.txt", format::RAW, unicode.len as u64,
                        64 + upper.len as u64 + lower.len as u64,
                        unicode.len as u64, format::crc32(unicode) },
    ];
    let index, ok = format::encode_index(entries);
    if !ok { return false; }
    let index_offset = 64 + payload.len as u64;
    let header = format::encode_header(format::Header {
        3, index_offset, index.len as u64, format::crc32(index),
    });
    var archive: u8[>..] = [];
    archive.append(header);
    archive.append(payload);
    archive.append(index);
    return write_file(path, archive);
}

fn main() {
    let root = "build/pack-read-input";
    assert(make_dir(root));
    assert(make_dir("build/pack-read-input/nested"));
    assert(write_file("build/pack-read-input/empty", ""));
    assert(write_file("build/pack-read-input/nested/small", "hello gpack"));
    let data0: u8[16] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15];
    let data1: u8[16] = [16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31];
    let data2: u8[16] = [32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47];
    let data3: u8[16] = [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63];
    assert(write_file("build/pack-read-input/parallel-0", data0));
    assert(write_file("build/pack-read-input/parallel-1", data1));
    assert(write_file("build/pack-read-input/parallel-2", data2));
    assert(write_file("build/pack-read-input/parallel-3", data3));
    var boundary: u8[>..] = [];
    for i in 1048577 { boundary.push((i % 251) as u8); }
    assert(write_file("build/pack-read-input/boundary", boundary));
    var noise:        u8[>..] = [];
    var random_state: u32     = 0x12345678;
    for _ in 65536 {
        random_state = random_state ^ (random_state << 13);
        random_state = random_state ^ (random_state >> 17);
        random_state = random_state ^ (random_state << 5);
        noise.push(random_state as u8);
    }
    assert(write_file("build/pack-read-input/incompressible", noise));
    var stream_data: u8[>..] = [];
    for _ in 1310720 {
        random_state = random_state ^ (random_state << 13);
        random_state = random_state ^ (random_state >> 17);
        random_state = random_state ^ (random_state << 5);
        stream_data.push(random_state as u8);
    }
    for _ in 524288 { stream_data.push(0x5a); }
    assert(write_file("build/pack-read-input/stream_zstd", stream_data));
    var raw_large: u8[>..] = [];
    for _ in 1179648 {
        random_state = random_state ^ (random_state << 13);
        random_state = random_state ^ (random_state >> 17);
        random_state = random_state ^ (random_state << 5);
        raw_large.push(random_state as u8);
    }
    assert(write_file("build/pack-read-input/raw_large", raw_large));

    let archive_path = "build/pack-read.gpk";
    let second_path = "build/pack-read-second.gpk";
    assert(pack::pack_directory(root, archive_path));
    assert(pack::pack_directory(root, second_path));
    var archive_bytes: u8[>..] = [];
    var second_bytes:  u8[>..] = [];
    assert(read_file(archive_path, archive_bytes));
    assert(read_file(second_path, second_bytes));
    assert(archive_bytes == second_bytes);

    let golden_path = "build/pack-read-cross-platform-golden.gpk";
    assert(pack::pack_directory("tests/fixtures/v1-golden-input", golden_path));
    var golden_bytes: u8[>..] = [];
    assert(read_file(golden_path, golden_bytes));
    var verified_count: u64     = 0;
    var verified_bytes: u64     = 0;
    var failed_path:    u8[>..] = [];
    var verify_err:     u8[>..] = [];
    assert_archive_golden("tests/fixtures/v1-golden-archive.hex", golden_bytes);
    assert(reader::verify(golden_path, verified_count, verified_bytes, failed_path, verify_err));

    var open_err: u8[>..] = [];
    var read_err: u8[>..] = [];
    let identity_path = "build/pack-read-case-unicode.gpk";
    assert(write_case_unicode_archive(identity_path));
    var identity_archive = reader::Archive { .. };
    assert(reader::open(identity_path, identity_archive, open_err) && open_err.len == 0);
    var identity_bytes: u8[>..] = [];
    assert(reader::read(identity_archive, "Case.txt", identity_bytes, read_err) && identity_bytes == "uppercase path");
    assert(reader::read(identity_archive, "case.txt", identity_bytes, read_err) && identity_bytes == "lowercase path");
    assert(reader::read(identity_archive, "雪/猫.txt", identity_bytes, read_err) && identity_bytes == "UTF-8 path");
    assert(!reader::read(identity_archive, "CASE.txt", identity_bytes, read_err) && read_err.len > 0);
    reader::close(identity_archive);

    var archive = reader::Archive { .. };
    assert(reader::open(archive_path, archive, open_err));
    var already_open_err: u8[>..] = [];
    assert(!reader::open(archive_path, archive, already_open_err) && already_open_err.len > 0);
    var bytes: u8[>..] = [];
    assert(reader::read(archive, "empty", bytes, read_err) && bytes.len == 0);
    assert(reader::read(archive, "nested/small", bytes, read_err) && bytes == "hello gpack" && read_err.len == 0);
    assert(reader::read(archive, "boundary", bytes, read_err) && bytes == boundary);
    assert(reader::read(archive, "incompressible", bytes, read_err) && bytes == noise);
    assert(reader::read(archive, "raw_large", bytes, read_err) && bytes == raw_large);
    assert(reader::read(archive, "stream_zstd", bytes, read_err) && bytes == stream_data);
    let compressed_index = reader::find(archive, "boundary");
    let raw_index = reader::find(archive, "incompressible");
    let raw_large_index = reader::find(archive, "raw_large");
    let stream_index = reader::find(archive, "stream_zstd");
    let compressed_meta, compressed_meta_ok = reader::entry_at(archive, compressed_index);
    let raw_meta, raw_meta_ok = reader::entry_at(archive, raw_index);
    let raw_large_meta, raw_large_meta_ok = reader::entry_at(archive, raw_large_index);
    let stream_meta, stream_meta_ok = reader::entry_at(archive, stream_index);
    assert(compressed_meta_ok && compressed_meta.path == "boundary" && compressed_meta.codec == format::ZSTD);
    assert(raw_meta_ok && raw_meta.codec == format::RAW);
    assert(raw_large_meta_ok && raw_large_meta.codec == format::RAW);
    assert(stream_meta_ok && stream_meta.codec == format::ZSTD);
    assert(stream_meta.stored_size > reader::SMALL_FRAME_ONE_SHOT_MAX);
    assert(!reader::read(archive, "../bad", bytes, read_err) && read_err.len > 0);
    assert(!reader::read(archive, "missing", bytes, read_err) && read_err.len > 0);
    assert(!reader::read(archive, "nested/small", bytes, read_err, 4) && read_err.len > 0);
    let _, cap_ok = reader::request(archive, "nested/small", read_err, 0, 4);
    assert(!cap_ok && read_err.len > 0);
    let r0, ok0 = reader::request(archive, "parallel-0", read_err, 0);
    let r1, ok1 = reader::request(archive, "parallel-1", read_err, 1);
    let r2, ok2 = reader::request(archive, "parallel-2", read_err, 2);
    let r3, ok3 = reader::request(archive, "parallel-3", read_err, 3);
    assert(ok0 && ok1 && ok2 && ok3);
    qlimit<reader::ReadResult>(4);
    let h0 = thread_spawn(reader::read_worker, r0);
    let h1 = thread_spawn(reader::read_worker, r1);
    let h2 = thread_spawn(reader::read_worker, r2);
    let h3 = thread_spawn(reader::read_worker, r3);
    for _ in 4 {
        let result = qget<reader::ReadResult>();
        assert(result.ok && result.error.len == 0);
        if result.ticket == 0 { assert(result.bytes == data0); }
        else if result.ticket == 1 { assert(result.bytes == data1); }
        else if result.ticket == 2 { assert(result.bytes == data2); }
        else if result.ticket == 3 { assert(result.bytes == data3); }
        else { assert(false); }
    }
    thread_wait(h0); thread_wait(h1); thread_wait(h2); thread_wait(h3);
    assert(reader::verify(archive_path, verified_count, verified_bytes, failed_path, verify_err));
    reader::close(archive);
    assert(reader::open(archive_path, archive, open_err));

    // Reject files smaller than minimum v1 size (68 bytes) or with truncated index.
    let short_path = "build/pack-read-short.gpk";
    var short_bytes: u8[>..] = [];
    short_bytes.resize(67, 0);
    assert(write_file(short_path, short_bytes));
    var bad_open_archive = reader::Archive { .. };
    assert(!reader::open(short_path, bad_open_archive, open_err) && open_err.len > 0);
    let trunc_index_path = "build/pack-read-trunc-index.gpk";
    assert(write_file(trunc_index_path, archive_bytes[..archive_bytes.len - 1]));
    assert(!reader::open(trunc_index_path, bad_open_archive, open_err) && open_err.len > 0);

    // Metadata opens successfully after payload corruption; read and verify
    // must catch both compressed-frame and raw-content corruption.
    var compressed_damage = copy(archive_bytes);
    let compressed_entry, compressed_entry_ok = reader::entry_at(archive, compressed_index);
    assert(compressed_entry_ok);
    compressed_damage[compressed_entry.payload_offset + compressed_entry.stored_size - 1] =
        compressed_damage[compressed_entry.payload_offset + compressed_entry.stored_size - 1] ^ 0x80;
    let compressed_damage_path = "build/pack-read-compressed-damage.gpk";
    assert(write_file(compressed_damage_path, compressed_damage));
    var damaged_archive = reader::Archive { .. };
    assert(reader::open(compressed_damage_path, damaged_archive, open_err));
    var zstd_err: u8[>..] = [];
    assert(!reader::read(damaged_archive, "boundary", bytes, zstd_err) && zstd_err.len > 0);
    let bad_req, bad_req_ok = reader::request(damaged_archive, "boundary", read_err, 99);
    assert(bad_req_ok);
    let bad_worker = thread_spawn(reader::read_worker, bad_req);
    let bad_worker_res = qget<reader::ReadResult>();
    assert(bad_worker_res.ticket == 99 && !bad_worker_res.ok && bad_worker_res.error.len > 0);
    thread_wait(bad_worker);
    reader::close(damaged_archive);
    assert(!reader::verify(compressed_damage_path, verified_count, verified_bytes, failed_path, verify_err));

    var raw_damage = copy(archive_bytes);
    let raw_entry, raw_entry_ok = reader::entry_at(archive, raw_index);
    assert(raw_entry_ok);
    raw_damage[raw_entry.payload_offset + raw_entry.stored_size / 2] =
        raw_damage[raw_entry.payload_offset + raw_entry.stored_size / 2] ^ 0x01;
    let raw_damage_path = "build/pack-read-raw-damage.gpk";
    assert(write_file(raw_damage_path, raw_damage));
    assert(reader::open(raw_damage_path, damaged_archive, open_err));
    var crc_err: u8[>..] = [];
    assert(!reader::read(damaged_archive, "incompressible", bytes, crc_err) && crc_err.len > 0);
    assert(crc_err != zstd_err);
    reader::close(damaged_archive);
    assert(!reader::verify(raw_damage_path, verified_count, verified_bytes, failed_path, verify_err));
    assert(failed_path == "incompressible" && verify_err.len > 0);

    // Multi-failure batch stops early and picks the lowest-index failing asset in the active window.
    var multi_damage = copy(archive_bytes);
    let p1_index = reader::find(archive, "parallel-1");
    let p3_index = reader::find(archive, "parallel-3");
    let p1_entry, p1_ok = reader::entry_at(archive, p1_index);
    let p3_entry, p3_ok = reader::entry_at(archive, p3_index);
    assert(p1_ok && p3_ok);
    multi_damage[p1_entry.payload_offset] = multi_damage[p1_entry.payload_offset] ^ 0x01;
    multi_damage[p3_entry.payload_offset] = multi_damage[p3_entry.payload_offset] ^ 0x01;
    let multi_damage_path = "build/pack-read-multi-damage.gpk";
    assert(write_file(multi_damage_path, multi_damage));
    assert(!reader::verify(multi_damage_path, verified_count, verified_bytes, failed_path, verify_err, 4));
    assert(failed_path == "parallel-1" && verify_err.len > 0);
    reader::close(archive);

    // The decoder accepts exactly one complete frame per compressed asset (both one-shot and streaming).
    assert(make_dir("build/pack-read-frame-input"));
    var frame_data: u8[>..] = [];
    for i in 262144 { frame_data.push((i % 197) as u8); }
    assert(write_file("build/pack-read-frame-input/only", frame_data));
    let frame_archive = "build/pack-read-frame.gpk";
    assert(pack::pack_directory("build/pack-read-frame-input", frame_archive));
    assert(write_frame_variant(frame_archive, "only", "build/pack-read-trailing.gpk", false));
    assert(write_frame_variant(frame_archive, "only", "build/pack-read-concatenated.gpk", true));
    assert(!reader::verify("build/pack-read-trailing.gpk", verified_count, verified_bytes, failed_path, verify_err));
    assert(!reader::verify("build/pack-read-concatenated.gpk", verified_count, verified_bytes, failed_path, verify_err));

    assert(write_frame_variant(archive_path, "stream_zstd", "build/pack-read-stream-trailing.gpk", false));
    assert(write_frame_variant(archive_path, "stream_zstd", "build/pack-read-stream-concatenated.gpk", true));
    var stream_bad = reader::Archive { .. };
    assert(reader::open("build/pack-read-stream-trailing.gpk", stream_bad, open_err));
    assert(!reader::read(stream_bad, "stream_zstd", bytes, read_err) && read_err.len > 0);
    reader::close(stream_bad);
    assert(reader::open("build/pack-read-stream-concatenated.gpk", stream_bad, open_err));
    assert(!reader::read(stream_bad, "stream_zstd", bytes, read_err) && read_err.len > 0);
    reader::close(stream_bad);

    var changing: u8[>..] = [];
    for i in 16777216 { changing.push((i % 239) as u8); }
    assert(make_dir("build/pack-read-mutable-input"));
    assert(write_file("build/pack-read-mutable-input/mutable.bin", changing));
    let mutation_output_path = "build/pack-read-mutation.gpk";
    assert(write_file(mutation_output_path, "preserve-existing-archive"));
    let mutator = thread_spawn(mutate_source);
    let pack_ok = pack::pack_directory("build/pack-read-mutable-input", mutation_output_path);
    let mutation_applied = qget<bool>();
    thread_wait(mutator);
    assert(if mutation_applied { !pack_ok } else { pack_ok });
    if mutation_applied {
        var preserved: u8[>..] = [];
        assert(read_file(mutation_output_path, preserved));
        assert(preserved == "preserve-existing-archive");
        assert(!has_gpack_temporary("build"));
    }

    assert(make_dir("build/pack-read-empty-input"));
    let empty_archive_path = "build/pack-read-empty.gpk";
    assert(pack::pack_directory("build/pack-read-empty-input/", empty_archive_path));
    var empty_archive = reader::Archive { .. };
    assert(reader::open(empty_archive_path, empty_archive, open_err));
    assert(reader::count(empty_archive) == 0);
    assert(reader::find(empty_archive, "missing") < 0);
    let _, missing_entry_ok = reader::entry_at(empty_archive, 0);
    assert(!missing_entry_ok);
    reader::close(empty_archive);
    assert(reader::verify(empty_archive_path, verified_count, verified_bytes, failed_path, verify_err));
    assert(verified_count == 0 && verified_bytes == 0);

    assert(gpack::zstd_version() == 10507);
    assert(gpack::FORMAT_MAJOR == 1 && gpack::FORMAT_MINOR == 0);

    var summary = pack::PackSummary { 0, 0, 0, 0, 0, 0, 0 };
    var pack_err: u8[>..] = [];
    let detailed_path = "build/pack-read-detailed.gpk";
    assert(pack::pack_directory_detailed(root, detailed_path, summary, pack_err));
    assert(pack_err.len == 0 && summary.entry_count == 10);
    assert(summary.empty_count == 1 && summary.zstd_count >= 2 && summary.raw_count >= 2);

    var detailed_archive = reader::Archive { .. };
    assert(reader::open(detailed_path, detailed_archive, open_err));
    assert(reader::count(detailed_archive) == 10);
    assert(reader::find(detailed_archive, "nested/small") >= 0);
    let first_entry, first_ok = reader::entry_at(detailed_archive, 0);
    assert(first_ok && first_entry.path.len > 0 && first_entry.uncompressed_size > 0);
    let archive_info = reader::info(detailed_archive);
    assert(archive_info.entry_count == 10 && archive_info.file_size == summary.archive_bytes);
    reader::close(detailed_archive);

    assert(!reader::verify(detailed_path, verified_count, verified_bytes, failed_path, verify_err, 0) && verify_err.len > 0);
    assert(!reader::verify(detailed_path, verified_count, verified_bytes, failed_path, verify_err, 17) && verify_err.len > 0);
    assert(reader::verify(detailed_path, verified_count, verified_bytes, failed_path, verify_err, 1));
    assert(verified_count == 10 && verified_bytes == summary.uncompressed_bytes);
    assert(reader::verify(detailed_path, verified_count, verified_bytes, failed_path, verify_err));
    assert(verified_count == 10 && verified_bytes == summary.uncompressed_bytes);
    assert(!reader::verify(detailed_path, verified_count, verified_bytes, failed_path, verify_err, 4, 4));
    assert(failed_path.len > 0 && verify_err.len > 0);
    assert(!reader::verify(compressed_damage_path, verified_count, verified_bytes, failed_path, verify_err));
    assert(failed_path == "boundary" && verify_err.len > 0);
    assert(!reader::verify(compressed_damage_path, verified_count, verified_bytes, failed_path, verify_err, 1));
    assert(failed_path == "boundary" && verify_err.len > 0);

    // Fixed worker pool handles many entries without spawning one thread per entry.
    assert(make_dir("build/pack-read-pool-input"));
    for i in 100 {
        assert(write_file(str("build/pack-read-pool-input/item-", i), str("pool-payload-", i)));
    }
    let pool_path = "build/pack-read-pool.gpk";
    assert(pack::pack_directory("build/pack-read-pool-input", pool_path));
    assert(reader::verify(pool_path, verified_count, verified_bytes, failed_path, verify_err));
    assert(verified_count == 100 && verify_err.len == 0);
}
