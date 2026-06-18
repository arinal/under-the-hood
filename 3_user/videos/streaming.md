# Video Streaming: Building Your Own YouTube

You want to stream video over the network. Not download-then-play. Not serve a single MP4 file. **Real streaming** where viewers with slow connections get lower quality, fast connections get HD, and nobody waits for buffering.

How does YouTube do it? Netflix? Twitch?

Let's build one.

> This is the third document in a series. [fundamentals.md](fundamentals.md)
> explains how a frame is compressed; [implementation.md](implementation.md)
> builds a real decoder (the working MPEG-1 one in
> [`src/video/decoder/`](../../src/video/decoder/))
> that turns those bits back into pixels. Streaming is the layer *above* the
> codec: it's about chopping an already-encoded video into pieces and serving
> them over HTTP. The key insight is that streaming barely cares which codec the
> segments contain — it's plumbing around the decoder, not part of it.

## The Mystical Behavior

**What you might think:**
- Server sends video file → Client plays it
- Just HTTP serving an MP4, right?

**What actually happens:**
- Server has **thousands** of video files per video
- Client requests tiny pieces every few seconds
- Quality changes mid-playback based on network speed
- Millions of viewers watch simultaneously without overwhelming the server

**Open Chrome DevTools while watching YouTube:**

```
Network tab shows hundreds of requests:

GET /videoplayback?id=...&itag=137&range=0-500000      # 1080p video, segment 0
GET /videoplayback?id=...&itag=140&range=0-200000      # Audio segment 0
GET /videoplayback?id=...&itag=137&range=500001-1000000 # 1080p video, segment 1
GET /videoplayback?id=...&itag=136&range=1000001-1500000 # 720p video, segment 2 (quality dropped!)
...
```

Each request is **a few seconds of video**. Quality changes dynamically. Audio and video are separate.

**Where are these segments stored? How does the player know what to request? Why so many files?**

Let's demystify it.

## Streaming vs. Download

### Download-and-Play (Old Way)

```
Server:
  video.mp4 (100 MB file)

Client downloads:
  [====================] 100% complete (2 minutes wait)

Then plays:
  [▶ Playing...]

Problems:
- Must download entire file before starting
- Can't skip ahead (not downloaded yet)
- Wasted bandwidth if viewer leaves after 10 seconds
- Single quality for all network speeds
```

### Progressive Download (Better)

```
Server:
  video.mp4 (100 MB file)

Client downloads while playing:
  [======>             ] 30% complete
  [▶ Playing...        ] Can play what's buffered

Moov atom at start allows seeking:
┌──────────────────────────────────────┐
│ moov (metadata at byte 0)            │
│ - stco: frame offsets                │
│ - stsz: frame sizes                  │
├──────────────────────────────────────┤
│ mdat (video data)                    │
│ - Frame 0: bytes 2080-7080           │
│ - Frame 1: bytes 7081-7173           │
│ ...                                  │
└──────────────────────────────────────┘

Better, but:
- Still one quality (720p viewer downloads 4K data!)
- Can't adapt to changing network conditions
- Server sends entire file even if viewer quits
```

### Adaptive Streaming (Modern)

```
Server stores:
  video_1080p_segment0.m4s (2 seconds, 1080p)
  video_1080p_segment1.m4s (2 seconds, 1080p)
  video_1080p_segment2.m4s (2 seconds, 1080p)
  ...
  video_720p_segment0.m4s  (2 seconds, 720p)
  video_720p_segment1.m4s  (2 seconds, 720p)
  ...
  video_480p_segment0.m4s  (2 seconds, 480p)
  video_480p_segment1.m4s  (2 seconds, 480p)
  ...
  audio_segment0.m4a       (2 seconds, audio)
  audio_segment1.m4a       (2 seconds, audio)
  ...
  manifest.mpd             (or manifest.m3u8 for HLS)

Client logic:
  1. Download manifest (index of all segments)
  2. Measure current bandwidth
  3. Request appropriate quality for next segment
  4. Network slow? Request 480p segment
  5. Network fast? Request 1080p segment
  6. Repeat every 2 seconds

Advantages:
- Instant start (first segment is tiny)
- Quality adapts to network in real-time
- Can skip ahead (just request later segments)
- Server only sends what's watched
- Scales to millions of viewers (static files + CDN)
```

