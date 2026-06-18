//! MPEG-1 variable-length code (VLC) tables — ISO/IEC 11172-2 Annex B.
//!
//! MPEG-1 packs symbols with Huffman-style prefix codes: frequent symbols get
//! short codes, rare ones get long codes, and no code is a prefix of another.
//! The decoder reads bits one at a time until the accumulated bits match a
//! table entry.
//!
//! Codes are written here as human-readable bit-strings (e.g. "0000 0101 11")
//! so they can be checked against the spec by eye — transcription errors in
//! these tables are the classic way a from-scratch decoder produces garbage.

const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;

/// A single prefix code mapped to an integer value.
pub const Code = struct {
    bits: []const u8, // e.g. "0001 1" (spaces ignored)
    value: i32,
};

/// Parsed form: numeric code + its bit length.
const Entry = struct {
    len: u6,
    code: u32,
    value: i32,
};

/// Compile a list of bit-string codes into a searchable table.
pub fn Table(comptime codes: []const Code) type {
    // Convert each bit-string into {len, code} at comptime.
    comptime var entries: [codes.len]Entry = undefined;
    comptime var maxlen: u6 = 0;
    comptime {
        for (codes, 0..) |c, i| {
            var len: u6 = 0;
            var code: u32 = 0;
            for (c.bits) |ch| {
                switch (ch) {
                    ' ' => {},
                    '0' => {
                        code = (code << 1);
                        len += 1;
                    },
                    '1' => {
                        code = (code << 1) | 1;
                        len += 1;
                    },
                    else => @compileError("bad bit char in VLC code"),
                }
            }
            entries[i] = .{ .len = len, .code = code, .value = c.value };
            if (len > maxlen) maxlen = len;
        }
    }
    const final_entries = entries;
    const final_max = maxlen;

    return struct {
        pub const max_len = final_max;
        pub const table = final_entries;

        /// Read and decode one symbol. Returns error.InvalidVlc if no code matches.
        pub fn read(br: *BitReader) !i32 {
            // Try increasing lengths; a prefix code is uniquely decodable so
            // the first full match at the shortest matching length is correct.
            var len: u6 = 1;
            while (len <= max_len) : (len += 1) {
                const bits = br.peekBits(len);
                inline for (table) |e| {
                    if (e.len == len and e.code == bits) {
                        br.skipBits(len);
                        return e.value;
                    }
                }
            }
            return error.InvalidVlc;
        }
    };
}

// ---------------------------------------------------------------------------
// Table B.1 — macroblock_address_increment
// Values 1..33; the two special codes are handled by the caller.
// ---------------------------------------------------------------------------
pub const MB_ESCAPE: i32 = 34; // macroblock_escape: add 33 to the increment
pub const MB_STUFFING: i32 = 35; // macroblock_stuffing: ignore

pub const mb_addr_inc = Table(&.{
    .{ .bits = "1", .value = 1 },
    .{ .bits = "011", .value = 2 },
    .{ .bits = "010", .value = 3 },
    .{ .bits = "0011", .value = 4 },
    .{ .bits = "0010", .value = 5 },
    .{ .bits = "0001 1", .value = 6 },
    .{ .bits = "0001 0", .value = 7 },
    .{ .bits = "0000 111", .value = 8 },
    .{ .bits = "0000 110", .value = 9 },
    .{ .bits = "0000 1011", .value = 10 },
    .{ .bits = "0000 1010", .value = 11 },
    .{ .bits = "0000 1001", .value = 12 },
    .{ .bits = "0000 1000", .value = 13 },
    .{ .bits = "0000 0111", .value = 14 },
    .{ .bits = "0000 0110", .value = 15 },
    .{ .bits = "0000 0101 11", .value = 16 },
    .{ .bits = "0000 0101 10", .value = 17 },
    .{ .bits = "0000 0101 01", .value = 18 },
    .{ .bits = "0000 0101 00", .value = 19 },
    .{ .bits = "0000 0100 11", .value = 20 },
    .{ .bits = "0000 0100 10", .value = 21 },
    .{ .bits = "0000 0100 011", .value = 22 },
    .{ .bits = "0000 0100 010", .value = 23 },
    .{ .bits = "0000 0100 001", .value = 24 },
    .{ .bits = "0000 0100 000", .value = 25 },
    .{ .bits = "0000 0011 111", .value = 26 },
    .{ .bits = "0000 0011 110", .value = 27 },
    .{ .bits = "0000 0011 101", .value = 28 },
    .{ .bits = "0000 0011 100", .value = 29 },
    .{ .bits = "0000 0011 011", .value = 30 },
    .{ .bits = "0000 0011 010", .value = 31 },
    .{ .bits = "0000 0011 001", .value = 32 },
    .{ .bits = "0000 0011 000", .value = 33 },
    .{ .bits = "0000 0001 111", .value = MB_STUFFING },
    .{ .bits = "0000 0001 000", .value = MB_ESCAPE },
});

