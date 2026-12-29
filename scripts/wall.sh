#!/bin/zsh
# Launch the Design Wall in the simulator — the canonical viewer.
# Usage: ./scripts/wall.sh          (from the repo root; iPhone, rebuilds + relaunches)
#        ./scripts/wall.sh --ipad   (iPad Pro 13" sim — verifies the wide, multi-column layout)
#        ./scripts/wall.sh --mac    (native Mac Catalyst app — no simulator, no Xcode)
set -e
LOCAL_SETTINGS_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$LOCAL_SETTINGS_DIR/local-settings.sh"
IPHONE_SIM="$(setting SIM_UDID)"
IPAD_SIM_NAME="iPad Pro 13-inch (M5)"

cd "$(dirname "$0")/../WorkoutApp"

if [[ "$1" == "--mac" ]]; then
  # Tracker #42: a double-clickable, resizable Mac .app — no simulator,
  # no Xcode. `SUPPORTS_MACCATALYST`/automatic signing are set on the
  # `DesignWall` target only (project.yml); the "-destination" here picks
  # the Catalyst variant of the same target this script otherwise builds
  # for a simulator. Automatic signing needs the owner's Mac registered
  # to their Apple ID in Xcode's Accounts settings — a one-time GUI step
  # a headless build can't do.
  echo "Building DesignWall for Mac Catalyst..."
  xcodebuild build -project WorkoutApp.xcodeproj -scheme DesignWall \
    -destination "platform=macOS,variant=Mac Catalyst" -derivedDataPath /tmp/designwall-mac -quiet
  APP=$(find /tmp/designwall-mac/Build/Products -maxdepth 3 -name "DesignWall.app" | head -1)
  if [[ -z "$APP" ]]; then
    echo "Build succeeded but DesignWall.app wasn't found under /tmp/designwall-mac/Build/Products." >&2
    exit 1
  fi
  DEST="$HOME/Desktop/DesignWall.app"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "DesignWall.app is on your Desktop and open — double-click it any time to relaunch, no Xcode/simulator needed."
  exit 0
fi

if [[ "$1" == "--ipad" ]]; then
  IPAD_SIM=$(xcrun simctl list devices available | grep "$IPAD_SIM_NAME" | grep -oE '[0-9A-F-]{36}' | head -1)
  if [[ -z "$IPAD_SIM" ]]; then
    echo "Could not find an '$IPAD_SIM_NAME' simulator — create one in Xcode's Devices window." >&2
    exit 1
  fi
  SIM="$IPAD_SIM"
  echo "Booting iPad sim ($IPAD_SIM_NAME, $SIM) to verify the wide, multi-column Wall layout..."
else
  SIM="$IPHONE_SIM"
fi

xcrun simctl boot "$SIM" 2>/dev/null || true
open -a Simulator --args -CurrentDeviceUDID "$SIM"
xcodebuild build -project WorkoutApp.xcodeproj -scheme DesignWall \
  -destination "id=$SIM" -derivedDataPath /tmp/designwall-sim -quiet
APP=$(find /tmp/designwall-sim/Build/Products -name "DesignWall.app" -maxdepth 3 | head -1)
xcrun simctl install "$SIM" "$APP"
xcrun simctl launch "$SIM" com.moshechen.workoutapp.DesignWall
echo "Wall is up."