**This is how YouTube, Netflix, Twitch, and every modern streaming service works.**

## The Two Dominant Protocols

### HLS (HTTP Live Streaming)
- Created by Apple
- Uses `.m3u8` manifest files
- Segments are `.ts` (MPEG-TS) or `.m4s` (fragmented MP4)
- Supported everywhere (browsers, phones, TVs)

### DASH (Dynamic Adaptive Streaming over HTTP)
- Open standard
- Uses `.mpd` (Media Presentation Description) manifest
- Segments are `.m4s` (fragmented MP4)
- More flexible than HLS

**They work almost identically.** Let's use HLS because it's simpler.

## HLS: How It Actually Works

### Step 1: Prepare Video (Server-side)

You have `input.mp4` (1920×1080, 5 minutes, 30fps).

**Transcode to multiple qualities:**

```bash
ffmpeg -i input.mp4 \
  -vf scale=1920:1080 -b:v 5000k -maxrate 5000k -bufsize 10000k output_1080p.mp4 \
  -vf scale=1280:720  -b:v 2800k -maxrate 2800k -bufsize 5600k  output_720p.mp4 \
  -vf scale=854:480   -b:v 1400k -maxrate 1400k -bufsize 2800k  output_480p.mp4 \
  -vf scale=640:360   -b:v 800k  -maxrate 800k  -bufsize 1600k  output_360p.mp4
```

**Result:** 4 MP4 files at different bitrates.

### Step 2: Segment Each Quality

```bash
# Segment 1080p into 2-second chunks
ffmpeg -i output_1080p.mp4 \
  -c copy \
  -f hls \
  -hls_time 2 \
  -hls_list_size 0 \
  -hls_segment_filename "1080p/segment_%03d.ts" \
  1080p/playlist.m3u8

# Repeat for 720p, 480p, 360p
```

**Result:**

```
1080p/
  segment_000.ts  (2 seconds, 1.2 MB)
  segment_001.ts  (2 seconds, 1.2 MB)
  segment_002.ts  (2 seconds, 1.2 MB)
  ...
  segment_149.ts  (2 seconds, 1.2 MB)  ← 5 minutes = 150 segments
  playlist.m3u8

720p/
  segment_000.ts  (2 seconds, 700 KB)
  segment_001.ts  (2 seconds, 700 KB)
  ...
  playlist.m3u8

480p/
  segment_000.ts  (2 seconds, 350 KB)
  ...
  playlist.m3u8

360p/
  segment_000.ts  (2 seconds, 200 KB)
  ...
  playlist.m3u8
```

**Each segment is a self-contained video chunk:**
- Starts with an I-frame (keyframe)
- Contains ~60 frames (2 seconds × 30 fps)
- Can be decoded independently

### Step 3: Create Master Playlist

The master playlist tells clients what qualities are available:

```m3u8
#EXTM3U
#EXT-X-VERSION:3

# 1080p stream
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
1080p/playlist.m3u8

# 720p stream
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
720p/playlist.m3u8

# 480p stream
#EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=854x480
480p/playlist.m3u8

# 360p stream
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
360p/playlist.m3u8
```

**This is just a text file!**

### Step 4: Individual Playlists

Each quality has its own playlist listing segments:

```m3u8
# 1080p/playlist.m3u8
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:2
#EXT-X-MEDIA-SEQUENCE:0

#EXTINF:2.000000,
segment_000.ts
#EXTINF:2.000000,
segment_001.ts
#EXTINF:2.000000,
segment_002.ts
#EXTINF:2.000000,
segment_003.ts
...
#EXTINF:2.000000,
segment_149.ts
#EXT-X-ENDLIST
```