// ---------------------------------------------------------------------------
// Macroblock type flags. Bit field packed into the VLC value:
//   bit0 = macroblock_quant
//   bit1 = macroblock_motion_forward
//   bit2 = macroblock_motion_backward
//   bit3 = macroblock_pattern
//   bit4 = macroblock_intra
// ---------------------------------------------------------------------------
pub const MB_QUANT: i32 = 1 << 0;
pub const MB_MOTION_FWD: i32 = 1 << 1;
pub const MB_MOTION_BWD: i32 = 1 << 2;
pub const MB_PATTERN: i32 = 1 << 3;
pub const MB_INTRA: i32 = 1 << 4;

// Table B.2 — I-picture macroblock_type
pub const mb_type_i = Table(&.{
    .{ .bits = "1", .value = MB_INTRA },
    .{ .bits = "01", .value = MB_INTRA | MB_QUANT },
});

// Table B.3 — P-picture macroblock_type
pub const mb_type_p = Table(&.{
    .{ .bits = "1", .value = MB_MOTION_FWD | MB_PATTERN },
    .{ .bits = "01", .value = MB_PATTERN },
    .{ .bits = "001", .value = MB_MOTION_FWD },
    .{ .bits = "0001 1", .value = MB_INTRA },
    .{ .bits = "0001 0", .value = MB_QUANT | MB_MOTION_FWD | MB_PATTERN },
    .{ .bits = "0000 1", .value = MB_QUANT | MB_PATTERN },
    .{ .bits = "0000 01", .value = MB_QUANT | MB_INTRA },
});

// ---------------------------------------------------------------------------
// Table B.4 — motion_code (signed, -16..16)
// ---------------------------------------------------------------------------
pub const motion_code = Table(&.{
    .{ .bits = "0000 0011 001", .value = -16 },
    .{ .bits = "0000 0011 011", .value = -15 },
    .{ .bits = "0000 0011 101", .value = -14 },
    .{ .bits = "0000 0011 111", .value = -13 },
    .{ .bits = "0000 0100 001", .value = -12 },
    .{ .bits = "0000 0100 011", .value = -11 },
    .{ .bits = "0000 0100 11", .value = -10 },
    .{ .bits = "0000 0101 01", .value = -9 },
    .{ .bits = "0000 0101 11", .value = -8 },
    .{ .bits = "0000 0111", .value = -7 },
    .{ .bits = "0000 1001", .value = -6 },
    .{ .bits = "0000 1011", .value = -5 },
    .{ .bits = "0000 111", .value = -4 },
    .{ .bits = "0001 1", .value = -3 },
    .{ .bits = "0011", .value = -2 },
    .{ .bits = "011", .value = -1 },
    .{ .bits = "1", .value = 0 },
    .{ .bits = "010", .value = 1 },
    .{ .bits = "0010", .value = 2 },
    .{ .bits = "0001 0", .value = 3 },
    .{ .bits = "0000 110", .value = 4 },
    .{ .bits = "0000 1010", .value = 5 },
    .{ .bits = "0000 1000", .value = 6 },
    .{ .bits = "0000 0110", .value = 7 },
    .{ .bits = "0000 0101 10", .value = 8 },
    .{ .bits = "0000 0101 00", .value = 9 },
    .{ .bits = "0000 0100 10", .value = 10 },
    .{ .bits = "0000 0100 010", .value = 11 },
    .{ .bits = "0000 0100 000", .value = 12 },
    .{ .bits = "0000 0011 110", .value = 13 },
    .{ .bits = "0000 0011 100", .value = 14 },
    .{ .bits = "0000 0011 010", .value = 15 },
    .{ .bits = "0000 0011 000", .value = 16 },
});

// ---------------------------------------------------------------------------
// Table B.5a — dct_dc_size_luminance, B.5b — dct_dc_size_chrominance
// Value = number of additional bits to read for the DC differential.
// ---------------------------------------------------------------------------
pub const dct_dc_size_luma = Table(&.{
    .{ .bits = "100", .value = 0 },
    .{ .bits = "00", .value = 1 },
    .{ .bits = "01", .value = 2 },
    .{ .bits = "101", .value = 3 },
    .{ .bits = "110", .value = 4 },
    .{ .bits = "1110", .value = 5 },
    .{ .bits = "1111 0", .value = 6 },
    .{ .bits = "1111 10", .value = 7 },
    .{ .bits = "1111 110", .value = 8 },
});

pub const dct_dc_size_chroma = Table(&.{
    .{ .bits = "00", .value = 0 },
    .{ .bits = "01", .value = 1 },
    .{ .bits = "10", .value = 2 },
    .{ .bits = "110", .value = 3 },
    .{ .bits = "1110", .value = 4 },
    .{ .bits = "1111 0", .value = 5 },
    .{ .bits = "1111 10", .value = 6 },
    .{ .bits = "1111 110", .value = 7 },
    .{ .bits = "1111 1110", .value = 8 },
});


