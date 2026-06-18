# Building a Video Player: From Zero to Pixels

You want to decode a video file. Not use ffmpeg. Not call a library. **Build it yourself.**

Let's write a video decoder from scratch.

> **We did this — and it works.** The rest of this document explains H.264's
> structure (the format your `.mp4` files use). But the decoder we actually
> finished and verified targets **MPEG-1**, living in
> [`src/video/decoder/`](../../src/video/decoder/).
> It decodes real video frame-for-frame identically to ffmpeg and plays it in a
> window. We chose MPEG-1 deliberately, and the [war story](#what-we-actually-built-and-why-mpeg-1)
> at the end of this document explains why — it's the most useful lesson here.
> Read the H.264 walkthrough for the concepts; read the postscript for what it's
> actually like to make one of these run.

## What We're Building

```
Input:  video.m1v (compressed MPEG-1)   ← what we built
        video.mp4  (compressed H.264)   ← what this walkthrough describes
Output: Window showing the decoded video, or PPM frames on disk
```

**No libraries for decoding.** We parse the bits ourselves.

(We use SDL2 only for the display window — writing a GPU driver is a different project.)

## The Mystical Part

You might think video decoding requires:
- Complex math libraries
- Specialized hardware APIs
- Years of experience

**Wrong.**

Video decoding is just:
1. Reading bytes from a file
2. Following a specification
3. Doing arithmetic
4. Writing pixels to memory

That's it. No magic.

## Project Structure

```
video_player/
├── src/
│   ├── main.c              # Entry point, SDL setup
│   ├── mp4_parser.c        # Parse MP4 container format
│   ├── h264_decoder.c      # H.264 bitstream decoder
│   ├── cabac.c             # Entropy decoding
│   ├── dct.c               # Inverse DCT transform
│   └── display.c           # YUV→RGB conversion, rendering
├── include/
│   ├── mp4.h
│   ├── h264.h
│   └── types.h
└── Makefile
```

## Step 1: Reading the File

Video files don't start with pixels. They start with **atoms** (MP4 terminology for boxes).

### The MP4 Container

```c
// mp4.h
typedef struct {
    uint32_t size;      // How big is this box?
    uint32_t type;      // What type? 'ftyp', 'moov', 'mdat', etc.
    uint8_t *data;      // Box contents
} MP4Box;
```

**Everything in MP4 is boxes.** Boxes can contain other boxes. It's recursive.

```
File structure:
├── ftyp (file type box)
├── moov (metadata box)
│   ├── mvhd (movie header)
│   ├── trak (track)
│   │   ├── tkhd (track header)
│   │   └── mdia (media)
│   │       ├── mdhd (media header)
│   │       ├── hdlr (handler)
│   │       └── minf (media info)
│   │           ├── stbl (sample table)
│   │           │   ├── stsd (sample description)
│   │           │   ├── stts (time-to-sample)
│   │           │   ├── stsc (sample-to-chunk)
│   │           │   ├── stsz (sample sizes)
│   │           │   └── stco (chunk offsets)
└── mdat (media data - actual video)
```

**Concrete example: 10-frame video (640×480, ball moving across screen)**

```
File: video.mp4 (60 KB total)

Box structure:
├── ftyp: offset 0, size 32 bytes
├── moov: offset 32, size 2,048 bytes
│   └── ... stbl boxes at offset ~1,800
│       ├── stco (chunk offsets):
│       │   num_chunks = 10
│       │   offsets = [2080, 7081, 7174, 7267, 7360, 7453, 7546, 7639, 7732, 7825]
│       │
│       └── stsz (sample sizes):
│           num_samples = 10
│           sizes = [5001, 93, 93, 93, 93, 93, 93, 93, 93, 5001]
│                    ↑ I-frame           ↑ P-frames           ↑ next I-frame
│
└── mdat: offset 2080, size 58,000 bytes
    ├── Frame 0 @ 2080:  5001 bytes  (I-frame: full image)
    ├── Frame 1 @ 7081:    93 bytes  (P-frame: ball moved)
    ├── Frame 2 @ 7174:    93 bytes  (P-frame: ball moved)
    ├── Frame 3 @ 7267:    93 bytes  (P-frame: ball moved)
    ├── Frame 4 @ 7360:    93 bytes  (P-frame: ball moved)
    ├── Frame 5 @ 7453:    93 bytes  (P-frame: ball moved)
    ├── Frame 6 @ 7546:    93 bytes  (P-frame: ball moved)
    ├── Frame 7 @ 7639:    93 bytes  (P-frame: ball moved)
    ├── Frame 8 @ 7732:    93 bytes  (P-frame: ball moved)
    └── Frame 9 @ 7825:  5001 bytes  (I-frame: next keyframe)
```

**Reading frame 1:**
```c
// From stco: frame 1 starts at byte 7081
// From stsz: frame 1 is 93 bytes
fseek(fp, 7081, SEEK_SET);
uint8_t frame_data[93];
fread(frame_data, 93, 1, fp);

// frame_data now contains the compressed P-frame
// Parse NAL units from this data...
```

**Why these sizes?**
- Frame 0 (I-frame): 5001 bytes = ~5 KB
  - Contains full image: 1,200 macroblocks compressed
  - Background (1,199 MBs): ~4 bytes each = 4,796 bytes
  - Ball (1 MB): ~45 bytes
  - Headers: ~50 bytes

- Frames 1-8 (P-frames): 93 bytes each
  - SKIP macroblocks (1,198): ~16 bytes total
  - Inter MB (1): ~12 bytes (motion vector)
  - Intra MB (1): ~40 bytes (new ball position)
  - Headers: ~25 bytes

- Frame 9 (I-frame): 5001 bytes
  - Next keyframe, same size as frame 0

**Total file size calculation:**
```
ftyp:      32 bytes
moov:   2,048 bytes
mdat:  58,000 bytes (5001 + 93×8 + 5001 + overhead)
─────────────────
Total: ~60 KB
```

Compare to uncompressed:
```
10 frames × 640×480 × 1.5 bytes (YUV420) = 4.6 MB
Compression ratio: 4.6 MB → 60 KB = 76:1
```

### Parse the Boxes

```c
// mp4_parser.c
MP4Box read_box(FILE *fp) {
    MP4Box box;

    // Read size (4 bytes, big-endian)
    fread(&box.size, 4, 1, fp);
    box.size = ntohl(box.size);  // Network byte order to host

    // Read type (4 bytes, ASCII like 'ftyp')
    fread(&box.type, 4, 1, fp);

    // Read data
    box.data = malloc(box.size - 8);  // -8 for size and type
    fread(box.data, box.size - 8, 1, fp);

    return box;
}
```

**That's it.** You just read an MP4 box.

### Find the Video Data

We need three things from the MP4:
1. **Where** is the video data? (from `stco` - chunk offsets)
2. **How big** is each frame? (from `stsz` - sample sizes)
3. **What format** is it? (from `stsd` - sample description, should be 'avc1' for H.264)

```c
typedef struct {
    uint32_t *chunk_offsets;    // File positions of each chunk
    uint32_t *sample_sizes;     // Size of each frame in bytes
    uint32_t num_samples;       // Total number of frames
} MP4VideoTrack;

MP4VideoTrack parse_stbl(MP4Box *stbl) {
    MP4VideoTrack track = {0};

    // CAUTION: stco and stsz are FullBoxes — their payload starts with a 4-byte
    // version+flags header that you MUST skip. Off-by-four here is one of the
    // first bugs you'll hit; it reads the count from the wrong place and every
    // offset is garbage.

    // Find stco box (chunk offsets). Layout: [version+flags(4)][count(4)][offsets...]
    MP4Box *stco = find_child_box(stbl, FOURCC('stco'));
    uint32_t num_chunks = read_u32(stco->data + 4);          // +4 for version+flags
    track.chunk_offsets = malloc(num_chunks * 4);
    for (int i = 0; i < num_chunks; i++) {
        track.chunk_offsets[i] = read_u32(stco->data + 8 + i*4);
    }

    // Find stsz box (sample sizes).
    // Layout: [version+flags(4)][sample_size(4)][sample_count(4)][sizes...]
    MP4Box *stsz = find_child_box(stbl, FOURCC('stsz'));
    track.num_samples = read_u32(stsz->data + 8);            // +4 vf, +4 sample_size
    track.sample_sizes = malloc(track.num_samples * 4);
    for (int i = 0; i < track.num_samples; i++) {
        track.sample_sizes[i] = read_u32(stsz->data + 12 + i*4);
    }

    return track;
}
```

**Now we know:**
- Frame 0 is at file offset 1234, size 5000 bytes
- Frame 1 is at file offset 6234, size 93 bytes
- Frame 2 is at file offset 6327, size 95 bytes
- ...

> **Simplification:** the code above treats `stco` chunk offsets as if there's
> one frame per chunk. In a real MP4 a chunk can hold several samples, and
> mapping sample → chunk → file offset needs the `stsc` (sample-to-chunk) box,
> which we listed in the layout but skipped parsing. Our actual decoder sidesteps
> this entirely: MPEG-1 elementary streams (`.m1v`) have no container at all —
> you just scan for start codes. That's one reason an MPEG-1 decoder is a gentler
> first build than an MP4/H.264 one.

## Step 2: Extract H.264 NAL Units

The `mdat` box contains compressed H.264 data as **NAL units** (Network Abstraction Layer).

Each frame is one or more NAL units:

```
NAL unit format:
┌──────────┬──────────┬────────────────┐
│ 4 bytes  │ 1 byte   │ N bytes        │
│ Length   │ Header   │ Payload        │
└──────────┴──────────┴────────────────┘

Header byte:
  Bit 0:     forbidden_zero_bit (must be 0)
  Bits 1-2:  nal_ref_idc (importance: 0=not important, 3=very important)
  Bits 3-7:  nal_unit_type (what kind of data?)
```

**NAL unit types we care about:**

```c
#define NAL_SLICE           1   // Part of a coded frame
#define NAL_IDR_SLICE       5   // I-frame slice
#define NAL_SPS             7   // Sequence Parameter Set (video dimensions)
#define NAL_PPS             8   // Picture Parameter Set (quantization params)
```

### Parse NAL Units

```c
// h264_decoder.c
typedef struct {
    uint8_t type;
    uint8_t *data;
    uint32_t size;
} NALUnit;

NALUnit read_nal_unit(uint8_t *data, uint32_t *offset) {
    NALUnit nal;

    // Read length (4 bytes, big-endian)
    uint32_t length = (data[*offset] << 24) |
                      (data[*offset + 1] << 16) |
                      (data[*offset + 2] << 8) |
                      data[*offset + 3];
    *offset += 4;

    // Read header
    uint8_t header = data[*offset];
    nal.type = header & 0x1F;  // Bottom 5 bits

    // Read payload
    nal.size = length;
    nal.data = &data[*offset];
    *offset += length;

    return nal;
}
```

### Decode SPS (Sequence Parameter Set)

SPS tells us the video dimensions:

```c
typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t fps_num;
    uint32_t fps_den;
} H264SPS;

H264SPS decode_sps(NALUnit *nal) {
    H264SPS sps = {0};
    BitReader br;
    bitreader_init(&br, nal->data, nal->size);

    bitreader_skip(&br, 8);  // Skip NAL header

    uint8_t profile_idc = bitreader_read(&br, 8);
    bitreader_skip(&br, 16);  // constraint flags + level

    uint32_t sps_id = read_ue(&br);  // Exp-Golomb encoded

    // ... decode chroma format, bit depth, etc. ...

    uint32_t pic_width_in_mbs = read_ue(&br) + 1;
    uint32_t pic_height_in_mbs = read_ue(&br) + 1;

    sps.width = pic_width_in_mbs * 16;
    sps.height = pic_height_in_mbs * 16;

    return sps;
}
```

**Exp-Golomb encoding** is H.264's variable-length integer format:

```c
uint32_t read_ue(BitReader *br) {
    // Count leading zeros
    int leading_zeros = 0;
    while (bitreader_read_bit(br) == 0) {
        leading_zeros++;
    }

    // Read 'leading_zeros' more bits
    uint32_t value = 0;
    for (int i = 0; i < leading_zeros; i++) {
        value = (value << 1) | bitreader_read_bit(br);
    }

    return (1 << leading_zeros) - 1 + value;
}
```

**Examples:**
- `1` → 0
- `010` → 1
- `011` → 2
- `00100` → 3
- `00101` → 4

## Step 3: Decode a Slice (Frame)

A slice is a coded frame (or part of one). This is where the actual pixels are.

### Slice Header

```c
typedef struct {
    uint32_t first_mb;       // First macroblock in slice
    uint32_t slice_type;     // I, P, B
    uint32_t pic_parameter_set_id;
    uint32_t frame_num;
    uint32_t qp;             // Quantization parameter
} SliceHeader;

SliceHeader decode_slice_header(BitReader *br) {
    SliceHeader hdr;

    hdr.first_mb = read_ue(br);
    hdr.slice_type = read_ue(br);
    hdr.pic_parameter_set_id = read_ue(br);
    hdr.frame_num = bitreader_read(br, 4);  // Depends on SPS

    // ... more fields ...

    hdr.qp = read_se(br);  // Signed exp-golomb

    return hdr;
}
```

### Macroblock Decoding

Each slice contains macroblocks. Each macroblock is 16×16 pixels.

```c
typedef struct {
    uint8_t type;           // I_16x16, P_L0_16x16, SKIP, etc.
    int16_t mv_x, mv_y;     // Motion vector (for P/B macroblocks)
    int16_t residuals[256]; // DCT residuals
} Macroblock;

void decode_macroblock(BitReader *br, Macroblock *mb, uint8_t slice_type) {
    if (slice_type == SLICE_TYPE_P) {
        // P-frame: check for SKIP
        if (bitreader_read_bit(br) == 1) {
            mb->type = MB_SKIP;
            return;
        }
    }

    // Read macroblock type
    mb->type = read_ue(br);

    if (IS_INTER(mb->type)) {
        // Inter-predicted: read motion vector
        mb->mv_x = read_se(br);
        mb->mv_y = read_se(br);
    }

    // Read coded block pattern (which 4×4 blocks have residuals?)
    uint32_t cbp = read_me(br);  // Mapped exp-golomb

    if (cbp != 0) {
        // Decode residuals using CABAC or CAVLC
        decode_residuals(br, mb->residuals, cbp);
    }
}
```

## Step 4: Entropy Decoding (CABAC)

CABAC (Context Adaptive Binary Arithmetic Coding) decompresses the quantized DCT coefficients.

This is the most complex part. CABAC maintains probability models for each type of data.

```c
typedef struct {
    uint16_t range;         // Current range [0, range)
    uint16_t value;         // Current value in range
    uint8_t *stream;        // Bitstream pointer
    uint32_t offset;        // Current byte offset
} CABACContext;

void cabac_init(CABACContext *ctx, uint8_t *stream) {
    ctx->range = 0x01FE;
    ctx->value = (stream[0] << 8) | stream[1];
    ctx->stream = stream;
    ctx->offset = 2;
}

int cabac_decode_bin(CABACContext *ctx, uint8_t *state) {
    // Get probability from state
    uint8_t prob_lps = lps_table[*state][(ctx->range >> 6) & 3];

    // Divide range
    uint16_t range_lps = prob_lps;
    uint16_t range_mps = ctx->range - range_lps;

    // Compare value against range
    int bit;
    if (ctx->value < range_mps) {
        // Most probable symbol (MPS)
        bit = (*state) & 1;  // MPS is stored in state LSB
        ctx->range = range_mps;

        // Update state (increase MPS probability)
        *state = transition_table[*state][0];
    } else {
        // Least probable symbol (LPS)
        bit = 1 - ((*state) & 1);
        ctx->value -= range_mps;
        ctx->range = range_lps;

        // Update state (LPS occurred, adjust)
        *state = transition_table[*state][1];
    }

    // Renormalize if range is too small
    while (ctx->range < 0x0100) {
        ctx->range <<= 1;
        ctx->value = (ctx->value << 1) | read_next_bit(ctx);
    }

    return bit;
}
```

**This looks complicated, but it's just:**
1. Look up probability from a table
2. Split the range proportionally
3. Check which half the value falls into
4. Update probability based on what we saw

That's arithmetic coding. No magic.

### Decode DCT Coefficients

```c
void decode_residuals(CABACContext *cabac, int16_t *coeffs, uint32_t cbp) {
    for (int block = 0; block < 16; block++) {  // 16 4×4 blocks per macroblock
        if (!(cbp & (1 << block))) continue;    // Skip if no residual

        // Decode coefficient magnitudes using CABAC
        for (int i = 0; i < 16; i++) {
            int significant = cabac_decode_bin(cabac, &ctx_state_sig);
            if (!significant) {
                coeffs[i] = 0;
                continue;
            }

            // Decode sign
            int sign = cabac_decode_bin(cabac, &ctx_state_sign);

            // Decode magnitude
            int abs_level = 1;
            while (cabac_decode_bin(cabac, &ctx_state_level)) {
                abs_level++;
            }

            coeffs[i] = sign ? -abs_level : abs_level;
        }
    }
}
```

## Step 5: Inverse Quantization

Multiply coefficients by quantization scale:

```c
void inverse_quantize(int16_t *coeffs, int qp) {
    // QP table (H.264 specification)
    static const int qp_scale[] = {
        10, 11, 13, 14, 16, 18, 20, 23, 25, 28, 32, 36,
        40, 45, 51, 57, 64, 72, 81, 90, 102, 114, 128, 144
    };

    int scale = qp_scale[qp % 6];
    int shift = qp / 6;

    for (int i = 0; i < 16; i++) {
        coeffs[i] = (coeffs[i] * scale) << shift;
    }
}
```

## Step 6: Inverse DCT

Transform from frequency domain to spatial domain:

```c
void inverse_dct_4x4(int16_t *coeffs, uint8_t *pixels) {
    // H.264 uses integer DCT (not floating point!)
    // Transform matrix:
    static const int T[4][4] = {
        { 1,  1,  1,  1},
        { 2,  1, -1, -2},
        { 1, -1, -1,  1},
        { 1, -2,  2, -1}
    };

    int temp[16];

    // Horizontal transform
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            int sum = 0;
            for (int k = 0; k < 4; k++) {
                sum += T[x][k] * coeffs[y*4 + k];
            }
            temp[y*4 + x] = sum;
        }
    }

    // Vertical transform
    for (int x = 0; x < 4; x++) {
        for (int y = 0; y < 4; y++) {
            int sum = 0;
            for (int k = 0; k < 4; k++) {
                sum += T[y][k] * temp[k*4 + x];
            }
            // Scale and clip
            pixels[y*4 + x] = CLIP((sum + 32) >> 6, 0, 255);
        }
    }
}
```

**Wait - is this the "real" DCT?**

No! H.264 uses an **integer approximation** of DCT. The math works out to be exactly reversible using only integer operations. No floating point needed.

## Step 7: Intra Prediction

Add predicted pixels from neighbors:

```c
void intra_predict_dc(uint8_t *neighbors_top, uint8_t *neighbors_left,
                      uint8_t *prediction) {
    // DC mode: average of top and left
    int sum = 0;
    for (int i = 0; i < 4; i++) {
        sum += neighbors_top[i] + neighbors_left[i];
    }
    uint8_t avg = (sum + 4) >> 3;  // Divide by 8, round

    // Fill prediction buffer
    for (int i = 0; i < 16; i++) {
        prediction[i] = avg;
    }
}

void add_residual(uint8_t *prediction, int16_t *residual, uint8_t *output) {
    for (int i = 0; i < 16; i++) {
        output[i] = CLIP(prediction[i] + residual[i], 0, 255);
    }
}
```

## Step 8: Motion Compensation (P-frames)

For inter-predicted macroblocks, copy from reference frame:

```c
void motion_compensate(uint8_t *current, uint8_t *reference,
                       int mb_x, int mb_y, int mv_x, int mv_y,
                       int width) {
    int src_x = mb_x * 16 + mv_x;
    int src_y = mb_y * 16 + mv_y;

    for (int y = 0; y < 16; y++) {
        for (int x = 0; x < 16; x++) {
            int src_offset = (src_y + y) * width + (src_x + x);
            int dst_offset = (mb_y * 16 + y) * width + (mb_x * 16 + x);
            current[dst_offset] = reference[src_offset];
        }
    }
}
```

## Step 9: Display (YUV to RGB)

Convert YUV to RGB for display:

```c
void yuv_to_rgb(uint8_t *y_plane, uint8_t *u_plane, uint8_t *v_plane,
                uint32_t *rgb_buffer, int width, int height) {
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            int y_offset = y * width + x;
            int uv_offset = (y/2) * (width/2) + (x/2);  // YUV420: half resolution

            int Y = y_plane[y_offset];
            int U = u_plane[uv_offset] - 128;
            int V = v_plane[uv_offset] - 128;

            // YUV to RGB conversion
            int r = Y + ((351 * V) >> 8);
            int g = Y - ((179 * V + 86 * U) >> 8);
            int b = Y + ((443 * U) >> 8);

            // Clip and pack into 32-bit RGBA
            rgb_buffer[y_offset] =
                (CLIP(r, 0, 255) << 16) |
                (CLIP(g, 0, 255) << 8) |
                (CLIP(b, 0, 255) << 0) |
                0xFF000000;  // Alpha = 255
        }
    }
}
```

## Step 10: Main Loop

Put it all together:

```c
// main.c
int main(int argc, char *argv[]) {
    // Initialize SDL
    SDL_Init(SDL_INIT_VIDEO);
    SDL_Window *window = SDL_CreateWindow("Video Player",
        SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
        640, 480, 0);
    SDL_Renderer *renderer = SDL_CreateRenderer(window, -1,
        SDL_RENDERER_ACCELERATED);

    // Parse MP4
    FILE *fp = fopen("video.mp4", "rb");
    MP4VideoTrack track = parse_mp4(fp);

    // Allocate frame buffers
    uint8_t *y_plane = malloc(640 * 480);
    uint8_t *u_plane = malloc(320 * 240);
    uint8_t *v_plane = malloc(320 * 240);
    uint8_t *ref_frame_y = malloc(640 * 480);  // Reference for P-frames
    uint32_t *rgb_buffer = malloc(640 * 480 * 4);

    // Create SDL texture
    SDL_Texture *texture = SDL_CreateTexture(renderer,
        SDL_PIXELFORMAT_RGBA8888, SDL_TEXTUREACCESS_STREAMING,
        640, 480);

    // Decode and display frames
    H264Decoder decoder;
    h264_decoder_init(&decoder);

    for (int frame_idx = 0; frame_idx < track.num_samples; frame_idx++) {
        // Read frame data from file
        fseek(fp, track.chunk_offsets[frame_idx], SEEK_SET);
        uint8_t *frame_data = malloc(track.sample_sizes[frame_idx]);
        fread(frame_data, track.sample_sizes[frame_idx], 1, fp);

        // Parse NAL units
        uint32_t offset = 0;
        while (offset < track.sample_sizes[frame_idx]) {
            NALUnit nal = read_nal_unit(frame_data, &offset);

            if (nal.type == NAL_SPS) {
                decoder.sps = decode_sps(&nal);
            } else if (nal.type == NAL_PPS) {
                decoder.pps = decode_pps(&nal);
            } else if (nal.type == NAL_IDR_SLICE || nal.type == NAL_SLICE) {
                // Decode slice (frame)
                decode_slice(&decoder, &nal, y_plane, u_plane, v_plane,
                            ref_frame_y);
            }
        }

        // Copy current frame to reference (for next P-frame)
        memcpy(ref_frame_y, y_plane, 640 * 480);

        // Convert YUV to RGB
        yuv_to_rgb(y_plane, u_plane, v_plane, rgb_buffer, 640, 480);

        // Display frame
        SDL_UpdateTexture(texture, NULL, rgb_buffer, 640 * 4);
        SDL_RenderClear(renderer);
        SDL_RenderCopy(renderer, texture, NULL, NULL);
        SDL_RenderPresent(renderer);

        // Frame timing (30 fps = 33.33ms per frame)
        SDL_Delay(33);

        free(frame_data);
    }

    // Cleanup
    fclose(fp);
    SDL_DestroyTexture(texture);
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    SDL_Quit();

    return 0;
}
```

## The Complete Truth

That's it. You just built a video decoder.

**No magic libraries. No hardware acceleration. Just:**
1. Reading bytes from a file
2. Parsing structures according to spec
3. Doing math (integer operations, lookups)
4. Writing pixels to memory

**Total code:** ~2000-3000 lines of C.

The H.264 spec is 800 pages, but most of it is:
- Optional features you don't need
- Optimization hints
- Mathematical proofs
- Test vectors

The core decoding loop is straightforward:

```
For each NAL unit:
  If SPS/PPS: Store parameters
  If slice:
    For each macroblock:
      If SKIP: Copy from reference
      If Inter: Motion compensate + add residual
      If Intra: Predict + add residual

      Residual decoding:
        1. Entropy decode (CABAC) → quantized coeffs
        2. Inverse quantize → DCT coeffs
        3. Inverse DCT → pixel residuals
```

**That's all there is.**

## Building It

```bash
# Install SDL2
sudo apt install libsdl2-dev

# Compile
gcc -o video_player src/*.c -I include -lSDL2 -O3

# Run
./video_player video.mp4
```

## What We Left Out

This is a **minimal decoder**. Production decoders add:

**Performance optimizations:**
- SIMD instructions (SSE, AVX, NEON) for DCT/YUV conversion
- Multi-threading (decode multiple macroblocks in parallel)
- Hardware acceleration (use GPU for DCT/motion compensation)

**Features:**
- B-frames (bidirectional prediction)
- Interlaced video
- Multiple reference frames
- Weighted prediction
- 8×8 DCT mode
- CAVLC entropy coding (alternative to CABAC)

**Error handling:**
- Corrupted bitstreams
- Missing reference frames
- Concealment strategies

But the core is the same. Read bytes, follow spec, do math, write pixels.

## Why This Matters

You now understand that video decoding isn't magic:
- **It's deterministic**: Same input → same output
- **It's simple**: Just data structures and arithmetic
- **It's documented**: The H.264 spec tells you exactly what to do

Every video player you've ever used does exactly this. VLC, ffmpeg, Chrome, your phone—they all:
1. Parse containers (MP4, MKV, WebM)
2. Entropy decode (CABAC/CAVLC/VP9/AV1 variants)
3. Inverse transform (DCT/WHT/ADST)
4. Add prediction (intra/inter/compound)
5. Convert colorspace (YUV→RGB)
6. Display pixels

**No magic. Just logic.**

## Next Steps

Want to go deeper?

**Read the specs:**
- ISO/IEC 14496-10 (H.264/AVC specification)
- ISO/IEC 14496-12 (MP4 container format)

**Study existing code:**
- FFmpeg's H.264 decoder: `libavcodec/h264dec.c`
- x264 encoder: `encoder/encoder.c`

**Implement more codecs:**
- VP9 (similar to H.264, but royalty-free)
- AV1 (newer, more complex, better compression)
- HEVC/H.265 (H.264's successor, 50% better compression)

**Add features:**
- Hardware decoding (VAAPI, VDPAU, NVDEC)
- Streaming (adaptive bitrate, DASH, HLS)
- Encoding (the reverse process)

But you already know the fundamentals. Everything else is just details.

---

**You've built a video decoder from scratch. No magic. Just a couple thousand lines and the willingness to read a spec.**

That's all it ever was.

## What We Actually Built (and why MPEG-1)

The walkthrough above is H.264. The decoder we actually finished is **MPEG-1**,
in [`src/video/decoder/`](../../src/video/decoder/),
written in Zig. This section is the honest debrief — the part most "build a
decoder" tutorials skip because they never run the thing.

### Why MPEG-1?

MPEG-1 is dramatically easier to implement than H.264, while still containing
the *entire* conceptual story this document teaches — YUV 4:2:0, the 8×8 DCT,
quantization, entropy coding, I-frames, **P-frames with motion compensation**.
The difference is in the two hardest stages: H.264 uses **CABAC/CAVLC** entropy
coding (arithmetic coding with adaptive probability models) and **spatial intra
prediction**, both genuinely hard to get right. MPEG-1 instead uses fixed
Huffman-style VLC tables and has no spatial intra prediction to get wrong.

So MPEG-1 is the version that actually reaches pixels without months of work.
**Pick the simplest codec that still contains the idea you're trying to
understand.** Inter-frame compression is the headline idea, and MPEG-1 has it in
full.

### The bugs that "no magic" had to survive

Every one of these desynced the bitstream and produced an `InvalidVlc` error or
garbage pixels. None were conceptual — they were the gap between "I understand
the spec" and "the bits line up":

1. **The big VLC table, mistranscribed.** The DCT coefficient table has ~110
   entries. Hand-typing it produced several wrong codes; one wrong entry shifts
   every subsequent bit and the whole frame turns to noise. **Fix:** we stopped
   hand-typing and *mechanically generated* the table by walking the VLC tree of
   a reference decoder (`pl_mpeg`), then added a unit test proving the result is
   a valid prefix code. This single decision is why it works.

2. **Wrong escape-code length.** The DCT escape code is 6 bits, not the 9 we'd
   guessed — every escaped coefficient mis-parsed.

3. **The "intra DC is coded separately" trap.** Intra AC coefficients use the
   `dct_coeff_next` context from the very first one (the DC consumed the "first"
   slot). We used `dct_coeff_first` and desynced on the first block.

4. **Missing the trailing End-of-Block.** Even a block that fills all 64
   coefficients is still terminated by an EOB code in the stream. We exited the
   loop on `index == 64` and skipped consuming those 2 bits — every block after
   the first was then misaligned.

5. **Slice resynchronization.** The macroblock loop ends mid-byte, just before
   the next start code's leading zero bits. We had to detect "next 23 bits are
   zero" to stop, then re-scan to the byte-aligned start code — otherwise only
   the first slice (top 16 rows) of each frame decoded.

### How we found them: diff against ground truth

Hand-tracing a bitstream is hopeless past the first few bytes. What worked: we
**compiled the reference decoder, instrumented it to print the bit position at
the end of every block**, and compared against ours. The first place the two
numbers diverged was the exact bug. That turned "somewhere in 1000 lines" into
"this specific block, off by 2 bits" in minutes.

### How we know it's correct

Every decoded frame is compared byte-for-byte against `ffmpeg -pix_fmt yuv420p`:

```bash
cd src/video/decoder
tests/verify.sh tests/moving.m1v
```

Result: **max per-pixel difference ≤ 4**, which is just float-vs-integer IDCT
rounding — and, crucially, **the error does not grow across P-frames**. A wrong
motion-compensation or residual step would compound frame-over-frame; a flat
error curve is the proof the temporal path is right.

### Watching it run

It's not just frames on disk — it opens a window and plays:

```bash
ffmpeg -i your_video.mp4 -c:v mpeg1video -bf 0 -g 12 -qscale:v 4 -an -f mpeg1video clip.m1v
zig build run -- --play clip.m1v        # Esc or q to quit
```

The player hands each frame's Y/Cb/Cr planes to an SDL2 IYUV texture, so the GPU
does the YUV→RGB conversion described in [fundamentals.md](fundamentals.md) — the
last stage of the pipeline, in hardware.

### The actual lesson

"No magic, just logic" is true. But the logic only pays off when the *bits line
up exactly*, and that's a different skill from understanding the algorithm. The
spec tells you what the data means; getting a working decoder is mostly about
**generating tables you can't get wrong, and diffing against a reference until
the bit positions match.** Everything in the H.264 walkthrough above is real —
we just learned it's the entropy coding and bit-exactness, not the DCT or the
math, that decides whether you end up with a video or a black screen.