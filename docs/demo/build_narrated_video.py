#!/usr/bin/env python3
"""
Build demo-narrated.mp4

Each of the 7 demo sections is:
  1. Terminal clip (2× slowed) with a PIL-rendered section banner baked in as an overlay image
  2. Dashboard card (4 s) with PIL-rendered INTENT / MEASURED strip at the bottom

Usage:
    source .demo/.venv/bin/activate
    python3 .demo/build_narrated_video.py
Output: .demo/e2e/artifacts/demo-narrated.mp4
"""
import subprocess, os, tempfile, shutil
from PIL import Image, ImageDraw, ImageFont

# ── Paths ──────────────────────────────────────────────────────────────────────
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
A    = os.path.join(ROOT, ".demo", "e2e", "artifacts")
SRC  = os.path.join(A, "demo-terminal.mp4")
OUT  = os.path.join(A, "demo-narrated.mp4")
TMP  = tempfile.mkdtemp(prefix="irdb_narrate_")
W, H = 1920, 1080

# ── Fonts ──────────────────────────────────────────────────────────────────────
# macOS system fonts guaranteed to exist
_FONT_PATHS = [
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/System/Library/Fonts/SFNS.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/Arial.ttf",
]
_MONO_PATHS = [
    "/System/Library/Fonts/SFNSMono.ttf",
    "/System/Library/Fonts/Courier New.ttf",
    "/System/Library/Fonts/Courier.dfont",
]

def _load_font(paths, size):
    for p in paths:
        try:
            return ImageFont.truetype(p, size)
        except Exception:
            pass
    return ImageFont.load_default()

# ── Cast timestamp → video timestamp ──────────────────────────────────────────
_scale = 25.5 / 71.0
def vt(t): return t * _scale

SECTIONS = {
    "banner":     (0,           vt(7.02)),
    "cluster":    (vt(7.02),    vt(12.48)),
    "helm":       (vt(12.48),   vt(18.36)),
    "extensions": (vt(18.36),   vt(25.84)),
    "bm25":       (vt(25.84),   vt(33.02)),
    "vector":     (vt(33.02),   vt(38.89)),
    "age":        (vt(38.89),   vt(49.18)),
    "python":     (vt(49.18),   vt(68.18)),
    "summary":    (vt(68.18),   25.5),
}

# ── PIL image builders ─────────────────────────────────────────────────────────