**Again, just a text file!** It's an index of segment URLs.

### Step 5: Client Playback Logic

```
Client starts playing:

1. GET master.m3u8
   ↓
   Parse: 4 qualities available (360p, 480p, 720p, 1080p)
   ↓
   Measure bandwidth (maybe from previous playback, or start with low quality)

2. Choose quality: Let's start with 720p
   ↓
   GET 720p/playlist.m3u8
   ↓
   Parse: 150 segments (segment_000.ts ... segment_149.ts)

3. Download first segment
   ↓
   GET 720p/segment_000.ts (700 KB, takes 200ms to download)
   ↓
   Measured bandwidth: 700KB / 0.2s = 3.5 MB/s = 28 Mbps
   ↓
   Decode segment (with a decoder like the one we built in implementation.md)
   ↓
   Play 2 seconds of video

4. While playing segment 0, download segment 1 in background
   ↓
   GET 720p/segment_001.ts (700 KB, takes 180ms)
   ↓
   Bandwidth: 700KB / 0.18s = 31 Mbps (good!)
   ↓
   Buffer segment 1

5. Segment 0 finished playing. Switch to segment 1 (already buffered!)
   ↓
   Play segment 1
   ↓
   While playing, download segment 2

6. Bandwidth dropped! Segment 2 took 500ms to download
   ↓
   Bandwidth: 700KB / 0.5s = 11 Mbps (slow!)
   ↓
   Decision: Switch to 480p for next segment

7. GET 480p/segment_003.ts (350 KB, takes 150ms)
   ↓
   Bandwidth recovered: 350KB / 0.15s = 18 Mbps
   ↓
   Stay at 480p for now

8. Repeat: measure bandwidth, choose quality, download next segment
```

**This is the adaptive bitrate algorithm!** Simple logic:
- Fast download → increase quality
- Slow download → decrease quality
- Keep 5-10 segments buffered ahead

## Building a Streaming Server

Let's build it. Not a toy—a **real streaming server**.

### Architecture

```
┌─────────────────────────────────────────────────────────┐
│ CLIENT (Browser/Player)                                 │
│ 1. Request master.m3u8                                  │
│ 2. Choose quality based on bandwidth                    │
│ 3. Request segments: GET /1080p/segment_003.ts          │
│ 4. Decode and play                                      │
└─────────────────────────────────────────────────────────┘
                            ↓ HTTP requests
┌─────────────────────────────────────────────────────────┐
│ WEB SERVER (nginx or custom)                            │
│ - Serve static files (m3u8 + .ts segments)              │
│ - CORS headers for browser playback                     │
│ - Byte-range requests for seeking                       │
└─────────────────────────────────────────────────────────┘
                            ↓ reads files
┌─────────────────────────────────────────────────────────┐
│ STORAGE                                                 │
│ /videos/video123/                                       │
│   ├── master.m3u8                                       │
│   ├── 1080p/                                            │
│   │   ├── playlist.m3u8                                 │
│   │   ├── segment_000.ts                                │
│   │   ├── segment_001.ts                                │
│   │   └── ...                                           │
│   ├── 720p/                                             │
│   ├── 480p/                                             │
│   └── 360p/                                             │
└─────────────────────────────────────────────────────────┘
                            ↑ created by
┌─────────────────────────────────────────────────────────┐
│ TRANSCODER (ffmpeg)                                     │
│ 1. Accept video upload                                  │
│ 2. Transcode to multiple bitrates (1080p, 720p, ...)    │
│ 3. Segment each quality into 2-second .ts files         │
│ 4. Generate m3u8 playlists                              │
└─────────────────────────────────────────────────────────┘
                            ↑ HTTP POST
┌─────────────────────────────────────────────────────────┐
│ UPLOADER (Creator's device)                             │
│ - Webcam/screen capture                                 │
│ - Encode with OBS/ffmpeg                                │
│ - Upload to server                                      │
└─────────────────────────────────────────────────────────┘
```

### Implementation: Simple Streaming Server