// ----------------------------------------------------------------------------
// Table B.9 — coded_block_pattern (CBP). The 6-bit value flags which of the
// 6 blocks (4 luma + 2 chroma, MSB first) carry coefficients in a non-intra
// macroblock. Generated by walking the authoritative pl_mpeg CBP tree.
// ----------------------------------------------------------------------------
pub const coded_block_pattern = Table(&.{
    .{ .bits = "111", .value = 60 },
    .{ .bits = "1010", .value = 32 },
    .{ .bits = "1011", .value = 16 },
    .{ .bits = "1100", .value = 8 },
    .{ .bits = "1101", .value = 4 },
    .{ .bits = "01000", .value = 62 },
    .{ .bits = "01001", .value = 2 },
    .{ .bits = "01010", .value = 61 },
    .{ .bits = "01011", .value = 1 },
    .{ .bits = "01100", .value = 56 },
    .{ .bits = "01101", .value = 52 },
    .{ .bits = "01110", .value = 44 },
    .{ .bits = "01111", .value = 28 },
    .{ .bits = "10000", .value = 40 },
    .{ .bits = "10001", .value = 20 },
    .{ .bits = "10010", .value = 48 },
    .{ .bits = "10011", .value = 12 },
    .{ .bits = "001100", .value = 63 },
    .{ .bits = "001101", .value = 3 },
    .{ .bits = "001110", .value = 36 },
    .{ .bits = "001111", .value = 24 },
    .{ .bits = "0010000", .value = 34 },
    .{ .bits = "0010001", .value = 18 },
    .{ .bits = "0010010", .value = 10 },
    .{ .bits = "0010011", .value = 6 },
    .{ .bits = "0010100", .value = 33 },
    .{ .bits = "0010101", .value = 17 },
    .{ .bits = "0010110", .value = 9 },
    .{ .bits = "0010111", .value = 5 },
    .{ .bits = "00000100", .value = 58 },
    .{ .bits = "00000101", .value = 54 },
    .{ .bits = "00000110", .value = 46 },
    .{ .bits = "00000111", .value = 30 },
    .{ .bits = "00001000", .value = 57 },
    .{ .bits = "00001001", .value = 53 },
    .{ .bits = "00001010", .value = 45 },
    .{ .bits = "00001011", .value = 29 },
    .{ .bits = "00001100", .value = 38 },
    .{ .bits = "00001101", .value = 26 },
    .{ .bits = "00001110", .value = 37 },
    .{ .bits = "00001111", .value = 25 },
    .{ .bits = "00010000", .value = 43 },
    .{ .bits = "00010001", .value = 23 },
    .{ .bits = "00010010", .value = 51 },
    .{ .bits = "00010011", .value = 15 },
    .{ .bits = "00010100", .value = 42 },
    .{ .bits = "00010101", .value = 22 },
    .{ .bits = "00010110", .value = 50 },
    .{ .bits = "00010111", .value = 14 },
    .{ .bits = "00011000", .value = 41 },
    .{ .bits = "00011001", .value = 21 },
    .{ .bits = "00011010", .value = 49 },
    .{ .bits = "00011011", .value = 13 },
    .{ .bits = "00011100", .value = 35 },
    .{ .bits = "00011101", .value = 19 },
    .{ .bits = "00011110", .value = 11 },
    .{ .bits = "00011111", .value = 7 },
    .{ .bits = "000000010", .value = 39 },
    .{ .bits = "000000011", .value = 27 },
    .{ .bits = "000000100", .value = 59 },
    .{ .bits = "000000101", .value = 55 },
    .{ .bits = "000000110", .value = 47 },
    .{ .bits = "000000111", .value = 31 },
});

test "mb_addr_inc decodes basic codes" {
    var br = BitReader.init(&[_]u8{0b1_011_010_0}); // 1, 011, 010, ...
    try std.testing.expectEqual(@as(i32, 1), try mb_addr_inc.read(&br));
    try std.testing.expectEqual(@as(i32, 2), try mb_addr_inc.read(&br));
    try std.testing.expectEqual(@as(i32, 3), try mb_addr_inc.read(&br));
}

test "dc size luma" {
    // "100"=0, "00"=1, "01"=2
    var br = BitReader.init(&[_]u8{0b100_00_01_0});
    try std.testing.expectEqual(@as(i32, 0), try dct_dc_size_luma.read(&br));
    try std.testing.expectEqual(@as(i32, 1), try dct_dc_size_luma.read(&br));
    try std.testing.expectEqual(@as(i32, 2), try dct_dc_size_luma.read(&br));
}
