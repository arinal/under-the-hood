# Video Compression: From Pixels to Bits and Back

You have a video file. 5 minutes, 1080p, 30fps. It's 200 MB.

**That should be impossible.**

Let's calculate the raw size:

```
1920 × 1080 pixels
× 3 bytes per pixel (RGB)
× 30 frames per second
× 300 seconds (5 minutes)
────────────────────────
= 55.9 GB
```

Your 200 MB file should be **56 GB**. That's **280:1 compression**.

How? Let's trace exactly what happens to the pixels.

> **This is not hand-waving.** Everything below is backed by a decoder we built
> from scratch and verified frame-for-frame against ffmpeg — see
> [`src/video/decoder/`](../../src/video/decoder/)
> and the companion docs [implementation.md](implementation.md) (building it)
> and [streaming.md](streaming.md) (serving it).
>
> One honest caveat up front: these notes use **H.264** as the running example
> (it's what your `.mp4` files actually are), but the *working* decoder targets
> **MPEG-1**, which is much easier to implement. Every stage you'll read about —
> YUV, the DCT, quantization, entropy coding, I/P frames, motion compensation —
> is shared between the two. What differs is H.264's *entropy coding*
> (CABAC/CAVLC) and its spatial intra prediction, which are dramatically harder
> to get right. MPEG-1 keeps the entire I-frame/P-frame story with tractable
> Huffman-style tables, so it's the one we got working end to end. Read "H.264"
> below as "the family of codecs that all work this way."

## The Mystical Behavior

**What you expect:** A series of pictures formatted as RGB.

Maybe like this:
```
Frame 0: [R,G,B, R,G,B, R,G,B, ...] ← 640×480×3 bytes
Frame 1: [R,G,B, R,G,B, R,G,B, ...] ← 640×480×3 bytes
Frame 2: [R,G,B, R,G,B, R,G,B, ...] ← 640×480×3 bytes
...
```

**What you actually get:** Open a video file in a hex editor:

```
00 00 00 20 66 74 79 70 69 73 6F 6D 00 00 02 00  ...ftypisom....
69 73 6F 6D 69 73 6F 32 61 76 63 31 6D 70 34 31  isomiso2avc1mp41
00 00 00 08 66 72 65 65 00 02 9A 39 6D 64 61 74  ....free...mdat
```

Where are the RGB pixels? **There are none.**

Video files don't contain raw images (RGB or even YUV pixels). They contain *compressed mathematical transformations* of images.

## RGB vs YUV: Why Video Uses YUV

**RGB (Red, Green, Blue):**
```
Each pixel = 3 bytes: [R, G, B]

Example pixel (white):
R = 255 (full red)
G = 255 (full green)
B = 255 (full blue)
→ Result: White

Example pixel (gray):
R = 128
G = 128
B = 128
→ Result: Medium gray
```

RGB mixes three color channels. Brightness information is **spread across all three channels**.

**YUV (Luma, Chroma Blue, Chroma Red):**
```
Y = Brightness (Luma)
U = Blue difference (Cb)
V = Red difference (Cr)

Example pixel (white):
Y = 255 (bright)
U = 128 (neutral)
V = 128 (neutral)
→ Result: White

Example pixel (gray):
Y = 128 (medium brightness)
U = 128 (neutral)
V = 128 (neutral)
→ Result: Medium gray
```

YUV separates brightness (Y) from color information (U, V).

**Why does this matter for compression?**

**Human vision biology:**
- **Rods** (120 million in each eye) → Detect brightness, high resolution
- **Cones** (6 million in each eye) → Detect color, lower resolution

Your eyes have **20× more brightness sensors than color sensors!**

This means:
- You notice **every detail** in brightness changes
- You barely notice if color resolution is reduced

**YUV exploits this:**

```
RGB (4 pixels):
┌───────┬───────┐
│ R G B │ R G B │  Full resolution for all channels
├───────┼───────┤  4 pixels = 12 bytes (3 bytes each)
│ R G B │ R G B │
└───────┴───────┘

YUV420P (same 4 pixels):
┌───────┬───────┐
│   Y   │   Y   │  Full resolution brightness (4 bytes)
├───────┼───────┤
│   Y   │   Y   │
└───────┴───────┘
    ┌───┐
    │ U │         Half resolution color (1 byte for all 4 pixels)
    └───┘
    ┌───┐
    │ V │         Half resolution color (1 byte for all 4 pixels)
    └───┘

4 pixels = 6 bytes instead of 12 bytes!
```

**YUV420P specifically:**
- **Y plane**: Full resolution (640×480 = 307,200 bytes)
- **U plane**: Quarter resolution (320×240 = 76,800 bytes)
- **V plane**: Quarter resolution (320×240 = 76,800 bytes)

Total: 460,800 bytes vs RGB's 921,600 bytes = **50% smaller before any compression!**

**Visual impact:** Almost imperceptible! Your eyes can't tell the difference because:
- Brightness detail is preserved (Y at full resolution)
- Color detail is reduced (U/V at half resolution), but you have 20× fewer color sensors anyway

**That's why video uses YUV.** You get 50% size reduction with no visible quality loss, just by matching the color format to human biology.

## Frame Types: The Compression Secret

Video codecs use three types of frames:

**I-frame (Keyframe)** - Complete frame
```
┌──────────────────────────┐
│ FULL IMAGE DATA          │
│ Size: ~80 KB             │
│ Every pixel encoded      │
└──────────────────────────┘
```

**P-frame (Predicted)** - Only differences
```
┌──────────────────────────┐
│ DIFFERENCES ONLY         │
│ Size: ~12 KB             │
│ "Block A moved right 5px"│
│ "Blocks B-F unchanged"   │
└──────────────────────────┘
```

**B-frame (Bidirectional)** - Interpolated between frames
```
┌──────────────────────────┐
│ INTERPOLATED             │
│ Size: ~5 KB              │
│ "Average of prev & next" │
└──────────────────────────┘
```

Typical sequence:
```
I₀  B₁  B₂  P₃  B₄  B₅  P₆  B₇  B₈  I₉  ...
```

Only 1 full frame per 10 frames. The rest are tiny differences.

**That's how you get 280:1 compression.**

## Concrete Example: Ball Moving Across Screen

Let's use a simple 640×480 video: a ball moving across the screen.

```
Frame 0:  Frame 1:  Frame 2:  Frame 3:  Frame 4:
┌─────┐  ┌─────┐  ┌─────┐  ┌─────┐  ┌─────┐
│●    │  │ ●   │  │  ●  │  │   ● │  │    ●│
│     │  │     │  │     │  │     │  │     │
└─────┘  └─────┘  └─────┘  └─────┘  └─────┘

Ball moves right, then back left
```

### Uncompressed Storage

Each frame as YUV420P (Y = brightness, U/V = color at half resolution):

```
Per frame:
- Y plane: 640 × 480 = 307,200 bytes
- U plane: 320 × 240 =  76,800 bytes
- V plane: 320 × 240 =  76,800 bytes
─────────────────────────────────────
Total: 460,800 bytes (~450 KB)

10 frames × 460,800 = 4,608,000 bytes (4.4 MB uncompressed)
```

## Understanding Macroblocks

H.264 divides each frame into **16×16 pixel tiles** called macroblocks (MB).

For our 640×480 frame:

```
640 ÷ 16 = 40 macroblocks horizontally
480 ÷ 16 = 30 macroblocks vertically
────────────────────────────────────
Total: 1,200 macroblocks

Visual grid:
┌────┬────┬────┬────┬─── ··· ───┬────┐
│ 0  │ 1  │ 2  │ 3  │           │ 39 │  ← Row 0 (40 MBs)
├────┼────┼────┼────┼─── ··· ───┼────┤
│ 40 │ 41 │ 42 │ 43 │           │ 79 │  ← Row 1
├────┼────┼────┼────┼─── ··· ───┼────┤
│    │    │    │    │           │    │
  ...  (30 rows total)
├────┼────┼────┼────┼─── ··· ───┼────┤
│1160│1161│1162│1163│           │1199│  ← Row 29
└────┴────┴────┴────┴─── ··· ───┴────┘

Each box = 16×16 pixels
```

In our ball example:
- **Macroblock 40** (somewhere in first row) contains the ball
- **All other 1,199 macroblocks** are gray background

**This is the key:** Most macroblocks are uniform → compress to almost nothing!

## The Compression Pipeline

Every macroblock goes through 4 stages:

### Stage 1: Intra Prediction

**Predict pixels from already-encoded neighbors to reduce redundancy.**

Instead of encoding raw pixel values, H.264 predicts what pixels should be based on neighboring blocks that were already encoded.

**Important:** A 16×16 macroblock is divided into sixteen 4×4 blocks. Each 4×4 block (16 pixels) is predicted individually.

**DC mode (average prediction) for ONE 4×4 block:**

Blocks are encoded in **raster scan order** (left-to-right, top-to-bottom). When encoding a block, the encoder has already processed the blocks above and to the left. These "already encoded neighbors" have been:
1. Encoded (compressed)
2. Immediately decoded back to pixel values
3. Stored in a reconstruction buffer

Why decode immediately? Because the decoder won't have the original pixels—only the decoded ones. So the encoder must use the same decoded pixels for prediction to stay in sync with the decoder.

```
Encoding order:
┌────┬────┬────┬────┐
│ 1  │ 2  │ 3  │ 4  │  ← Already processed (encoded & decoded)
├────┼────┼────┼────┤
│ 5  │ 6  │ 7  │ 8  │  ← Block 6 can use blocks 2 (top) and 5 (left) as predictors
├────┼────┼────┼────┤
│ 9  │ 10 │ 11 │ 12 │
├────┼────┼────┼────┤
│ 13 │ 14 │ 15 │ 16 │
└────┴────┴────┴────┘

When encoding block 6:
- Block 2 (above) is already encoded & decoded → pixels available
- Block 5 (left) is already encoded & decoded → pixels available
- Use these decoded pixels to predict block 6
```

**Example for block in gray background:**

```
Block above (already decoded):
┌─────────────────┐
│ 128 128 128 128 │  ← Top rows (not used)
│ 128 128 128 128 │
│ 128 128 128 128 │
│ 128 128 128 128 │  ← BOTTOM ROW: This is the "top neighbor"
└─────────────────┘
        ↓
        These 4 pixels are used for prediction

Block to the left:                Current block we're encoding:
┌─────────────────┐               ┌─────────────────┐
│ 128 128 128[128]│ →             │ 128 128 128 128 │  ← Row 0
│ 128 128 128[128]│ →             │ 128 128 128 128 │  ← Row 1
│ 128 128 128[128]│ →             │ 128 128 128 128 │  ← Row 2
│ 128 128 128[128]│ →             │ 128 128 128 128 │  ← Row 3
└─────────────────┘               └─────────────────┘
           ↑
    RIGHTMOST COLUMN
  This is the "left neighbor"
  These 4 pixels are used

Summary of which pixels are used:
- Top neighbor = bottom row of block above: [128, 128, 128, 128]
- Left neighbor = rightmost column of block to left: [128, 128, 128, 128]

Prediction: Average of top and left = (128 + 128) / 2 = 128

Predicted block (all 16 pixels): [128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128]
Actual block (all 16 pixels):    [128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128]
Residual (all 16 pixels):        [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]  ← Difference is zero!
```

For uniform areas like background, prediction is perfect → residual is all zeros!

**For the ball (varying pixels):**

```
Already encoded neighbors:
┌─────────────────┐
│ 128 128 128 128 │ ← Top neighbor (background)
└─────────────────┘
│
│ ← Left neighbor (128, 128, 128, 128)
↓
Current 4×4 block we're encoding: [128, 135, 148, 152]

Prediction: Average = 128
Predicted block: [128, 128, 128, 128, ...]
Actual block:    [128, 135, 148, 152, ...]
Residual:        [0, 7, 20, 24, ...]  ← Small differences!
```

**This is what actually gets encoded:** The residual (difference), not the original pixels!

### Stage 2: DCT (Discrete Cosine Transform)

**DCT converts pixels to frequencies.**

**Understanding Fourier Transform first:**

The Fourier transform is a fundamental concept: **any wave can be decomposed into simpler sinusoidal waves**.

**Time domain vs Frequency domain:**

```
TIME DOMAIN (spatial for images):
Store amplitude at EVERY time point

Audio wave (1 second, 44.1 kHz):
[0.5, 0.3, 0.7, 0.2, 0.8, ...] ← 44,100 values!
 t=0  t=1  t=2  t=3  t=4

Each sample = amplitude at that specific time


FREQUENCY DOMAIN:
Store amplitude at EACH frequency

Same audio wave as frequencies:
[(440 Hz: amplitude 0.8), (880 Hz: amplitude 0.3), (1320 Hz: amplitude 0.1)]
         ↑ A note              ↑ Its harmonic     ↑ Another harmonic

Just 3 values describe the whole wave!
```

**Key insight:** A complex wave is just a sum of simple sine waves at different frequencies.

```
Example: Musical note "A" (440 Hz)

Time domain:          Frequency domain:
   ∿∿∿∿∿∿∿           Fundamental: 440 Hz → 0.8
   ↑                 Harmonic 1:  880 Hz → 0.3
44,100 samples       Harmonic 2: 1320 Hz → 0.1
                     Just 3 numbers!
```

**For images:** DCT does the same thing, but in 2D spatial domain instead of time.

- **Spatial domain** (raw pixels): Store brightness at EVERY position
- **Frequency domain** (DCT coefficients): Store amplitude at EACH frequency (how fast pixels change)

**Fourier transform says:** Any wave = sum of sine waves
**DCT says:** Any pixel block = sum of cosine waves (cosines are just shifted sines)

```
Complex pixel pattern:        Frequency breakdown:
┌──────────────┐             DC (0 Hz):     42 ← Average brightness
│ ░░▒▒▓▓██     │             Low freq:      15 ← Gentle gradient
│ ░░▒▒▓▓██     │   ═══►      Medium freq:   -3 ← Slight pattern
│ ░░▒▒▓▓██     │             High freq:      1 ← Fine details
└──────────────┘             Higher freqs:   0 ← (none present)

16×16 = 256 pixels           Just ~5 significant coefficients!
```

**Think of an image like a sound wave:**

**Low color variation = Low frequency**
- **Flat areas** (uniform gray) = **low frequencies**
- Pixels barely change → gentle, slow wave → low frequency
- Example: Background at 128, 128, 128, 128... (no variation)

**High color variation = High frequency**
- **Edges/details** (the ball) = **high frequencies**
- Pixels change rapidly → sharp, fast wave → high frequency
- Example: Edge at 128, 142, 155, 168... (rapid change)

For a 16×16 pixel macroblock, we apply DCT to each 4×4 block.

**The DCT formula:**

For a 4×4 block of pixels, the DCT coefficient at position (u, v) is:

```
F(u,v) = (1/4) × C(u) × C(v) × Σ Σ f(x,y) × cos((2x+1)uπ/8) × cos((2y+1)vπ/8)
                                 x y

where:
- f(x,y) = pixel value at position (x, y)
- F(u,v) = DCT coefficient at frequency (u, v)
- C(u) = 1/√2 if u=0, else 1
- Σ = sum over x=0..3, y=0..3
```

**Let's calculate it for uniform background:**

```
Pixels (all 128):
┌─────────────────────┐
│ 128 128 128 128     │
│ 128 128 128 128     │
│ 128 128 128 128     │
│ 128 128 128 128     │
└─────────────────────┘

Calculate F(0,0) - DC coefficient (average):
F(0,0) = (1/4) × (1/√2) × (1/√2) × Σ Σ 128 × cos(0) × cos(0)
                                        x y
       = (1/4) × (1/2) × 128 × 16     (sum of 16 pixels, cos(0) = 1)
       = (1/8) × 2048
       = 256

That 256 is the DC term under the textbook orthonormal DCT. Real codecs use a
scaled integer DCT, so the *number* differs (MPEG-1, for instance, codes the
intra DC at a fixed step of 8). The exact constant doesn't matter for intuition;
what matters is that **F(0,0) is just the block's average brightness** and every
other coefficient is zero for a flat block. We'll write it as 42 below to keep
the running example readable — treat it as "the DC value," not a literal.

Calculate F(0,1) - horizontal low frequency:
F(0,1) = (1/4) × (1/√2) × 1 × Σ Σ 128 × cos(0) × cos((2y+1)π/8)
                                  x y
       = Σ [128 × cos(π/8) + 128 × cos(3π/8) + 128 × cos(5π/8) + 128 × cos(7π/8)]
       = 128 × [cos(π/8) + cos(3π/8) + cos(5π/8) + cos(7π/8)]
       = 128 × [0.924 + 0.383 - 0.383 - 0.924]
       = 128 × 0
       = 0

Calculate F(1,0) - vertical low frequency:
Similarly, = 0 (uniform, no vertical change)

All other coefficients F(u,v) where u>0 or v>0:
= 0 (no frequency components in uniform image)
```

**Result for uniform pixels:**
```
DCT output: [42, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
             ↑ Only DC (average brightness)
```

**Now for ball pixels (varying):**

```
Pixels (varying brightness):
┌─────────────────────┐
│ 128 135 148 152     │  ← Bright (ball edge)
│ 130 142 155 157     │
│ 128 138 150 152     │
│ 128 130 138 140     │  ← Darker (background)
└─────────────────────┘

Calculate F(0,0) - DC coefficient:
F(0,0) = average brightness of the block (same role as before)
       ≈ 42  (using the same "call it 42" convention)

Calculate F(0,1) - horizontal low frequency:
Now the cos terms DON'T cancel because pixels vary!
F(0,1) = Σ [pixels × cos weights]
       ≈ 15  (non-zero because of horizontal gradient)

Calculate F(1,0) - vertical low frequency:
F(1,0) ≈ -3  (slight vertical change)

Calculate F(1,1) - diagonal frequency:
F(1,1) ≈ 8  (diagonal pattern)

Higher frequencies (u,v > 1):
Get smaller as frequency increases
F(0,2) ≈ 2, F(2,0) ≈ -1, F(1,2) ≈ 3, etc.
```

**Result for ball pixels:**
```
DCT output: [42, 15, -3, 8, 2, -1, 3, -2, 1, 0, 0, 0, 0, 0, 0, 0]
             ↑   ↑   ↑   ↑  ↑  ↑   ↑   ↑  ↑  └─ high freq → 0
             DC  horiz vertical diagonal patterns...
```

**Visual comparison:**

```
Uniform pixels:              Varying pixels:
[128, 128, 128, ...]   DCT   [128, 135, 148, ...]   DCT
        ↓               →            ↓               →
[42, 0, 0, 0, ...]            [42, 15, -3, 8, ...]
 └─ Just DC                    └─ Many frequencies
```

**Wait - both are 16 values in, 16 values out. What's the difference?**

The key is the **DISTRIBUTION** of values, not the count!

```
Before DCT (uniform pixels):
[128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128]
└─ 16 values, all similar (near 128)
   Storage if stored raw: 16 bytes
   Compressibility: Hard to compress (no pattern)

After DCT (uniform pixels):
[42, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
└─ 16 values, but 15 are ZERO!
   Entropy coding: "42, ZERO×15" = ~2 bytes
   Compressibility: Excellent! (15 zeros = long run)


Before DCT (varying pixels):
[128, 135, 148, 152, 157, 155, 150, 142, 138, 145, 150, 145, 138, 130, 128, 128]
└─ 16 values, all different
   Storage if stored raw: 16 bytes
   Compressibility: Hard to compress (all different)

After DCT (varying pixels):
[42, 15, -3, 8, 2, -1, 3, -2, 1, 0, 0, 0, 0, 0, 0, 0]
└─ 16 values, but more non-zeros (9 non-zero values)
   Entropy coding: "42, 15, -3, 8, 2, -1, 3, -2, 1, ZERO×7" = ~10 bytes
   Compressibility: Moderate (fewer zeros)
```

**The magic of DCT:**

**Important: DCT coefficients are NOT stored in the video file!**

They are **intermediary values** - just a temporary transformation that creates patterns (lots of zeros) which can be compressed efficiently by the next stages (quantization + entropy coding).

```
Pixels → DCT → [42, 0, 0, 0, ...] → Quantization → Entropy Coding → File
         └─ Not stored!              └─ Not stored!     └─ This gets stored!
         Just intermediate           Just intermediate   (~2 bytes)
```

DCT concentrates energy into fewer coefficients, creating zeros that compress well.

**Analogy:**

Think of it like organizing your room:

```
Before organizing (raw pixels):
[Book, Shirt, Pen, Shoe, Book, Shirt, Pen, Shoe, Book, ...]
└─ Everything mixed together, hard to describe efficiently

After organizing (DCT):
[Books: 5, Shirts: 3, Pens: 2, Shoes: 1, Everything else: 0, 0, 0, ...]
└─ Same items, but grouped! Now you can say "5 books" instead of listing each book
```

DCT organizes pixels by frequency (how fast they change) instead of spatial position (where they are).

**Why this matters for compression:**

Zeros compress to almost nothing!
- Uniform areas produce mostly zeros → great compression
- Detailed areas produce many non-zero coefficients → worse compression

### Stage 3: Quantization

**Quantization throws away small values.**

Divide each coefficient by quantization scale (e.g., 8):

```
Before:  [42, 15, -3, 8, 2, -1, 0, 0, ...]
After:   [ 5,  2,  0, 1, 0,  0, 0, 0, ...]  (rounded to integers)
         └──────┬──────┘
         Small values → 0
```

More zeros = better compression!

### Stage 4: Entropy Coding (CABAC)

**What is entropy?**

In information theory, **entropy** measures the amount of "surprise" or "randomness" in data.

```
LOW ENTROPY (predictable, compressible):
Data: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
      ↑ No surprise! Every value is the same.
      If I tell you the first value is 0, you can predict all others: 0, 0, 0...
      This contains very little "information"

HIGH ENTROPY (random, incompressible):
Data: [7, 142, 3, 251, 88, 19, 203, 44, 167, 9, 231, 102, 71, 189, 36, 154]
      ↑ Maximum surprise! Every value is unpredictable.
      Knowing the first value tells you NOTHING about the next value
      This contains maximum "information"
```

**Entropy formula:**

For data with possible values and their probabilities:

```
Entropy (H) = -Σ P(x) × log₂(P(x))

Example 1: All zeros [0, 0, 0, 0, ...]
P(0) = 100% = 1.0
P(other) = 0%

H = -(1.0 × log₂(1.0)) = -(1.0 × 0) = 0 bits
↑ Zero entropy! Perfectly predictable, needs ~0 bits to store

Example 2: Random bytes [7, 142, 3, 251, ...]
Each byte (0-255) equally likely
P(x) = 1/256 for each value

H = -Σ (1/256 × log₂(1/256)) = 8 bits per symbol
↑ Maximum entropy for a byte! Need full 8 bits to store each value

Example 3: Mostly zeros [0, 0, 0, 5, 0, 0, 0, 0, ...]
P(0) = 90% = 0.9
P(5) = 10% = 0.1

H = -(0.9 × log₂(0.9) + 0.1 × log₂(0.1))
  = -(0.9 × -0.152 + 0.1 × -3.322)
  = -(-0.137 - 0.332)
  = 0.469 bits per symbol
↑ Low entropy! Highly predictable, needs less than 1 bit per value on average
```

**Key insight:** Low entropy = high compressibility!

The more predictable (lower entropy) your data is, the fewer bits you need to store it.

**Entropy coding** assigns short codes to frequent values, long codes to rare values:

```
Frequent values (high probability) → Short codes
Rare values (low probability)     → Long codes

Example:
Value 0 appears 90% of the time  → encode as "1"        (1 bit)
Value 5 appears 10% of the time  → encode as "01"       (2 bits)

Average bits per value = 0.9 × 1 + 0.1 × 2 = 1.1 bits
Instead of 8 bits per value!
```

**Now, let's return to our compression pipeline.**

After quantization, we have data with **low entropy** (mostly zeros). Entropy coding exploits this!

**In H.264, entropy coding (CABAC/CAVLC) compresses patterns using run-length encoding for zeros:**

```
Data:     [5, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0, ...]
Encoded:  "5, 2, ZERO×1, 1, ZERO×11"
Bytes:    ~6 bytes instead of 16 values!
          ↑ THIS is what gets stored in the compressed I-frame!

Original 4×4 block: 16 pixels = 16 bytes
After full pipeline: 6 bytes stored in file
Compression ratio: 16 → 6 = 2.7:1 (just for this block!)
```

**This is why zeros compress so well.**

### Why Background = 4 Bytes, Ball = 45 Bytes

**Background macroblock:**
```
1. Pixels: All 128 (uniform gray)
2. DCT: [42, 0, 0, 0, 0, ...] → mostly zeros
3. Quantize: [5, 0, 0, 0, 0, ...] → still mostly zeros
4. Entropy code: "5, ZERO×15"
   Result: ~4 bytes
```

**Ball macroblock:**
```
1. Pixels: 128, 135, 148, 152, 148, 135, ... (varying)
2. DCT: [42, 15, -3, 8, 2, -1, 3, -2, ...] → many non-zero
3. Quantize: [5, 2, 0, 1, 0, 0, 1, 0, ...] → some non-zero remain
4. Entropy code: "5, 2, ZERO×1, 1, ZERO×2, 1, ..."
   Result: ~45 bytes
```

**Uniform areas compress ~11× better than detailed areas!**

## Frame 0: I-frame (Keyframe)

```
┌──────────────────────────────────────────────┐
│ SPS (Sequence Parameter Set)           50 B  │
│ - Resolution: 640×480                        │
│ - Profile: Baseline                          │
├──────────────────────────────────────────────┤
│ PPS (Picture Parameter Set)            20 B  │
│ - Quantization parameters                    │
├──────────────────────────────────────────────┤
│ Slice Header                            30 B │
│ - Frame type: I-frame                        │
├──────────────────────────────────────────────┤
│ Macroblock Data (1,200 macroblocks)          │
│                                              │
│  MB 0:  Background, DCT: [5,0,0,...] →  4 B  │
│  MB 1:  Background, DCT: [5,0,0,...] →  4 B  │
│  MB 2:  Background, DCT: [5,0,0,...] →  4 B  │
│  ...                                         │
│  MB 39: Background, DCT: [5,0,0,...] →  4 B  │
│                                              │
│  MB 40: BALL! DCT: [42,15,-3,8,...] → 45 B   │
│          ↑ Only macroblock with detail!      │
│                                              │
│  MB 41: Background, DCT: [5,0,0,...] →  4 B  │
│  MB 42: Background, DCT: [5,0,0,...] →  4 B  │
│  ...                                         │
│  MB 1199: Background, DCT: [5,0,...] →  4 B  │
│                                              │
│  Calculation:                                │
│  - 1,199 background MBs: 1,199 × 4 = 4,796 B │
│  - 1 ball MB: 45 B                           │
│  - Total macroblock data: 4,841 B            │
└──────────────────────────────────────────────┘

Frame 0 total: 50 + 20 + 30 + 4,841 = 4,941 B (~5 KB)

Compression ratio: 460,800 B → 5,000 B = 92:1
```

**Why so good?** 1,199 out of 1,200 macroblocks are uniform!

## Frame 1: P-frame (Predicted)

Ball moved from X=10 to X=20 (10 pixels right).

**What changed?**
- **MB 40** (old ball position) → now background
- **MB 41** (new ball position) → now has ball
- **All other 1,198 MBs** → unchanged

```
┌──────────────────────────────────────────────┐
│ Slice Header (P-frame)                 25 B  │
│ - Reference: Frame 0                         │
├──────────────────────────────────────────────┤
│ Macroblock Data (1,200 macroblocks)          │
│                                              │
│  MB 0-39: SKIP                         5 B   │
│    ↑ Encoded as: mb_skip_run = 40            │
│       (Variable-length code: ~10 bits)       │
│                                              │
│  MB 40: Old ball position              12 B  │
│          Type: Inter-predicted               │
│          Motion vector: (+10, 0)             │
│          "Copy from Frame 0 + 10px right"    │
│          Residual: [0,0,...] (perfect!)      │
│                                              │
│  MB 41: New ball position              40 B  │
│          Type: Intra-predicted               │
│          New content, can't reference old    │
│          DCT data: [42,15,-3,8,...]          │
│          ↑ Ball appears at new location!     │
│                                              │
│  MB 42-1199: SKIP                      11 B  │
│    ↑ Encoded as: mb_skip_run = 1158          │
│       (~11 bits for 1,158 macroblocks!)      │
│                                              │
│  Calculation:                                │
│  - SKIP MBs: 40 + 1,158 = 1,198 MBs = 16 B   │
│  - Inter MB 40: 12 B                         │
│  - Intra MB 41: 40 B                         │
│  - Total macroblock data: 68 B               │
└──────────────────────────────────────────────┘

Frame 1 total: 25 + 68 = 93 B

Compression ratio: 460,800 B → 93 B = 4,954:1!
```

**Extreme compression because only 2 out of 1,200 macroblocks changed!**

## Macroblock Types Explained

### 1. SKIP Macroblock (Cheapest)

```
Bitstream encoding: mb_skip_run = N
Meaning: "Next N macroblocks are identical to reference frame"

Encoding efficiency:
- 1 SKIP:      "1"           (1 bit)
- 2 SKIPs:     "01"          (2 bits)
- 40 SKIPs:    "0000101000"  (10 bits → 0.25 bits per MB!)
- 1,158 SKIPs: ~11 bits      (0.009 bits per MB!)

Decoding: Just copy 16×16 pixels from reference frame at same position
```

**Visual:**
```
Reference Frame 0:         Current Frame 1:
┌─────────────────┐        ┌─────────────────┐
│ [gray pixels]   │  COPY  │ [gray pixels]   │
│ [gray pixels]   │  ───→  │ [gray pixels]   │
│ [gray pixels]   │        │ [gray pixels]   │
└─────────────────┘        └─────────────────┘
     MB 0                       MB 0
```

### 2. Inter-predicted Macroblock (Motion Vector)

```
Bitstream structure:
├─ mb_type: P_L0_16x16         (3 bits)
├─ ref_idx: 0                  (1 bit)  "Use Frame 0"
├─ mvd_x: +10                  (8 bits) "Move right 10px"
├─ mvd_y: 0                    (1 bit)  "No vertical movement"
├─ coded_block_pattern: 0      (6 bits) "No residual data"
└─ Total: ~20 bits → 12 bytes with overhead
```

**Visual:**
```
Reference Frame 0:         Current Frame 1:
┌─────────────────┐        ┌─────────────────┐
│  ●  [gray]      │  MOVE  │     [gray] ●    │
│     [gray]      │  ───→  │     [gray]      │
└─────────────────┘   +10  └─────────────────┘
    MB 40 (ball)              MB 40 (gray, but moved from left)
```

**Decoding algorithm:**
```c
void decode_inter_mb(uint8_t *current, uint8_t *ref, int mv_x, int mv_y) {
    // Copy 16×16 pixels with motion vector offset
    for (int y = 0; y < 16; y++) {
        for (int x = 0; x < 16; x++) {
            current[y*640 + x] = ref[(y+mv_y)*640 + (x+mv_x)];
        }
    }
    // If residual present, add it (in this case, cbp=0, so skip)
}
```

### 3. Intra-predicted Macroblock (New Content)

```
Bitstream structure:
├─ mb_type: I_16x16_DC         (4 bits)
├─ intra_pred_mode: DC         (2 bits)  "Predict from average"
├─ coded_block_pattern: 0xFFFF (16 bits) "All blocks have data"
├─ mb_qp_delta: 0              (1 bit)
└─ DCT coefficients:           (219 bits)
   └─ Luma Y: 16 4×4 blocks
   └─ Chroma U/V: 8 4×4 blocks

Total: ~272 bits → 40 bytes with overhead
```

**Visual:**
```
Current Frame 1 (MB 41):
┌─────────────────┐
│      ●          │  ← Ball appears here (new content)
│                 │     Can't copy from Frame 0!
└─────────────────┘     Must encode full DCT data
```

**Why 40 bytes?** Must encode actual pixel information, similar to I-frame macroblock.

## Decoding I-frame: Complete Pipeline

### Input: Compressed I-frame (5,000 bytes)

Let's decode **MB 40** (the ball macroblock) step by step.

**Step 1: Entropy Decode (CABAC)**

Remember from the compression pipeline: we stored `"5, 2, ZERO×1, 1, ZERO×11"` in ~6 bytes.

Now we reverse it:

```
Input:  ~6 bytes from file "5, 2, ZERO×1, 1, ZERO×11"
        ↑ This is what was stored in the compressed I-frame!

CABAC decoder reconstructs the quantized DCT coefficients:

Output: [5, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        ↑ 16 coefficients for one 4×4 block
        ↑ Same as the quantized values from compression pipeline!
```

**Step 2: Inverse Quantization**

Multiply each coefficient by quantization scale (e.g., 8):

```c
for (int i = 0; i < 16; i++) {
    coeffs[i] *= 8;
}
```

```
Input:  [5, 2, 0, 1, 0, 0, 1, 0, 0, 0, 0, ...]
Output: [40, 16, 0, 8, 0, 0, 8, 0, 0, 0, 0, ...]
```

**Step 3: Inverse DCT**

Transform from frequency domain to spatial domain:

```c
void inverse_dct_4x4(int16_t coeffs[16], uint8_t pixels[16]) {
    // DCT formula (simplified):
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            float sum = 0;
            for (int v = 0; v < 4; v++) {
                for (int u = 0; u < 4; u++) {
                    sum += coeffs[v*4 + u] *
                           cos((2*x+1)*u*π/8) *
                           cos((2*y+1)*v*π/8);
                }
            }
            pixels[y*4 + x] = CLIP(sum, 0, 255);
        }
    }
}
```

```
Input (frequency):  [40, 16, 0, 8, 0, 0, 8, 0, ...]
Output (spatial):   [7, 14, 20, 24, 20, 14, 7, 2, 10, 17, 22, 17, 10, 2, 0, 0]
                    ↑ These are RESIDUALS (differences), not final pixels!
```

**Wait - why residuals?**

Remember from the compression pipeline (Stage 1):
- **Encoder**: actual pixels - predicted pixels = **residual**
- The encoder applied DCT to the **RESIDUAL**, not the original pixels!

So when we decode:
- Inverse DCT gives us back the **residual**
- We need to ADD it to the prediction to get the actual pixels

**Step 4: Intra Prediction (same as compression)**

Predict current block from already-decoded neighboring blocks.

For DC mode (average of neighbors):

```c
// Calculate average of left and top pixels
uint8_t left_avg = average(left_neighbor_pixels);   // e.g., 128
uint8_t top_avg = average(top_neighbor_pixels);     // e.g., 128
uint8_t predicted = (left_avg + top_avg + 1) / 2;   // 128

// Fill prediction buffer
for (int i = 0; i < 16; i++) {
    prediction[i] = 128;
}
```

**Connecting to compression pipeline:**

```
COMPRESSION (Stage 1):               DECOMPRESSION (Step 3 & 4):
Actual:     [135, 142, 148, ...]     Prediction: [128, 128, 128, ...]
Prediction: [128, 128, 128, ...]     Residual:   [7, 14, 20, ...]  ← from Inverse DCT
            ↓                                     ↓
Residual:   [7, 14, 20, ...]         Actual:     [135, 142, 148, ...] ← Add them!
            (encode this)                         (final pixels)
```

**Step 5: Add Residual to Prediction**

```c
for (int i = 0; i < 16; i++) {
    int pixel = prediction[i] + residual[i];
    output[i] = CLIP(pixel, 0, 255);
}
```

```
Prediction: [128, 128, 128, 128, 128, 128, 128, 128, ...]
Residual:   [7, 14, 20, 24, 20, 14, 7, 2, 10, 17, 22, 17, 10, 2, 0, 0]
            ↑ From Step 3 (Inverse DCT output)

Final:      [135, 142, 148, 152, 148, 142, 135, 130, 138, 145, 150, 145, 138, 130, 128, 128]
            ↑ These are the actual pixels written to frame buffer!
```

**Step 6: Write to Frame Buffer**

```c
// MB 40 is at position (x=40, y=0) in macroblock grid
// That's pixel position (640, 0)
int mb_x = 40 % 40 = 0;  // Actually MB 40 is somewhere else, let's say x=10
int mb_y = 40 / 40 = 1;
int pixel_x = mb_x * 16 = 160;
int pixel_y = mb_y * 16 = 16;

// Write 4×4 block to frame
for (int y = 0; y < 4; y++) {
    for (int x = 0; x < 4; x++) {
        frame_buffer[(pixel_y + y) * 640 + (pixel_x + x)] = output[y*4 + x];
    }
}
```

**Repeat for all 16 4×4 blocks in the macroblock, plus chroma blocks.**

### Output: Complete YUV Frame

After processing all 1,200 macroblocks:

```
Frame 0 (decoded):
├─ Y plane: 640 × 480 = 307,200 bytes
│  [128, 128, 128, ... 135, 142, 148, 152, ... 128, 128, ...]
│   └─ background          └─ ball           └─ background
│
├─ U plane: 320 × 240 = 76,800 bytes
│  [128, 128, 128, ... 120, 118, 115, ... 128, 128, ...]
│
└─ V plane: 320 × 240 = 76,800 bytes
   [128, 128, 128, ... 138, 140, 142, ... 128, 128, ...]

Total: 460,800 bytes of raw YUV420P pixels
```

**Two types of frame buffers:**

1. **Decoder frame buffer (YUV)**: Where the decoded video lives
   - The decoder writes YUV data directly (as shown in the code above)
   - Reference frames for P-frames are stored in YUV format
   - This is what video players and applications work with

2. **Display frame buffer (RGB)**: Where the monitor reads from
   - The GPU/display hardware expects RGB format
   - YUV→RGB conversion happens when displaying
   - Modern GPUs have hardware YUV→RGB converters that do this during scanout

**The pipeline:**
```
Video decoder
    ↓
YUV frame buffer (460,800 bytes)
    ↓ YUV→RGB conversion (GPU hardware or software)
RGB display frame buffer (921,600 bytes)
    ↓
Monitor
```

So yes, the decoder's frame buffer is in YUV! Only the final display step requires RGB.

## Decoding P-frame: Complete Pipeline

### Input: Compressed P-frame (93 bytes)

Frame 1 references Frame 0. Let's decode each macroblock type:

**Decoding SKIP Macroblocks (MB 0-39, MB 42-1199)**

```c
// Read skip count from bitstream
int skip_count = read_exp_golomb(bitstream);  // Returns 40

// Copy macroblocks from reference frame
for (int i = 0; i < skip_count; i++) {
    int mb_idx = current_mb + i;
    int mb_x = (mb_idx % 40) * 16;
    int mb_y = (mb_idx / 40) * 16;

    // Copy 16×16 pixels
    for (int y = 0; y < 16; y++) {
        for (int x = 0; x < 16; x++) {
            int offset = (mb_y + y) * 640 + (mb_x + x);
            current_frame[offset] = reference_frame[offset];
        }
    }
}
```

**Decoding Inter Macroblock (MB 40)**

```c
// Read macroblock header
int mb_type = read_exp_golomb(bitstream);     // P_L0_16x16
int ref_idx = read_bits(bitstream, 1);        // 0 (use Frame 0)
int mvd_x = read_signed_exp_golomb(bitstream); // +10
int mvd_y = read_signed_exp_golomb(bitstream); // 0
int cbp = read_coded_block_pattern(bitstream); // 0 (no residual)

// Calculate actual motion vector
int pred_mvx = predict_motion_vector_x(mb_idx);  // Usually 0 for first MB
int mv_x = pred_mvx + mvd_x;  // 0 + 10 = 10
int mv_y = 0 + mvd_y;          // 0 + 0 = 0

// Motion compensation
int mb_x = (40 % 40) * 16;  // Pixel x position
int mb_y = (40 / 40) * 16;  // Pixel y position

for (int y = 0; y < 16; y++) {
    for (int x = 0; x < 16; x++) {
        int src_x = mb_x + x + mv_x;  // +10 pixels
        int src_y = mb_y + y + mv_y;
        int dst_offset = (mb_y + y) * 640 + (mb_x + x);
        int src_offset = src_y * 640 + src_x;

        current_frame[dst_offset] = reference_frame[src_offset];
    }
}

// Add residual if cbp != 0 (in this case, cbp = 0, so skip)
```

**Visual effect:**
```
Reference Frame 0:         Current Frame 1:
┌─────────────────┐        ┌─────────────────┐
│  ●  [gray]      │        │     [gray]      │
│     [gray]      │        │     [gray]      │
└─────────────────┘        └─────────────────┘
    MB 40                      MB 40
  (ball at x=10)             (gray, copied from x=20 of Frame 0)
```

**Decoding Intra Macroblock (MB 41)**

Identical to I-frame macroblock decoding:

```c
// Same 5 steps:
1. Entropy decode → DCT coefficients
2. Inverse quantization → scaled coefficients
3. Inverse DCT → pixel residuals
4. Intra prediction → predicted pixels
5. Add residual to prediction → final pixels
```

This creates the ball at the new position (MB 41).

### Output: Complete YUV Frame

```
Frame 1 (decoded):
├─ Y plane: 640 × 480 = 307,200 bytes
│  [128, 128, 128, ... 128, 128, 135, 142, 148, 152, ... 128, ...]
│   └─ background (copied) └─ ball at new position └─ background
│
├─ U plane: 320 × 240 = 76,800 bytes
├─ V plane: 320 × 240 = 76,800 bytes

Total: 460,800 bytes of raw YUV420P pixels
```

**Same size as I-frame output!** Both produce complete frames.

## Reference Frame Management

**Critical detail:** P-frames reference the MOST RECENTLY DECODED frame, not the I-frame!

```
Decoding sequence:

Frame 0 (I-frame):
  ↓ Decode → Store as reference_frame[0]

Frame 1 (P-frame):
  ↓ Decode using reference_frame[0] → Store as reference_frame[1]

Frame 2 (P-frame):
  ↓ Decode using reference_frame[1] (NOT reference_frame[0]!)
  ↓ Store as reference_frame[2]

Frame 3 (P-frame):
  ↓ Decode using reference_frame[2]
```

**P-frames chain together:**

```
Frame 0 (I-frame)
    ↓ reference
Frame 1 (P-frame) = Frame 0 + changes
    ↓ reference
Frame 2 (P-frame) = Frame 1 + changes
    ↓ reference
Frame 3 (P-frame) = Frame 2 + changes
```

**This is why you can't skip frames when seeking!** Frame 3 depends on Frame 2, which depends on Frame 1, which depends on Frame 0.

You must decode from the nearest I-frame.

## The Complete Picture

```
video.mp4 (5 MB file)
    ↓
[Compressed H.264 data]
    ↓ Parse NAL units
[Slice header + Macroblocks]
    ↓ For each macroblock:

    I-frame:                    P-frame:
    ├─ Entropy decode           ├─ SKIP? Copy from ref
    ├─ Inverse quantization     ├─ Inter? Motion compensate
    ├─ Inverse DCT              │  └─ Add residual if present
    ├─ Intra prediction         ├─ Intra? Same as I-frame
    └─ Add residual             └─ Write to frame buffer

    ↓
[YUV Frame Buffer]
460,800 bytes (640×480 YUV420P)
    ↓
Ready for display
```

## Why It Compresses So Well

**1. Spatial redundancy (within a frame):**
- Most of the frame is uniform (background)
- DCT produces mostly zeros for uniform areas
- Zeros compress to almost nothing with entropy coding

**2. Temporal redundancy (between frames):**
- Most macroblocks don't change between frames
- SKIP macroblocks cost ~1 bit each
- Motion vectors are cheaper than full pixel data

**3. Perceptual optimization:**
- Human eyes less sensitive to color detail → U/V at half resolution
- Small DCT coefficients (high frequency) often discarded → barely noticeable

**Example compression breakdown:**

```
Background macroblock:
- 16×16 pixels = 256 bytes uncompressed
- After DCT/quantization: mostly zeros
- After entropy coding: 4 bytes
- Compression: 256 → 4 = 64:1

Ball macroblock:
- 16×16 pixels = 256 bytes uncompressed
- After DCT/quantization: some non-zeros
- After entropy coding: 45 bytes
- Compression: 256 → 45 = 5.7:1

P-frame SKIP macroblock:
- 16×16 pixels = 256 bytes uncompressed
- Just copy from reference: 1 bit (amortized)
- Compression: 256 → 0.125 bytes = 2,048:1!
```

## The Fundamental Truth

After all the complexity—NAL units, macroblocks, DCT transforms, motion vectors, entropy coding—what's actually happening?

**Compressed data → Mathematical transformations → Pixel values**

```c
// The essence of video decoding:
uint8_t frame[307200];  // Y plane buffer

for (int mb = 0; mb < 1200; mb++) {
    uint8_t pixels[256];

    if (is_skip(mb)) {
        copy_pixels(pixels, reference_frame, mb);
    } else if (is_inter(mb)) {
        motion_compensate(pixels, reference_frame, mv_x, mv_y);
        add_residual(pixels, decoded_residual);
    } else {
        decode_dct_coefficients(bitstream, coeffs);
        inverse_dct(coeffs, pixels);
        add_prediction(pixels);
    }

    write_to_frame(frame, mb, pixels);
}

// frame now contains 307,200 pixel brightness values
// Ready to display
```

Every frame. 30-60 times per second.

**No magic. Just deterministic math.**

The DCT is a formula. The quantization is division. The entropy coding is pattern matching. The motion compensation is copying with an offset.

All of it—every single step—is pure logic.

**That's video compression.**

## Postscript: we actually built this

None of the above is a thought experiment. The decoder in
[`src/video/decoder/`](../../src/video/decoder/)
implements every stage — bitstream parsing, VLC entropy decode, inverse
quantization, inverse DCT, intra reconstruction, and motion-compensated P-frames
— and its output matches ffmpeg **to within a max per-pixel difference of ~4**
(pure floating-point IDCT rounding), with **no drift across P-frames**. That
last point is the real proof the temporal story above is correct: if motion
compensation or residual addition were wrong, the error would compound
frame-over-frame instead of staying flat.

You can watch it decode in real time — it opens an SDL2 window and renders each
frame:

```bash
cd src/video/decoder
ffmpeg -i your_video.mp4 -c:v mpeg1video -bf 0 -g 12 -qscale:v 4 -an -f mpeg1video clip.m1v
zig build run -- --play clip.m1v
```

The two companion documents take it from here:
- [implementation.md](implementation.md) — building the decoder, and the bugs
  that the "no magic" principle had to survive contact with.
- [streaming.md](streaming.md) — serving the decoded video over a network.