```python
# streaming_server.py
from flask import Flask, request, send_file, jsonify
import subprocess
import os
import uuid

app = Flask(__name__)
VIDEOS_DIR = "videos"

# Upload endpoint
@app.route('/upload', methods=['POST'])
def upload_video():
    """Accept video upload, transcode to HLS, return video ID"""

    # Save uploaded file
    video_file = request.files['video']
    video_id = str(uuid.uuid4())
    input_path = f"/tmp/{video_id}_input.mp4"
    video_file.save(input_path)

    # Create output directory
    output_dir = f"{VIDEOS_DIR}/{video_id}"
    os.makedirs(output_dir, exist_ok=True)

    # Transcode to multiple qualities
    qualities = [
        {"name": "1080p", "width": 1920, "height": 1080, "bitrate": "5000k"},
        {"name": "720p",  "width": 1280, "height": 720,  "bitrate": "2800k"},
        {"name": "480p",  "width": 854,  "height": 480,  "bitrate": "1400k"},
        {"name": "360p",  "width": 640,  "height": 360,  "bitrate": "800k"},
    ]

    for q in qualities:
        quality_dir = f"{output_dir}/{q['name']}"
        os.makedirs(quality_dir, exist_ok=True)

        # Transcode and segment in one command
        subprocess.run([
            'ffmpeg', '-i', input_path,
            '-vf', f"scale={q['width']}:{q['height']}",
            '-b:v', q['bitrate'],
            '-maxrate', q['bitrate'],
            '-bufsize', str(int(q['bitrate'][:-1]) * 2) + 'k',
            '-c:v', 'libx264',
            '-preset', 'fast',
            '-c:a', 'aac',
            '-b:a', '128k',
            '-f', 'hls',
            '-hls_time', '2',
            '-hls_list_size', '0',
            '-hls_segment_filename', f"{quality_dir}/segment_%03d.ts",
            f"{quality_dir}/playlist.m3u8"
        ], check=True)

    # Create master playlist
    with open(f"{output_dir}/master.m3u8", 'w') as f:
        f.write("#EXTM3U\n")
        f.write("#EXT-X-VERSION:3\n\n")
        for q in qualities:
            bandwidth = int(q['bitrate'][:-1]) * 1000
            f.write(f"#EXT-X-STREAM-INF:BANDWIDTH={bandwidth},RESOLUTION={q['width']}x{q['height']}\n")
            f.write(f"{q['name']}/playlist.m3u8\n\n")

    # Cleanup
    os.remove(input_path)

    return jsonify({"video_id": video_id, "url": f"/videos/{video_id}/master.m3u8"})

# Serve video files
@app.route('/videos/<path:filename>')
def serve_video(filename):
    """Serve m3u8 playlists and .ts segments"""
    file_path = f"{VIDEOS_DIR}/{filename}"

    # Set CORS headers for browser playback
    response = send_file(file_path)
    response.headers['Access-Control-Allow-Origin'] = '*'

    # Set correct MIME types
    if filename.endswith('.m3u8'):
        response.headers['Content-Type'] = 'application/vnd.apple.mpegurl'
    elif filename.endswith('.ts'):
        response.headers['Content-Type'] = 'video/mp2t'

    return response

# HTML player page
@app.route('/watch/<video_id>')
def watch(video_id):
    """Simple HTML5 player page"""
    return f"""
    <!DOCTYPE html>
    <html>
    <head>
        <title>Video Player</title>
        <script src="https://cdn.jsdelivr.net/npm/hls.js@latest"></script>
    </head>
    <body>
        <video id="video" controls width="1280" height="720"></video>
        <div id="stats"></div>

        <script>
            const video = document.getElementById('video');
            const stats = document.getElementById('stats');
            const videoSrc = '/videos/{video_id}/master.m3u8';

            if (Hls.isSupported()) {{
                const hls = new Hls();
                hls.loadSource(videoSrc);
                hls.attachMedia(video);

                // Show current quality
                hls.on(Hls.Events.LEVEL_SWITCHED, function(event, data) {{
                    const level = hls.levels[data.level];
                    stats.innerHTML = `Playing: ${{level.width}}x${{level.height}} @ ${{Math.round(level.bitrate/1000)}} kbps`;
                }});
            }} else if (video.canPlayType('application/vnd.apple.mpegurl')) {{
                // Native HLS support (Safari)
                video.src = videoSrc;
            }}
        </script>
    </body>
    </html>
    """

if __name__ == '__main__':
    os.makedirs(VIDEOS_DIR, exist_ok=True)
    app.run(host='0.0.0.0', port=8080)
```

