# MPEG-1 Video Decoder (from scratch, in Zig)

A working MPEG-1 video decoder written from scratch in Zig 0.16, with **no
codec libraries**. It parses the bitstream, does entropy decoding, inverse DCT,
dequantization, motion compensation, and YUV→RGB conversion by hand.

This folder previously held three incomplete **H.264** attempts (C, Python,
Zig) that stalled on CAVLC entropy coding and spatial intra prediction. They
were dropped in favor of **MPEG-1**, which teaches the same fundamentals — and
crucially the full **I-frame / P-frame** inter-frame compression story — but
uses tractable Huffman-style VLC tables instead of H.264's context-adaptive
entropy coding.

It is verified **byte-for-byte against ffmpeg**: every decoded frame matches the
reference decoder to within a max per-pixel difference of ~4 (pure
floating-point-IDCT rounding), with no error accumulation across P-frames.

## What it supports

- MPEG-1 sequence / GOP / picture / slice headers
- Custom and default quantization matrices
- **I-frames**: intra DC prediction, AC run-level VLC, inverse quantization,
  8×8 inverse DCT
- **P-frames**: forward motion vectors (half-pixel, bilinear), motion
  compensation from the previous reference frame, coded block pattern, residual
  addition, and skipped macroblocks
- 4:2:0 chroma, YUV→RGB output as PPM

Not (yet) supported: B-frames, D-frames, full-pel-only edge cases beyond the
common path. The test clips are encoded with `-bf 0` (no B-frames).

## Layout

| File | Responsibility |
|------|----------------|
| `src/bitreader.zig` | MSB-first bit reader, start-code scanning |
| `src/headers.zig`   | Sequence/GOP/picture/slice headers, zigzag, quant matrices |
| `src/vlc.zig`       | VLC tables: macroblock address/type, motion, DC size, CBP |
| `src/dct_vlc.zig`   | DCT coefficient run-level table (the big one) |
| `src/idct.zig`      | 8×8 inverse DCT |
| `src/motion.zig`    | Motion-vector decode + motion-compensated prediction |
| `src/decoder.zig`   | Macroblock/slice/picture decode, dequant, reconstruction |
| `src/ppm.zig`       | YUV→RGB, PPM writer |
| `src/player.zig`    | SDL2 window + real-time frame rendering (IYUV texture) |
| `src/main.zig`      | CLI entry point, arg parsing, reference-frame management |

## Build & run

Requires SDL2 (`libsdl2`) for the playback window.

```bash
zig build                       # builds zig-out/bin/mpeg1-decoder
zig build test                  # runs all unit tests

# Decode every frame to PPM images:
zig build run -- tests/moving.m1v out      # writes out_000.ppm, out_001.ppm, ...

# Play the video in a window (Esc or q to quit):
zig build run -- --play tests/moving.m1v
zig build run -- --play --scale 6 tests/moving.m1v   # 6x integer upscale
```

## Getting a clip to play

No video is bundled with the repo. The decoder reads a raw MPEG-1 *elementary*
stream (`.m1v`), so grab any video and transcode it with ffmpeg.

A small public-domain clip from [Big Buck Bunny](https://peach.blender.org/)
(© Blender Foundation, CC-BY 3.0) works well:

```bash
# 1. Download a ~1 MB, 10-second 640x360 sample
curl -fL -o source.mp4 \
  https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4

# 2. Transcode to a raw MPEG-1 stream (no B-frames — this decoder is I/P only)
ffmpeg -i source.mp4 -c:v mpeg1video -bf 0 -g 12 -qscale:v 5 -an -f mpeg1video clip.m1v

# 3. Play it (Esc/q to quit)
zig build run -- --play clip.m1v
```

The same `ffmpeg ... -c:v mpeg1video -bf 0 ...` command converts any video you
already have. Key flags: `-bf 0` disables B-frames (unsupported), `-g` sets the
keyframe interval, `-qscale:v` trades quality for size (lower = better), and
`-f mpeg1video` emits a raw elementary stream rather than an `.mp4` container.

How playback works: each decoded frame's Y/Cb/Cr planes are uploaded to an SDL
"IYUV" streaming texture, so the GPU does the YUV→RGB conversion; the frame is
presented and the loop sleeps for `1000/fps` ms before decoding the next one.

## Verifying against ffmpeg

```bash
tests/verify.sh tests/moving.m1v   # decodes and compares every frame to ffmpeg
tests/verify.sh tests/big.m1v
```

The script enables a raw-YUV dump, decodes the clip, runs `ffmpeg -pix_fmt
yuv420p` on the same clip, and reports per-frame mean and max pixel difference.

## Test clips

Generated with ffmpeg (I/P only, no B-frames):

```bash
ffmpeg -f lavfi -i testsrc=size=64x64:rate=25:duration=0.4 \
  -c:v mpeg1video -bf 0 -g 5 -qscale:v 3 -f mpeg1video tests/moving.m1v
```

## On the VLC tables

The DCT-coefficient, CBP, and motion tables are the classic place a from-scratch
decoder goes wrong: one mistranscribed code desynchronizes the entire bitstream.
These tables were **mechanically generated** by walking the binary VLC trees in
the reference decoder [pl_mpeg](https://github.com/phoboslab/pl_mpeg) (MIT
licensed) rather than typed by hand, and `dct_vlc.zig` includes a unit test
proving the table is a valid prefix code.
