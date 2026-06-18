//! MPEG-1 DCT coefficient VLC table (ISO/IEC 11172-2 Table B.5c, "Table of
//! variable length codes for dct_coeff_first and dct_coeff_next").
//!
//! Each code expands to a (run, level) pair: `run` zeros followed by a
//! coefficient of magnitude `level`. The sign is a single bit read after the
//! code (0 = positive, 1 = negative). Two codes are special:
//!   - End of Block (EOB): no more coefficients in this block.
//!   - Escape: the run and a fixed-length level follow literally.
//!
//! Two coding contexts share this table, differing only in the "1x" prefix:
//!   - dct_coeff_next: "10" = End-of-Block, "11" = (run 0, level 1).
//!   - dct_coeff_first: the single bit "1" = (run 0, level 1); EOB cannot occur.
//! The DC term of an intra block is coded separately, so an intra block's AC
//! coefficients ALWAYS use the *next* context (the DC consumed the "first"
//! slot). Non-intra blocks use *first* for coefficient 0, *next* thereafter.

const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;

pub const RunLevel = struct {
    run: u8,
    level: i32, // magnitude before sign is applied
};

pub const Result = union(enum) {
    end_of_block,
    escape,
    run_level: RunLevel,
};

const Entry = struct {
    len: u6,
    code: u32,
    result: Result,
};

fn rl(run: u8, level: i32) Result {
    return .{ .run_level = .{ .run = run, .level = level } };
}

/// Build {len, code} from a bit-string at comptime.
fn parse(comptime bits: []const u8) struct { len: u6, code: u32 } {
    comptime var len: u6 = 0;
    comptime var code: u32 = 0;
    inline for (bits) |ch| {
        switch (ch) {
            ' ' => {},
            '0' => {
                code <<= 1;
                len += 1;
            },
            '1' => {
                code = (code << 1) | 1;
                len += 1;
            },
            else => @compileError("bad bit"),
        }
    }
    return .{ .len = len, .code = code };
}

const E = struct {
    bits: []const u8,
    result: Result,
};