**That's a complete streaming server!** 200 lines.

### Usage

```bash
# Install dependencies
pip install flask
sudo apt install ffmpeg

# Run server
python streaming_server.py

# Upload video
curl -X POST -F "video=@input.mp4" http://localhost:8080/upload
# Returns: {"video_id": "abc-123-def", "url": "/videos/abc-123-def/master.m3u8"}

# Watch in browser
firefox http://localhost:8080/watch/abc-123-def
```

**What happens:**
1. User uploads `input.mp4`
2. Server transcodes to 4 qualities (takes ~1-2 minutes for 5-minute video)
3. Each quality is segmented into 2-second chunks
4. Master playlist is generated
5. Browser requests segments dynamically
6. HLS.js library handles adaptive bitrate switching

## What Each File Contains

Let's trace through **exactly** what's in these files:

### Segment File: `1080p/segment_000.ts`

```
MPEG-TS format (Transport Stream):

Byte 0-3:    0x47 0x40 0x00 0x10   ← Sync byte + header
Byte 4-187:  [TS Packet 0: PAT - Program Association Table]
             └─ Points to PMT

Byte 188-375: [TS Packet 1: PMT - Program Map Table]
              └─ PID 256: H.264 video
              └─ PID 257: AAC audio

Byte 376-563: [TS Packet 2: Video PES packet]
              ├─ PES header
              ├─ PTS: 0 (presentation timestamp)
              ├─ DTS: 0 (decode timestamp)
              └─ Payload: H.264 NAL units
                 ├─ NAL unit: SPS (Sequence Parameter Set)
                 ├─ NAL unit: PPS (Picture Parameter Set)
                 └─ NAL unit: IDR slice (I-frame, full image)

Byte 564-751: [TS Packet 3: Video continuation]
              └─ More NAL units from the I-frame

Byte 752-939: [TS Packet 4: Audio PES packet]
              ├─ PTS: 0
              └─ Payload: AAC frames

... (continues for 2 seconds of video)

Byte 700000-700187: [TS Packet N: Last video packet]
                     └─ NAL unit: P-frame (predicted frame)

Total size: ~1.2 MB for 2 seconds of 1080p video
```

**Key insight:** Each `.ts` file is a **mini MP4-like container** with:
- Its own metadata (PAT, PMT)
- Complete H.264 NAL units starting with I-frame
- Can be decoded independently
- MPEG-TS chosen because it's resilient to packet loss (UDP streaming)

### Playlist File: `1080p/playlist.m3u8`

```
Line 1:  #EXTM3U                    ← Magic signature
Line 2:  #EXT-X-VERSION:3           ← HLS version
Line 3:  #EXT-X-TARGETDURATION:2    ← Max segment duration (2 seconds)
Line 4:  #EXT-X-MEDIA-SEQUENCE:0    ← First segment number (for live streams)
Line 5:  #EXTINF:2.000000,          ← Next segment is 2 seconds
Line 6:  segment_000.ts             ← Segment URL (relative path)
Line 7:  #EXTINF:2.000000,
Line 8:  segment_001.ts
...
Line 301: #EXTINF:2.000000,
Line 302: segment_149.ts
Line 303: #EXT-X-ENDLIST            ← No more segments (VOD, not live)
```

**Just a text file!** The player parses this to know:
- Where segments are
- How long each one is
- Whether it's live or VOD

