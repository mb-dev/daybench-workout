#!/usr/bin/env python3
"""
wall_header_strip.py — post-processing step for scripts/wall-review.sh
(tracker #35, item 8).

Reads manifest.txt (one "NN-section-id" per line, written by
WallCaptureCoordinator) from the given capture directory, takes the FIRST
tile of each section (`NN-section-id.png`, or `NN-section-id-part1.png`
for sections WallCaptureCoordinator split), crops its top 560pt-equivalent
band (scaled by the capture's actual pixel width vs. the 433pt capture
width WallCaptureCoordinator renders at), and stacks those crops into one
tall PNG — `header-strip.png` — in manifest order.

560px was picked empirically: tall enough to catch a pushed screen's nav
bar + custom left-aligned header + first content row (where a stray
centered `navigationTitle` or a missed dark-background leak shows up),
short enough that ~30 sections stack into one scrollable image instead of
another full contact sheet.

Usage: wall_header_strip.py <capture-dir>
"""
import sys
import os

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    print("Pillow not installed (pip3 install pillow) — skipping header strip.", file=sys.stderr)
    sys.exit(1)

CAPTURE_POINT_WIDTH = 433  # WallCaptureCoordinator.captureWidth
CROP_POINT_HEIGHT = 560
LABEL_BAND_HEIGHT = 20


def main():
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <capture-dir>", file=sys.stderr)
        sys.exit(2)

    capture_dir = sys.argv[1]
    manifest_path = os.path.join(capture_dir, "manifest.txt")
    if not os.path.isfile(manifest_path):
        print(f"no manifest.txt in {capture_dir}", file=sys.stderr)
        sys.exit(1)

    with open(manifest_path) as f:
        section_ids = [line.strip() for line in f if line.strip()]

    crops = []
    labels = []
    for section_id in section_ids:
        candidate = os.path.join(capture_dir, f"{section_id}.png")
        part1 = os.path.join(capture_dir, f"{section_id}-part1.png")
        path = candidate if os.path.isfile(candidate) else part1
        if not os.path.isfile(path):
            print(f"  (skip, no PNG found: {section_id})", file=sys.stderr)
            continue
        with Image.open(path) as img:
            scale = img.width / CAPTURE_POINT_WIDTH
            crop_height_px = int(CROP_POINT_HEIGHT * scale)
            crop = img.crop((0, 0, img.width, min(crop_height_px, img.height))).copy()
        crops.append(crop)
        labels.append(section_id)

    if not crops:
        print("no section PNGs found to build a header strip from", file=sys.stderr)
        sys.exit(1)

    width = max(c.width for c in crops)
    total_height = sum(c.height + LABEL_BAND_HEIGHT for c in crops)
    strip = Image.new("RGB", (width, total_height), (20, 21, 24))
    draw = ImageDraw.Draw(strip)

    y = 0
    for label, crop in zip(labels, crops):
        draw.rectangle([0, y, width, y + LABEL_BAND_HEIGHT], fill=(11, 12, 14))
        draw.text((6, y + 3), label, fill=(155, 160, 168))
        y += LABEL_BAND_HEIGHT
        strip.paste(crop, (0, y))
        y += crop.height

    out_path = os.path.join(capture_dir, "header-strip.png")
    strip.save(out_path)
    print(f"wrote {out_path} ({width}x{total_height}, {len(crops)} sections)")


if __name__ == "__main__":
    main()
