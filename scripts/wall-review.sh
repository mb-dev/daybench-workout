#!/usr/bin/env bash
#
# scripts/wall-review.sh — one command for the design-consistency review
# loop (tracker #35, item 8): build the DesignWall target, install it on
# the simulator, launch it with WALL_CAPTURE so it renders every screen
# headlessly to PNG, then post-process the raw per-section captures
# WallCaptureCoordinator writes into a dated output directory:
#
#   - the per-section PNGs (and any -partN tiles) it already writes,
#     each already capped at WallCaptureCoordinator's ~4000px tile height
#   - a HEADER STRIP: a single stacked PNG of just the top 560px of every
#     section PNG, in section order — the coordinator's own title-audit
#     technique for spotting nav-title/header-grammar drift across the
#     whole app without opening 30 separate files
#   - the existing contact-sheet.png, copied alongside for convenience
#
# Usage:
#   scripts/wall-review.sh [output-parent-dir]
#
# Defaults to /tmp/wall-review, writes into
# <output-parent-dir>/<yyyy-mm-dd-HHMMSS>/. Requires: xcodebuild, xcrun
# simctl, and Python 3 with Pillow (`pip3 install pillow`) for the header
# strip; if Pillow isn't available the script still builds/captures and
# just skips that one step with a warning.
#
# See docs/design-decisions.md's "Consistency checklist" section for what
# to look for once you have the output — chip system, header grammar,
# card treatment, ink tint, sheet grammar, round vocabulary, Dynamic Type.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../WorkoutApp" && pwd)"
LOCAL_SETTINGS_DIR="$SCRIPT_DIR"
source "$LOCAL_SETTINGS_DIR/local-settings.sh"
SIM_UDID="$(setting SIM_UDID)"
SIM_NAME="iPhone 17 Pro"
BUNDLE_ID="com.moshechen.workoutapp.DesignWall"
SCHEME="DesignWall"

OUT_PARENT="${1:-/tmp/wall-review}"
STAMP="$(date +%Y-%m-%d-%H%M%S)"
OUT_DIR="${OUT_PARENT}/${STAMP}"
mkdir -p "$OUT_DIR"

echo "==> Building ${SCHEME} for simulator"
cd "$PROJECT_DIR"
xcodebuild build \
  -project WorkoutApp.xcodeproj \
  -scheme "$SCHEME" \
  -destination "id=${SIM_UDID}" \
  -derivedDataPath /tmp/wall-review-dd \
  2>&1 | tail -20

APP_PATH="$(find /tmp/wall-review-dd/Build/Products -maxdepth 2 -name "DesignWall.app" | head -1)"
if [ -z "$APP_PATH" ]; then
  echo "!! Could not find built DesignWall.app under /tmp/wall-review-dd" >&2
  exit 1
fi

echo "==> Booting simulator (if needed)"
xcrun simctl bootstatus "$SIM_UDID" -b || xcrun simctl boot "$SIM_UDID" || true

echo "==> Installing $APP_PATH"
xcrun simctl install "$SIM_UDID" "$APP_PATH"

echo "==> Launching with WALL_CAPTURE=$OUT_DIR"
# `simctl launch` only forwards environment variables to the launched
# process when they're set in *this* shell's environment with a
# SIMCTL_CHILD_ prefix — trailing KEY=VALUE args on the simctl launch
# command line become argv, not env, and WallCaptureCoordinator reads
# ProcessInfo.environment, so that form silently never triggers capture.
SIMCTL_CHILD_WALL_CAPTURE="$OUT_DIR" xcrun simctl launch --console-pty "$SIM_UDID" "$BUNDLE_ID" || true

# WallCaptureCoordinator writes its files synchronously and calls exit(0)
# before simctl launch's console attach returns, but give slow first-boot
# simulators a moment to flush to disk.
for _ in $(seq 1 20); do
  [ -f "$OUT_DIR/manifest.txt" ] && break
  sleep 0.5
done

if [ ! -f "$OUT_DIR/manifest.txt" ]; then
  echo "!! No manifest.txt appeared in $OUT_DIR — capture may have failed. Check simulator logs." >&2
  exit 1
fi

echo "==> Captured sections:"
cat "$OUT_DIR/manifest.txt"

echo "==> Building header strip (top 560px of every section-01 tile)"
python3 "$SCRIPT_DIR/wall_header_strip.py" "$OUT_DIR" || \
  echo "!! Header strip skipped (see error above — likely missing Pillow: pip3 install pillow)"

echo ""
echo "Done. Output in: $OUT_DIR"
echo "  - per-section PNGs + manifest.txt"
echo "  - contact-sheet.png (one thumbnail per section)"
echo "  - header-strip.png (top-560px crop of every section, stacked)"