### Master Playlist: `master.m3u8`

```
Line 1:  #EXTM3U
Line 2:  #EXT-X-VERSION:3
Line 3:  #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
Line 4:  1080p/playlist.m3u8
Line 5:  #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
Line 6:  720p/playlist.m3u8
Line 7:  #EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=854x480
Line 8:  480p/playlist.m3u8
Line 9:  #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
Line 10: 360p/playlist.m3u8
```

**Index of available qualities.** The player reads this first to decide which quality to start with.

## Why This Scales

**Problem:** 1 million viewers watching the same video. How do you serve them?

**Wrong approach: Traditional streaming server**
```
Server RAM: 16 GB
CPU: 32 cores

Each connection:
- Server buffers video in memory
- Actively streams to client
- Uses CPU to manage connection

Maximum concurrent connections: ~10,000
Beyond that: Server crashes
```

**Right approach: HLS/DASH (static file serving)**
```
Server (nginx):
  - Just serve static files (m3u8 + .ts)
  - No per-client state
  - No buffering
  - No streaming logic
  - Can handle 100,000+ connections

CDN (Cloudflare, Akamai):
  - Cache segments worldwide
  - Viewers fetch from nearest edge server
  - Origin server barely touched
  - Scales to millions

Storage:
  videos/video123/
    360p/segment_000.ts  (200 KB)  ← Cached at 1000+ edge servers worldwide
    360p/segment_001.ts  (200 KB)  ← Client fetches from nearest server
    ...
```

**Each segment is requested independently:**
```
Viewer 1 watching segment 5 @ 1080p
Viewer 2 watching segment 50 @ 720p
Viewer 3 watching segment 5 @ 480p

All three can fetch from the same CDN cache:
- Segment 5 @ 1080p → Cached, instant delivery
- Segment 50 @ 720p → Cached, instant delivery
- Segment 5 @ 480p → Cached, instant delivery

No coordination needed!
```

**That's why YouTube can serve billions of views per day.**

## Live Streaming

So far we've done VOD (Video on Demand). What about **live streaming** like Twitch?

### The Difference

**VOD:** All segments pre-generated, playlist ends with `#EXT-X-ENDLIST`

**Live:** Segments generated in real-time, playlist updates continuously

### Live HLS Workflow

```
┌─────────────────────────────────────────────────────────┐
│ BROADCASTER (Streamer's PC)                             │
│ - OBS Studio captures webcam/game                       │
│ - Encodes to H.264                                      │
│ - Sends to server via RTMP                              │
└─────────────────────────────────────────────────────────┘
                            ↓ RTMP stream
┌─────────────────────────────────────────────────────────┐
│ INGEST SERVER (nginx-rtmp or custom)                    │
│ - Receives RTMP stream: rtmp://server/live/stream123    │
│ - Pipes to ffmpeg for HLS packaging                     │
└─────────────────────────────────────────────────────────┘
                            ↓ stdin pipe
┌─────────────────────────────────────────────────────────┐
│ TRANSCODER (ffmpeg running continuously)                │
│ ffmpeg -i rtmp://localhost/live/stream123 \             │
│   -c:v libx264 -preset ultrafast \                      │
│   -f hls -hls_time 2 -hls_list_size 5 \                 │
│   -hls_flags delete_segments \                          │
│   /videos/stream123/playlist.m3u8                       │
│                                                          │
│ Every 2 seconds:                                        │
│   - Create new segment_XXX.ts                           │
│   - Update playlist.m3u8                                │
│   - Delete old segments (keep last 5 = 10 sec buffer)   │
└─────────────────────────────────────────────────────────┘
                            ↓ writes files
┌─────────────────────────────────────────────────────────┐
│ STORAGE (constantly updating)                           │
│ /videos/stream123/                                      │
│   playlist.m3u8    ← Updated every 2 seconds            │
│   segment_100.ts   ← Current segment                    │
│   segment_099.ts   ← 2 seconds ago                      │
│   segment_098.ts   ← 4 seconds ago                      │
│   segment_097.ts   ← 6 seconds ago                      │
│   segment_096.ts   ← 8 seconds ago                      │
│   (older segments deleted)                              │
└─────────────────────────────────────────────────────────┘
                            ↓ HTTP requests
┌─────────────────────────────────────────────────────────┐
│ VIEWERS (refreshing playlist every 2 seconds)           │
│ Loop:                                                   │
│   1. GET playlist.m3u8                                  │
│   2. Parse: Last segment is segment_100.ts              │
│   3. GET segment_100.ts                                 │
│   4. Play it                                            │
│   5. Wait 2 seconds                                     │
│   6. GET playlist.m3u8 again (now has segment_101.ts)   │
│   7. GET segment_101.ts                                 │
│   8. Play it                                            │
│   9. Repeat forever                                     │
└─────────────────────────────────────────────────────────┘
```

