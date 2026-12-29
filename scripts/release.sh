#!/bin/bash
# Headless TestFlight upload: archive -> export -> upload.
# Prereqs: an ASC API key in ~/.appstoreconnect/private_keys/, a distribution
# cert + App Store profiles, and a pre-authorized build keychain (password in
# ~/.appstoreconnect/build-keychain-pass). Team, key ids and signing names come
# from the local settings file (see local.xcconfig.example).
#
# Usage:
#   scripts/release.sh
#   scripts/release.sh --build-number 2386.23.40 --skip-xcodegen
set -euo pipefail
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPTS_DIR/../WorkoutApp"
LOCAL_SETTINGS_DIR="$SCRIPTS_DIR"
source "$SCRIPTS_DIR/local-settings.sh"

BUILD_NUMBER=""
SKIP_XCODEGEN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-number)
      [[ $# -ge 2 ]] || { echo "--build-number requires a value" >&2; exit 2; }
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --skip-xcodegen)
      SKIP_XCODEGEN=1
      shift
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$BUILD_NUMBER" ]]; then
  BUILD_NUMBER="$(python3 - <<'PY'
from datetime import datetime, timezone

now = datetime.now(timezone.utc)
epoch = datetime(2020, 1, 1, tzinfo=timezone.utc)
days_since_epoch = (now.date() - epoch.date()).days + 1
print(f"{days_since_epoch}.{now.hour}.{now.minute}")
PY
)"
fi

ARCHIVE=/tmp/WorkoutApp-release.xcarchive
EXPORT=/tmp/WorkoutApp-release-export
KEY_ID="$(setting ASC_KEY_ID)"
ISSUER_ID="$(setting ASC_ISSUER_ID)"
TEAM_ID="$(setting DEVELOPMENT_TEAM)"
KEYCHAIN="$HOME/Library/Keychains/$(setting SIGNING_KEYCHAIN)"
EXPORT_OPTIONS="$(mktemp /tmp/export-options.XXXXXX)"
trap 'rm -f "$EXPORT_OPTIONS"' EXIT
cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>Apple Distribution</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
    <key>uploadSymbols</key>
    <true/>
    <key>provisioningProfiles</key>
    <dict>
        <key>com.moshechen.workoutapp.WorkoutApp</key>
        <string>$(setting PROFILE_APP)</string>
        <key>com.moshechen.workoutapp.WorkoutApp.watchkitapp</key>
        <string>$(setting PROFILE_WATCH)</string>
        <key>com.moshechen.workoutapp.WorkoutApp.WorkoutWidgets</key>
        <string>$(setting PROFILE_WIDGETS)</string>
    </dict>
</dict>
</plist>
PLIST

echo "Preparing TestFlight build $BUILD_NUMBER..."
rm -rf "$ARCHIVE" "$EXPORT"
if [[ "$SKIP_XCODEGEN" -eq 0 ]]; then
  xcodegen generate
fi
# Unlock before archiving: the archive signs with an identity in this
# keychain, which is locked again after every restart.
security unlock-keychain -p "$(cat ~/.appstoreconnect/build-keychain-pass)" "$KEYCHAIN"
xcodebuild archive -project WorkoutApp.xcodeproj -scheme WorkoutApp \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  | tee /tmp/release-archive.log | grep -E "ARCHIVE (SUCCEEDED|FAILED)"
grep -q "ARCHIVE SUCCEEDED" /tmp/release-archive.log

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  OTHER_CODE_SIGN_FLAGS="--keychain $KEYCHAIN" | tee /tmp/release-export.log | grep -E "EXPORT (SUCCEEDED|FAILED)"
grep -q "EXPORT SUCCEEDED" /tmp/release-export.log

xcrun altool --upload-app -f "$EXPORT"/*.ipa -t ios \
  --apiKey "$KEY_ID" --apiIssuer "$ISSUER_ID" | tail -3