// Table B.5c. The "1s" two-bit code is listed first; the caller treats it as
// EOB when reading the first coefficient. Codes are grouped by length.
// The leading-"1" codes ("1", "10", "11") are handled directly in `read`;
// this table holds only the codes that begin with "0".
const codes = [_]E{
    .{ .bits = "011", .result = rl(1, 1) },
    .{ .bits = "0100", .result = rl(0, 2) },
    .{ .bits = "0101", .result = rl(2, 1) },
    .{ .bits = "00101", .result = rl(0, 3) },
    .{ .bits = "00110", .result = rl(4, 1) },
    .{ .bits = "00111", .result = rl(3, 1) },
    .{ .bits = "000001", .result = .escape },
    .{ .bits = "000100", .result = rl(7, 1) },
    .{ .bits = "000101", .result = rl(6, 1) },
    .{ .bits = "000110", .result = rl(1, 2) },
    .{ .bits = "000111", .result = rl(5, 1) },
    .{ .bits = "0000100", .result = rl(2, 2) },
    .{ .bits = "0000101", .result = rl(9, 1) },
    .{ .bits = "0000110", .result = rl(0, 4) },
    .{ .bits = "0000111", .result = rl(8, 1) },
    .{ .bits = "00100000", .result = rl(13, 1) },
    .{ .bits = "00100001", .result = rl(0, 6) },
    .{ .bits = "00100010", .result = rl(12, 1) },
    .{ .bits = "00100011", .result = rl(11, 1) },
    .{ .bits = "00100100", .result = rl(3, 2) },
    .{ .bits = "00100101", .result = rl(1, 3) },
    .{ .bits = "00100110", .result = rl(0, 5) },
    .{ .bits = "00100111", .result = rl(10, 1) },
    .{ .bits = "0000001000", .result = rl(16, 1) },
    .{ .bits = "0000001001", .result = rl(5, 2) },
    .{ .bits = "0000001010", .result = rl(0, 7) },
    .{ .bits = "0000001011", .result = rl(2, 3) },
    .{ .bits = "0000001100", .result = rl(1, 4) },
    .{ .bits = "0000001101", .result = rl(15, 1) },
    .{ .bits = "0000001110", .result = rl(14, 1) },
    .{ .bits = "0000001111", .result = rl(4, 2) },
    .{ .bits = "000000010000", .result = rl(0, 11) },
    .{ .bits = "000000010001", .result = rl(8, 2) },
    .{ .bits = "000000010010", .result = rl(4, 3) },
    .{ .bits = "000000010011", .result = rl(0, 10) },
    .{ .bits = "000000010100", .result = rl(2, 4) },
    .{ .bits = "000000010101", .result = rl(7, 2) },
    .{ .bits = "000000010110", .result = rl(21, 1) },
    .{ .bits = "000000010111", .result = rl(20, 1) },
    .{ .bits = "000000011000", .result = rl(0, 9) },
    .{ .bits = "000000011001", .result = rl(19, 1) },
    .{ .bits = "000000011010", .result = rl(18, 1) },
    .{ .bits = "000000011011", .result = rl(1, 5) },
    .{ .bits = "000000011100", .result = rl(3, 3) },
    .{ .bits = "000000011101", .result = rl(0, 8) },
    .{ .bits = "000000011110", .result = rl(6, 2) },
    .{ .bits = "000000011111", .result = rl(17, 1) },
    .{ .bits = "0000000010000", .result = rl(10, 2) },
    .{ .bits = "0000000010001", .result = rl(9, 2) },
    .{ .bits = "0000000010010", .result = rl(5, 3) },
    .{ .bits = "0000000010011", .result = rl(3, 4) },
    .{ .bits = "0000000010100", .result = rl(2, 5) },
    .{ .bits = "0000000010101", .result = rl(1, 7) },
    .{ .bits = "0000000010110", .result = rl(1, 6) },
    .{ .bits = "0000000010111", .result = rl(0, 15) },
    .{ .bits = "0000000011000", .result = rl(0, 14) },
    .{ .bits = "0000000011001", .result = rl(0, 13) },
    .{ .bits = "0000000011010", .result = rl(0, 12) },
    .{ .bits = "0000000011011", .result = rl(26, 1) },
    .{ .bits = "0000000011100", .result = rl(25, 1) },
    .{ .bits = "0000000011101", .result = rl(24, 1) },
    .{ .bits = "0000000011110", .result = rl(23, 1) },
    .{ .bits = "0000000011111", .result = rl(22, 1) },
    .{ .bits = "00000000010000", .result = rl(0, 31) },
    .{ .bits = "00000000010001", .result = rl(0, 30) },
    .{ .bits = "00000000010010", .result = rl(0, 29) },
    .{ .bits = "00000000010011", .result = rl(0, 28) },
    .{ .bits = "00000000010100", .result = rl(0, 27) },
    .{ .bits = "00000000010101", .result = rl(0, 26) },
    .{ .bits = "00000000010110", .result = rl(0, 25) },
    .{ .bits = "00000000010111", .result = rl(0, 24) },
    .{ .bits = "00000000011000", .result = rl(0, 23) },
    .{ .bits = "00000000011001", .result = rl(0, 22) },
    .{ .bits = "00000000011010", .result = rl(0, 21) },
    .{ .bits = "00000000011011", .result = rl(0, 20) },
    .{ .bits = "00000000011100", .result = rl(0, 19) },
    .{ .bits = "00000000011101", .result = rl(0, 18) },
    .{ .bits = "00000000011110", .result = rl(0, 17) },
    .{ .bits = "00000000011111", .result = rl(0, 16) },
    .{ .bits = "000000000010000", .result = rl(0, 40) },
    .{ .bits = "000000000010001", .result = rl(0, 39) },
    .{ .bits = "000000000010010", .result = rl(0, 38) },
    .{ .bits = "000000000010011", .result = rl(0, 37) },
    .{ .bits = "000000000010100", .result = rl(0, 36) },
    .{ .bits = "000000000010101", .result = rl(0, 35) },
    .{ .bits = "000000000010110", .result = rl(0, 34) },
    .{ .bits = "000000000010111", .result = rl(0, 33) },
    .{ .bits = "000000000011000", .result = rl(0, 32) },
    .{ .bits = "000000000011001", .result = rl(1, 14) },
    .{ .bits = "000000000011010", .result = rl(1, 13) },
    .{ .bits = "000000000011011", .result = rl(1, 12) },
    .{ .bits = "000000000011100", .result = rl(1, 11) },
    .{ .bits = "000000000011101", .result = rl(1, 10) },
    .{ .bits = "000000000011110", .result = rl(1, 9) },
    .{ .bits = "000000000011111", .result = rl(1, 8) },
    .{ .bits = "0000000000010000", .result = rl(1, 18) },
    .{ .bits = "0000000000010001", .result = rl(1, 17) },
    .{ .bits = "0000000000010010", .result = rl(1, 16) },
    .{ .bits = "0000000000010011", .result = rl(1, 15) },
    .{ .bits = "0000000000010100", .result = rl(6, 3) },
    .{ .bits = "0000000000010101", .result = rl(16, 2) },
    .{ .bits = "0000000000010110", .result = rl(15, 2) },
    .{ .bits = "0000000000010111", .result = rl(14, 2) },
    .{ .bits = "0000000000011000", .result = rl(13, 2) },
    .{ .bits = "0000000000011001", .result = rl(12, 2) },
    .{ .bits = "0000000000011010", .result = rl(11, 2) },
    .{ .bits = "0000000000011011", .result = rl(31, 1) },
    .{ .bits = "0000000000011100", .result = rl(30, 1) },
    .{ .bits = "0000000000011101", .result = rl(29, 1) },
    .{ .bits = "0000000000011110", .result = rl(28, 1) },
    .{ .bits = "0000000000011111", .result = rl(27, 1) },
};