### Live Playlist Example

```m3u8
# playlist.m3u8 (at time T=200 seconds)
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:2
#EXT-X-MEDIA-SEQUENCE:96  ← Segment numbers keep increasing

#EXTINF:2.000000,
segment_096.ts  ← 8 seconds ago (will be deleted soon)
#EXTINF:2.000000,
segment_097.ts  ← 6 seconds ago
#EXTINF:2.000000,
segment_098.ts  ← 4 seconds ago
#EXTINF:2.000000,
segment_099.ts  ← 2 seconds ago
#EXTINF:2.000000,
segment_100.ts  ← Current (being written now)

# NO #EXT-X-ENDLIST (live stream, more segments coming!)
```

**2 seconds later (T=202):**

```m3u8
# playlist.m3u8 (updated)
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:2
#EXT-X-MEDIA-SEQUENCE:97  ← Incremented

#EXTINF:2.000000,
segment_097.ts  ← Now oldest (segment_096.ts deleted)
#EXTINF:2.000000,
segment_098.ts
#EXTINF:2.000000,
segment_099.ts
#EXTINF:2.000000,
segment_100.ts
#EXTINF:2.000000,
segment_101.ts  ← NEW! Just created
```

**Latency:** 4-10 seconds (segment duration × buffer size)

### Setting Up Live Streaming

```bash
# Install nginx with RTMP module
sudo apt install nginx libnginx-mod-rtmp

# Configure nginx
# /etc/nginx/nginx.conf
rtmp {
    server {
        listen 1935;
        application live {
            live on;
            record off;

            # HLS packaging
            hls on;
            hls_path /var/www/html/hls;
            hls_fragment 2s;
            hls_playlist_length 10s;
        }
    }
}

http {
    server {
        listen 8080;

        location /hls {
            types {
                application/vnd.apple.mpegurl m3u8;
                video/mp2t ts;
            }
            root /var/www/html;
            add_header Cache-Control no-cache;
            add_header Access-Control-Allow-Origin *;
        }
    }
}

# Restart nginx
sudo systemctl restart nginx

# Stream with OBS Studio:
# Settings → Stream
# Service: Custom
# Server: rtmp://YOUR_SERVER_IP/live
# Stream Key: mystream

# Watch in browser:
# http://YOUR_SERVER_IP:8080/hls/mystream.m3u8
```

**That's it!** You've built a Twitch clone.

## The Complete Truth

After all the segments, manifests, transcoders, and adaptive algorithms—what's actually happening?

**Video streaming is just:**
1. **Split large file into small files** (segments)
2. **Create an index** (manifest/playlist)
3. **Serve with HTTP** (static file server)
4. **Client requests pieces** (next segment based on bandwidth)

```python
# The essence of video streaming:

# Server side:
for i in range(num_segments):
    segment = encode_2_seconds_of_video(i)
    write_file(f"segment_{i:03d}.ts", segment)

playlist = create_index_of_all_segments()
write_file("playlist.m3u8", playlist)

# Client side:
playlist = fetch("master.m3u8").parse()
quality = choose_quality_based_on_bandwidth()

for segment_url in playlist[quality]:
    segment_data = fetch(segment_url)
    decoded_frames = h264_decode(segment_data)
    display(decoded_frames)

    bandwidth = measure_download_speed()
    quality = adapt_quality(bandwidth)
```

