//! MPEG-1 video headers (ISO/IEC 11172-2).
//!
//! An MPEG-1 video stream is a sequence of layers, each introduced by a
//! 32-bit start code (0x000001 prefix + 1 identifying byte):
//!
//!   sequence_header (0xB3)  — resolution, frame rate, quant matrices
//!     group_of_pictures (0xB8)
//!       picture (0x00)      — frame type (I/P/B), temporal reference
//!         slice (0x01..0xAF)— a horizontal strip of macroblocks
//!
//! This file parses those headers and nothing below the slice level; macroblock
//! decoding lives in the decoder proper.

const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;

pub const START_PICTURE: u8 = 0x00;
pub const START_SEQUENCE: u8 = 0xB3;
pub const START_EXTENSION: u8 = 0xB5;
pub const START_GOP: u8 = 0xB8;
pub const START_USER_DATA: u8 = 0xB2;
pub const START_SEQUENCE_END: u8 = 0xB7;
// Slice start codes are 0x01..=0xAF.

pub const PictureType = enum(u3) {
    intra = 1, // I-frame: self-contained, no references
    predictive = 2, // P-frame: predicted from the previous reference frame
    bidirectional = 3, // B-frame: predicted from past and future references
    dc_intra = 4, // D-frame (rare, not supported)
    _,
};

/// The "default" intra quantization matrix from the spec (Table 2-D.10),
/// in zigzag order is applied after this is laid out in raster order. This is
/// the standard matrix used when the sequence header does not supply its own.
pub const default_intra_quant = [64]u8{
    8,  16, 19, 22, 26, 27, 29, 34,
    16, 16, 22, 24, 27, 29, 34, 37,
    19, 22, 26, 27, 29, 34, 34, 38,
    22, 22, 26, 27, 29, 34, 37, 40,
    22, 26, 27, 29, 32, 35, 40, 48,
    26, 27, 29, 32, 35, 40, 48, 58,
    26, 27, 29, 34, 38, 46, 56, 69,
    27, 29, 35, 38, 46, 56, 69, 83,
};

/// Default non-intra matrix is uniform 16.
pub const default_non_intra_quant = [_]u8{16} ** 64;

pub const SequenceHeader = struct {
    width: u32,
    height: u32,
    mb_width: u32, // macroblocks per row = ceil(width/16)
    mb_height: u32,
    aspect_ratio_code: u4,
    frame_rate_code: u4,
    bit_rate: u32,
    intra_quant: [64]u8,
    non_intra_quant: [64]u8,
};

pub const PictureHeader = struct {
    temporal_reference: u32,
    picture_type: PictureType,
    /// For P/B frames: forward motion vector precision.
    full_pel_forward: bool = false,
    forward_f_code: u3 = 0,
    /// For B frames:
    full_pel_backward: bool = false,
    backward_f_code: u3 = 0,
};

/// Raster-scan position of each coefficient in zigzag order.
/// zigzag[i] = raster index of the i-th coefficient in the bitstream.
pub const zigzag = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10,
    17, 24, 32, 25, 18, 11, 4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
};

pub fn parseSequenceHeader(br: *BitReader) !SequenceHeader {
    // Caller has positioned br at the start-code prefix.
    const code = br.findStartCode() orelse return error.NoStartCode;
    if (code != START_SEQUENCE) return error.NotSequenceHeader;
    br.skipBits(32); // consume start code (00 00 01 B3)

    const width = br.readBits(12);
    const height = br.readBits(12);
    const aspect: u4 = @intCast(br.readBits(4));
    const frame_rate: u4 = @intCast(br.readBits(4));
    const bit_rate = br.readBits(18);
    _ = br.readBit(); // marker bit
    _ = br.readBits(10); // vbv_buffer_size
    _ = br.readBit(); // constrained_parameters_flag

    var hdr = SequenceHeader{
        .width = width,
        .height = height,
        .mb_width = (width + 15) / 16,
        .mb_height = (height + 15) / 16,
        .aspect_ratio_code = aspect,
        .frame_rate_code = frame_rate,
        .bit_rate = bit_rate,
        .intra_quant = default_intra_quant,
        .non_intra_quant = default_non_intra_quant,
    };

    // Optional custom quantization matrices, stored in zigzag order.
    if (br.readBit() == 1) { // load_intra_quantizer_matrix
        var raster: [64]u8 = undefined;
        for (0..64) |i| raster[zigzag[i]] = @intCast(br.readBits(8));
        hdr.intra_quant = raster;
    }
    if (br.readBit() == 1) { // load_non_intra_quantizer_matrix
        var raster: [64]u8 = undefined;
        for (0..64) |i| raster[zigzag[i]] = @intCast(br.readBits(8));
        hdr.non_intra_quant = raster;
    }

    return hdr;
}

pub fn parsePictureHeader(br: *BitReader) !PictureHeader {
    // br positioned at the picture start code prefix.
    br.skipBits(32); // 00 00 01 00
    const temporal_reference = br.readBits(10);
    const ptype: PictureType = @enumFromInt(br.readBits(3));
    _ = br.readBits(16); // vbv_delay

    var hdr = PictureHeader{
        .temporal_reference = temporal_reference,
        .picture_type = ptype,
    };

    if (ptype == .predictive or ptype == .bidirectional) {
        hdr.full_pel_forward = br.readBit() == 1;
        hdr.forward_f_code = @intCast(br.readBits(3));
    }
    if (ptype == .bidirectional) {
        hdr.full_pel_backward = br.readBit() == 1;
        hdr.backward_f_code = @intCast(br.readBits(3));
    }

    // extra_information_picture: skip any extra bytes flagged by a leading 1.
    while (br.readBit() == 1) {
        _ = br.readBits(8);
    }

    return hdr;
}

/// Frame rates indexed by frame_rate_code (Table 2-D.7), in fps.
pub fn frameRate(code: u4) f64 {
    return switch (code) {
        1 => 24000.0 / 1001.0,
        2 => 24.0,
        3 => 25.0,
        4 => 30000.0 / 1001.0,
        5 => 30.0,
        6 => 50.0,
        7 => 60000.0 / 1001.0,
        8 => 60.0,
        else => 25.0,
    };
}

test "zigzag is a permutation of 0..63" {
    var seen = [_]bool{false} ** 64;
    for (zigzag) |z| {
        try std.testing.expect(!seen[z]);
        seen[z] = true;
    }
}
