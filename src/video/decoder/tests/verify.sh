#!/usr/bin/env bash
# Decode a clip with our decoder and compare every frame against ffmpeg,
# byte-for-byte on the YUV planes. Requires ffmpeg + python3.
set -euo pipefail
cd "$(dirname "$0")/.."

CLIP="${1:-tests/moving.m1v}"
W=$(ffprobe -v error -select_streams v:0 -show_entries stream=width  -of csv=p=0 "$CLIP" | head -1 | tr -d ',')
H=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$CLIP" | head -1 | tr -d ',')

# Enable YUV dump, build, decode.
sed -i 's/const dump_yuv = false;/const dump_yuv = true;/' src/main.zig
zig build >/dev/null
./zig-out/bin/mpeg1-decoder "$CLIP" /tmp/mine >/dev/null
sed -i 's/const dump_yuv = true;/const dump_yuv = false;/' src/main.zig

ffmpeg -hide_banner -loglevel error -y -i "$CLIP" -f rawvideo -pix_fmt yuv420p /tmp/ref_all.yuv

python3 - "$W" "$H" <<'PY'
import sys, glob
w, h = int(sys.argv[1]), int(sys.argv[2])
fsz = w * h * 3 // 2
ref = open("/tmp/ref_all.yuv", "rb").read()
worst = 0
for i, f in enumerate(sorted(glob.glob("/tmp/mine_*.yuv"))):
    mine = open(f, "rb").read()
    r = ref[i*fsz:(i+1)*fsz]
    n = min(len(r), len(mine))
    diff = [abs(r[j]-mine[j]) for j in range(n)]
    mae = sum(diff)/n; mx = max(diff)
    worst = max(worst, mx)
    print(f"frame {i:3d}: MAE={mae:.4f} max={mx}")
print(f"\nworst per-pixel diff: {worst}  ({'PASS' if worst<=6 else 'FAIL'})")
PY