def _hex(c):
    """'#rrggbb' or 0xrrggbb → (r,g,b)"""
    if isinstance(c, int):
        return ((c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff)
    c = c.lstrip("#")
    return tuple(int(c[i:i+2], 16) for i in (0, 2, 4))

C_BLUE  = _hex(0x58a6ff)
C_GREEN = _hex(0x56d364)
C_DIM   = _hex(0x8b949e)
C_CYAN  = _hex(0x79c0ff)
C_BLACK = (0, 0, 0)
C_PANEL = (13, 17, 23)       # #0d1117

def make_banner(text, width=W, height=64):
    """Return a PIL Image: dark strip with cyan text for terminal section header."""
    img = Image.new("RGBA", (width, height), (0, 0, 0, 210))
    draw = ImageDraw.Draw(img)
    font = _load_font(_FONT_PATHS, 30)
    draw.text((24, 16), text, font=font, fill=C_BLUE)
    return img


def make_bottom_strip(intent, measured, width=W, height=190):
    """Return a PIL Image: dark strip with INTENT/MEASURED lines."""
    img = Image.new("RGBA", (width, height), (0, 0, 0, 215))
    draw = ImageDraw.Draw(img)
    label_font = _load_font(_FONT_PATHS, 26)
    value_font = _load_font(_FONT_PATHS, 34)
    draw.text((36, 18),  f"▸  INTENT    {intent}",   font=label_font, fill=C_CYAN)
    draw.text((36, 68),  f"▸  MEASURED  {measured}",  font=value_font, fill=C_GREEN)
    return img


def make_title_frame(line1, line2):
    """Return a PIL Image: black title card."""
    img = Image.new("RGB", (W, H), C_PANEL)
    draw = ImageDraw.Draw(img)
    f1 = _load_font(_FONT_PATHS, 72)
    f2 = _load_font(_MONO_PATHS, 32)
    # centre line 1
    bb = draw.textbbox((0, 0), line1, font=f1)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    draw.text(((W - tw) // 2, H // 2 - th - 20), line1, font=f1, fill=C_BLUE)
    # centre line 2
    bb2 = draw.textbbox((0, 0), line2, font=f2)
    tw2 = bb2[2] - bb2[0]
    draw.text(((W - tw2) // 2, H // 2 + 30), line2, font=f2, fill=C_DIM)
    return img

# ── ffmpeg helpers ─────────────────────────────────────────────────────────────

def ff(*args):
    cmd = ["ffmpeg", "-y"] + list(args)
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print("CMD:", " ".join(cmd[:12]))
        print(r.stderr[-2500:])
        raise RuntimeError("ffmpeg failed")

def duration_of(path):
    r = subprocess.run(
        ["ffprobe", "-v", "quiet", "-show_entries", "format=duration",
         "-of", "default=noprint_wrappers=1:nokey=1", path],
        capture_output=True, text=True)
    return float(r.stdout.strip() or "0")


def pad_vf():
    return (f"scale={W}:{H}:force_original_aspect_ratio=decrease,"
            f"pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black,setsar=1")


# ── Clip builders ──────────────────────────────────────────────────────────────

def terminal_clip(name, ss, end, banner_text, slow=2.0):
    """Slice + slow terminal video, then composite banner PNG via overlay filter."""
    out = f"{TMP}/{name}.mp4"
    dur = end - ss

    # Save banner as PNG
    banner = make_banner(banner_text)
    banner_path = f"{TMP}/{name}_banner.png"
    banner.save(banner_path)

    # ffmpeg: slow the terminal clip, overlay the banner at top-left
    ff(
        "-ss", f"{ss:.3f}", "-t", f"{dur:.3f}", "-i", SRC,
        "-i", banner_path,
        "-filter_complex",
        (f"[0:v]setpts={slow}*PTS,"
         f"scale={W}:{H}:force_original_aspect_ratio=decrease,"
         f"pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black,setsar=1[base];"
         f"[1:v]format=yuva420p[bnr];"
         f"[base][bnr]overlay=0:0[out]"),
        "-map", "[out]",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "22", "-r", "25", out
    )
    return out


def dashboard_card(name, img_path, intent, measured, duration=4.0):
    """Scale dashboard image, composite bottom annotation strip."""
    out = f"{TMP}/{name}.mp4"

    strip = make_bottom_strip(intent, measured)
    strip_path = f"{TMP}/{name}_strip.png"
    strip.save(strip_path)

    strip_h = strip.height

    ff(
        "-loop", "1", "-t", f"{duration:.1f}", "-i", img_path,
        "-loop", "1", "-t", f"{duration:.1f}", "-i", strip_path,
        "-filter_complex",
        (f"[0:v]scale={W}:{H}:force_original_aspect_ratio=decrease,"
         f"pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black,setsar=1[base];"
         f"[1:v]format=yuva420p[strip];"
         f"[base][strip]overlay=0:H-{strip_h}[out]"),
        "-map", "[out]",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-r", "25", out
    )
    return out


def title_card(name, line1, line2, duration=4.0):
    """Black title card from a PIL-rendered PNG."""
    out = f"{TMP}/{name}.mp4"
    frame = make_title_frame(line1, line2)
    frame_path = f"{TMP}/{name}_frame.png"
    frame.save(frame_path)

    ff(
        "-loop", "1", "-t", f"{duration:.1f}", "-i", frame_path,
        "-vf", f"scale={W}:{H},setsar=1",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-r", "25", out
    )
    return out


# ── Scene list ─────────────────────────────────────────────────────────────────

def build():
    clips = []

    clips.append(title_card("00-title",
        "IRDB — Sovereign Data Platform",
        "PostgreSQL 18 · pg_search · pgvector · Apache AGE · CloudNativePG"))

    clips.append(terminal_clip("01-banner",
        *SECTIONS["banner"],
        "IRDB Demo  ·  1 pod, 4 query modalities, 0 vendor lock-in"))

    # 1/7 — K8s cluster
    clips.append(terminal_clip("02-cluster",
        *SECTIONS["cluster"],
        "1/7  K8s cluster + CloudNativePG operator"))
    clips.append(dashboard_card("02d",
        f"{A}/g-k8s-cluster-state.png",
        "3-node kind cluster · 1 CNPG operator · declarative Cluster CRD",
        "3/3 nodes Ready · CNPG: Cluster in healthy state · 0 pod restarts"))

    # 2/7 — Helm release
    clips.append(terminal_clip("03-helm",
        *SECTIONS["helm"],
        "2/7  Helm release — one chart, one image"))
    clips.append(dashboard_card("03d",
        f"{A}/g-cloudnative-pg.png",
        "1 Helm chart → pg_search + pgvector + AGE in one PG 18 pod",
        "Replication lag 0 ms · backends up · 0 deadlocks · 0 lock waits"))

    # 3/7 — Extensions + data
    clips.append(terminal_clip("04-ext",
        *SECTIONS["extensions"],
        "3/7  Extensions + data — BM25 · HNSW · Cypher coexist in one PG 18 instance"))
    clips.append(dashboard_card("04d",
        f"{A}/03-extensions.png",
        "pgvector 0.8 · pg_search 0.22 · AGE 1.7 — one CREATE EXTENSION each",
        "DB 33 MB · HNSW 8 MB · BM25 4 MB · 2 000 articles · 5 629 entities · 9 634 edges"))

    # 4/7 — BM25
    clips.append(terminal_clip("05-bm25",
        *SECTIONS["bm25"],
        "4/7  BM25 full-text — Okapi BM25 scoring via ParadeDB pg_search"))
    clips.append(dashboard_card("05d",
        f"{A}/g-irdb-platform.png",
        "Elasticsearch-quality keyword search inside SQL · zero sync pipeline",
        "avg 3.6 ms · 319 queries served · faceted counts · cache hit 100 %"))

    # 5/7 — Vector ANN
    clips.append(terminal_clip("06-vec",
        *SECTIONS["vector"],
        "5/7  Vector ANN — HNSW cosine similarity (pgvector 0.8)"))
    clips.append(dashboard_card("06d",
        f"{A}/g-k8s-pod-postgres.png",
        "Pinecone/Qdrant-equivalent ANN inside SQL · same table, same backup",
        "avg 4.3 ms · 8 MB HNSW index · pod RSS 40 MB · recall > 95 %"))

    # 6/7 — AGE Cypher
    clips.append(terminal_clip("07-age",
        *SECTIONS["age"],
        "6/7  Apache AGE — openCypher graph traversal over the same rows"))
    clips.append(dashboard_card("07d",
        f"{A}/11-graph-viz.png",
        "Neo4j-equivalent Cypher inside SQL · 2-hop entity co-occurrence",
        "5 629 entities · 9 634 MENTIONS edges · graph pre-filter on ANN results"))

    # 7/7 — Python retrieval
    clips.append(terminal_clip("08-python",
        *SECTIONS["python"],
        "7/7  Python — 4 retrieval modes, latency benchmarked, charts generated"))
    clips.append(dashboard_card("08d-lat",
        f"{A}/09-latency-chart.png",
        "All 4 modes from 1 connection string — no extra infra, no ETL",
        "BM25 3.6 ms · Vector 4.3 ms · Hybrid 7.2 ms · Tri-modal adds graph pre-filter"))
    clips.append(dashboard_card("08e-ovl",
        f"{A}/10-overlap-chart.png",
        "BM25 and Vector retrieve DIFFERENT documents — that is the point",
        "Jaccard BM25 ↔ Vector ≈ 0.2 → Hybrid fusion lifts recall over either alone"))

    # Summary
    clips.append(terminal_clip("09-sum",
        *SECTIONS["summary"],
        "Everything you just saw runs in ONE PostgreSQL pod"))

    return clips


def concat(clips):
    list_file = f"{TMP}/concat.txt"
    with open(list_file, "w") as f:
        for c in clips: f.write(f"file '{c}'\n")
    ff("-f", "concat", "-safe", "0", "-i", list_file,
       "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "22", OUT)


if __name__ == "__main__":
    print(f"Building clips in {TMP} …")
    clips = build()
    total = sum(duration_of(c) for c in clips)
    print(f"  {len(clips)} clips · ~{total:.0f}s ({total/60:.1f} min)")
    print("Concatenating …")
    concat(clips)
    size = os.path.getsize(OUT)
    print(f"\nWrote {OUT}")
    print(f"  duration ≈ {total:.0f}s  ·  {size//1024//1024} MB")
    shutil.rmtree(TMP, ignore_errors=True)