**No magic. Just deterministic logic:**
- Transcode? Math (H.264 encoder)
- Segment? File splitting (every 2 seconds)
- Manifest? Text file generation
- Adaptive bitrate? Measure bandwidth, choose appropriate quality
- Playback? H.264 decoder (we already built one!)

**Every streaming service works this way:** YouTube, Netflix, Twitch, Disney+, Spotify.

They differ in:
- Scale (millions of videos, petabytes of storage)
- Optimization (better encoders, smarter ABR algorithms)
- Features (live DVR, 4K, HDR)

But the core? **Same as our 200-line Python server.**

## Why It Works

**Scalability:**
- Static files → Cache everywhere (CDN)
- No per-viewer state → Serve millions
- HTTP → Works through firewalls/NAT

**Adaptability:**
- Multiple qualities → Works on all networks
- Short segments → Quick adaptation (2-4 seconds to switch quality)
- Client-driven → No server coordination needed

**Simplicity:**
- M3U8 is plaintext → Easy to parse
- HTTP is universal → Works everywhere
- Segments are independent → Parallel downloads, no ordering requirements

**That's why it replaced RTSP, RTMP, and custom streaming protocols.**

## Next Steps

Want to go deeper?

**Improve quality:**
- Better encoding: VP9, AV1 (better compression than H.264)
- Per-title encoding: Optimize bitrate for each video
- HDR, 4K, 8K support

**Reduce latency:**
- Low-latency HLS (LL-HLS): Sub-second latency
- WebRTC: 100-300ms latency (but harder to scale)
- CMAF: Common Media Application Format (works with both HLS and DASH)

**Add features:**
- DRM: Encrypt segments (Widevine, FairPlay)
- Subtitles: WebVTT support
- Thumbnails: Sprite sheets for seeking preview
- Analytics: Track viewer behavior, buffer events

**Scale up:**
- Multi-bitrate transcoding: Use GPU encoders (NVENC)
- Origin-edge architecture: Separate ingest from delivery
- CDN integration: Cloudflare, Akamai, AWS CloudFront

**Optimize:**
- Just-in-time packaging: Generate segments on-demand
- Edge computing: Transcode closer to viewers
- Machine learning: Predict bandwidth, pre-fetch segments

But you already know the fundamentals. The rest is engineering.

## Summary

**Streaming demystified:**

```
Upload video
    ↓
Transcode to multiple qualities (ffmpeg)
    ↓
Segment each quality into 2-second chunks
    ↓
Generate playlist/manifest (m3u8 or mpd)
    ↓
Serve with HTTP (nginx or any static file server)
    ↓
Client requests segments
    ↓
Decode and play (the decoder we built in implementation.md)
    ↓
Measure bandwidth, adapt quality
    ↓
Repeat
```

**File structure:**
```
videos/video123/
  master.m3u8           ← Index of qualities
  1080p/
    playlist.m3u8       ← Index of segments
    segment_000.ts      ← 2 seconds of video (I-frame + P-frames)
    segment_001.ts      ← 2 seconds of video
    ...
  720p/
    playlist.m3u8
    segment_000.ts
    ...
```

**Client logic:**
```javascript
bandwidth = measure()
quality = choose_quality(bandwidth)
segment = fetch(f"{quality}/segment_{n}.ts")
play(decode(segment))
```

**That's all there is.**

You've now built:
1. Video decoder (from [implementation.md](implementation.md)) — a real,
   working MPEG-1 decoder verified against ffmpeg, in
   [`src/video/decoder/`](../../src/video/decoder/)
2. Video compression understanding (from [fundamentals.md](fundamentals.md))
3. Video streaming server (from this document)

**You understand YouTube.**

---

No magic. Just files, HTTP, and logic.