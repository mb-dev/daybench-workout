#!/usr/bin/env bash
# Build the README pictures: production views over made-up history of the
# bundled starter program, the bundled sample gym and a made-up coach chat.
#
# Needs SIM_UDID (an iPhone simulator), from the environment or the local
# settings file. The pictures of Today, the session and the summary follow the
# day the script runs on: they show the program's latest lifting day.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$ROOT_DIR/WorkoutApp"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/docs/screenshots/readme}"
SCENES="${SCENES:-today session complete progress program gym coach welcome}"
LOCAL_SETTINGS_DIR="$SCRIPT_DIR"
source "$LOCAL_SETTINGS_DIR/local-settings.sh"
SIM_UDID="$(setting SIM_UDID)"
BUNDLE_ID="com.moshechen.workoutapp.DesignWall"
DERIVED_DATA="${DERIVED_DATA:-/tmp/workout-readme-capture}"

mkdir -p "$OUTPUT_DIR"

echo "==> Building README capture app"
cd "$PROJECT_DIR"
xcodebuild build \
  -project WorkoutApp.xcodeproj \
  -scheme DesignWall \
  -destination "id=$SIM_UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  COMPILER_INDEX_STORE_ENABLE=NO \
  2>&1 | tail -20

APP_PATH="$(find "$DERIVED_DATA/Build/Products" -maxdepth 3 -name 'DesignWall.app' | head -1)"
if [[ -z "$APP_PATH" ]]; then
  echo "DesignWall.app was not found under $DERIVED_DATA/Build/Products" >&2
  exit 1
fi

xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SIM_UDID" -b
xcrun simctl status_bar "$SIM_UDID" override \
  --time "9:41" \
  --batteryState charged \
  --batteryLevel 100 \
  --wifiBars 3 \
  --cellularBars 4

cleanup() {
  xcrun simctl status_bar "$SIM_UDID" clear >/dev/null 2>&1 || true
}
trap cleanup EXIT

capture() {
  SIMCTL_CHILD_README_CAPTURE_SCENE="$1" \
    xcrun simctl launch --terminate-running-process "$SIM_UDID" "$BUNDLE_ID" >/dev/null
}

for scene in $SCENES; do
  echo "==> Capturing $scene"
  # A fresh install for each picture: no state carries from one to the next.
  xcrun simctl uninstall "$SIM_UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl install "$SIM_UDID" "$APP_PATH"
  # The first launch after an install can still be settling when it is
  # photographed, so the picture is taken from a second one.
  capture "$scene"
  sleep 5
  capture "$scene"
  # Time for the history to be walked, stored and charted.
  sleep 15
  xcrun simctl io "$SIM_UDID" screenshot "$OUTPUT_DIR/$scene.png" >/dev/null
done

echo "Screenshots written to $OUTPUT_DIR"