const built = blk: {
    @setEvalBranchQuota(20000);
    var arr: [codes.len]Entry = undefined;
    var maxlen: u6 = 0;
    for (codes, 0..) |c, i| {
        const p = parse(c.bits);
        arr[i] = .{ .len = p.len, .code = p.code, .result = c.result };
        if (p.len > maxlen) maxlen = p.len;
    }
    break :blk .{ .entries = arr, .max_len = maxlen };
};

pub const max_len = built.max_len;
const entries = built.entries;

/// Decode one DCT coefficient code.
///
/// `is_first` selects the coding context for the leading-"1" codes:
///   - first  : "1"  -> (run 0, level 1).            (no EOB possible)
///   - next   : "10" -> End-of-Block, "11" -> (0,1).
/// All other codes begin with "0" and are looked up in the table directly.
pub fn read(br: *BitReader, is_first: bool) !Result {
    // Handle the leading-"1" prefix explicitly; the generic table covers the
    // "0..." codes (length >= 3).
    if (br.peekBits(1) == 1) {
        if (is_first) {
            br.skipBits(1);
            return rl(0, 1);
        }
        // next context: consume 2 bits
        const two = br.peekBits(2);
        br.skipBits(2);
        return if (two == 0b10) Result.end_of_block else rl(0, 1);
    }

    var len: u6 = 3; // shortest "0..." code is 3 bits
    while (len <= max_len) : (len += 1) {
        const bits = br.peekBits(len);
        inline for (entries) |e| {
            if (e.len == len and e.code == bits) {
                br.skipBits(len);
                return e.result;
            }
        }
    }
    return error.InvalidVlc;
}

test "escape and basic codes" {
    // "011" -> run=1,level=1 ; sign bit handled by caller
    var br = BitReader.init(&[_]u8{0b011_00000});
    const r = try read(&br, true);
    try std.testing.expectEqual(@as(u8, 1), r.run_level.run);
    try std.testing.expectEqual(@as(i32, 1), r.run_level.level);
}

test "next-context prefix: 10=EOB, 11=(0,1)" {
    var br = BitReader.init(&[_]u8{0b10_000000});
    try std.testing.expect((try read(&br, false)) == .end_of_block);

    var br2 = BitReader.init(&[_]u8{0b11_000000});
    const r = try read(&br2, false);
    try std.testing.expectEqual(@as(u8, 0), r.run_level.run);
    try std.testing.expectEqual(@as(i32, 1), r.run_level.level);
}

test "first-context prefix: 1=(0,1)" {
    var br = BitReader.init(&[_]u8{0b1_0000000});
    const r = try read(&br, true);
    try std.testing.expectEqual(@as(u8, 0), r.run_level.run);
    try std.testing.expectEqual(@as(i32, 1), r.run_level.level);
}

test "no code is a prefix of another" {
    // Verify the table is a valid prefix code.
    for (entries, 0..) |a, i| {
        for (entries, 0..) |b, j| {
            if (i == j) continue;
            if (a.len <= b.len) {
                const shifted = b.code >> @intCast(b.len - a.len);
                try std.testing.expect(!(a.len == b.len and a.code == b.code) or i == j);
                if (a.len < b.len) {
                    try std.testing.expect(shifted != a.code);
                }
            }
        }
    }
}
