#!/usr/bin/env bash
# Build the App Store pictures from made-up data, at the sizes App Store
# Connect takes: the README scenes on one iPhone simulator, and the Watch
# screen during a workout on one Watch simulator.
#
#   SIM_UDID=<iPhone simulator> FOLDER=iphone-6.9 scripts/store-screenshots.sh
#   WATCH_SIM_UDID=<Watch simulator> scripts/store-screenshots.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STORE_DIR="$ROOT_DIR/store/screenshots"
WATCH_BUNDLE_ID="com.moshechen.workoutapp.WorkoutApp.watchkitapp"
WATCH_DERIVED_DATA="${WATCH_DERIVED_DATA:-/tmp/workout-watch-capture}"

# App Store Connect refuses pictures with an alpha channel.
flatten() {
  swift - "$1"/*.png <<'SWIFT'
import AppKit
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let image = NSBitmapImageRep(data: try! Data(contentsOf: url))!.cgImage!
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}
SWIFT
}

if [[ -n "${SIM_UDID:-}" ]]; then
  # No coach: it needs the person's own computer, which a new user does not have.
  OUTPUT_DIR="$STORE_DIR/${FOLDER:-iphone}" SCENES="today session complete progress program gym" \
    "$SCRIPT_DIR/readme-screenshots.sh"
  flatten "$STORE_DIR/${FOLDER:-iphone}"
fi

if [[ -n "${WATCH_SIM_UDID:-}" ]]; then
  mkdir -p "$STORE_DIR/watch"
  xcodebuild build -project "$ROOT_DIR/WorkoutApp/WorkoutApp.xcodeproj" -scheme WorkoutWatchApp \
    -configuration Debug -destination "id=$WATCH_SIM_UDID" -derivedDataPath "$WATCH_DERIVED_DATA" \
    COMPILER_INDEX_STORE_ENABLE=NO 2>&1 | tail -5
  xcrun simctl boot "$WATCH_SIM_UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$WATCH_SIM_UDID" -b
  xcrun simctl install "$WATCH_SIM_UDID" \
    "$WATCH_DERIVED_DATA/Build/Products/Debug-watchsimulator/WorkoutWatchApp.app"
  for _ in 1 2; do
    SIMCTL_CHILD_WATCH_CAPTURE=1 xcrun simctl launch --terminate-running-process \
      "$WATCH_SIM_UDID" "$WATCH_BUNDLE_ID" >/dev/null
    sleep 8
  done
  xcrun simctl io "$WATCH_SIM_UDID" screenshot "$STORE_DIR/watch/workout.png" >/dev/null
  flatten "$STORE_DIR/watch"
fi
