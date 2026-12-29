#!/usr/bin/env python3
"""
deploy.py — push WorkoutApp locally and to TestFlight with one build number.

Once a device has been connected via USB at least once (Xcode > Window >
Devices and Simulators > check "Connect via network"), `devicectl` can find
and install to it over WiFi with no cable — that's what this script uses.

The watchOS companion app is embedded in the iOS app bundle. Each local deploy
uses a newer build number for both apps, then direct-installs the Watch app when
CoreDevice can reach the watch. If the watch is offline, the phone deployment
still succeeds and reports that the Watch update is pending. Use
--install-watch to require the direct install or --skip-watch-install to rely
only on the iPhone's companion transfer.

Usage:
  python3 scripts/deploy.py                         # local phone/watch deploy + TestFlight upload
  python3 scripts/deploy.py --no-launch              # don't launch after local install
  python3 scripts/deploy.py --skip-testflight        # local phone/watch deploy only
  python3 scripts/deploy.py --testflight-only        # archive and upload only
  python3 scripts/deploy.py --install-watch          # require direct Watch install
  python3 scripts/deploy.py --skip-watch-install     # never direct-install Watch app
  python3 scripts/deploy.py --watch-device <id>      # target a different watch
  python3 scripts/deploy.py --build-number <version> # override generated local build number
  python3 scripts/deploy.py --debug                  # Debug configuration
  python3 scripts/deploy.py --with-dsym              # keep dSYM generation
  python3 scripts/deploy.py --timing-summary         # print xcodebuild timing summary
  python3 scripts/deploy.py --skip-xcodegen          # reuse existing Xcode project
  python3 scripts/deploy.py --device <udid>          # target a different phone
"""

import argparse
from datetime import datetime, timezone
import json
import os
import subprocess
import sys
import tempfile

from local_settings import require, setting

# The target phone and watch are PHONE_UDID and WATCH_ID in the local settings
# file (see local.xcconfig.example).
BUNDLE_ID = "com.moshechen.workoutapp.WorkoutApp"
PROJECT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "WorkoutApp")
RELEASE_SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "release.sh")


def run(cmd, **kwargs):
    print(f"$ {' '.join(cmd)}")
    return subprocess.run(cmd, cwd=PROJECT_DIR, **kwargs)


def local_build_number(now=None):
    """Return a monotonically increasing, CFBundleVersion-safe local version."""
    now = now or datetime.now(timezone.utc)
    epoch = datetime(2020, 1, 1, tzinfo=timezone.utc)
    days_since_epoch = (now.date() - epoch.date()).days + 1
    return f"{days_since_epoch}.{now.hour}.{now.minute}"


def device_is_connected(identifier):
    """Read CoreDevice's supported JSON output instead of parsing its table."""
    with tempfile.TemporaryDirectory() as temporary_directory:
        output_path = os.path.join(temporary_directory, "devices.json")
        result = subprocess.run(
            [
                "xcrun", "devicectl", "list", "devices",
                "--quiet", "--timeout", "5", "--json-output", output_path,
            ],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            return False

        try:
            with open(output_path, encoding="utf-8") as handle:
                devices = json.load(handle)["result"]["devices"]
        except (OSError, KeyError, TypeError, json.JSONDecodeError):
            return False

    for device in devices:
        udid = device.get("hardwareProperties", {}).get("udid")
        if identifier not in (device.get("identifier"), udid):
            continue
        return device.get("connectionProperties", {}).get("tunnelState") == "connected"
    return False


def deploy_locally(args, config, scheme, derived_data, build_number):
    print(f"\nBuilding {scheme} ({config}, build {build_number}) for device {args.device}...")
    build_command = [
        "xcodebuild",
        "-project", "WorkoutApp.xcodeproj",
        "-scheme", scheme,
        "-configuration", config,
        "-destination", f"id={args.device}",
        "-derivedDataPath", derived_data,
        "-allowProvisioningUpdates",
        "ONLY_ACTIVE_ARCH=YES",
        "COMPILER_INDEX_STORE_ENABLE=NO",
        f"CURRENT_PROJECT_VERSION={build_number}",
        f"DEVELOPMENT_TEAM={require('DEVELOPMENT_TEAM')}",
        "build",
    ]
    if not args.with_dsym:
        build_command.insert(-1, "DEBUG_INFORMATION_FORMAT=dwarf")
    if args.timing_summary:
        build_command.insert(1, "-showBuildTimingSummary")
    build = run(build_command)
    if build.returncode != 0:
        print("Local build failed — see output above.")
        return build.returncode or 1

    app_path = f"{derived_data}/Build/Products/{config}-iphoneos/WorkoutApp.app"
    if not os.path.isdir(app_path):
        print(f"Local build succeeded but app bundle not found at {app_path}")
        return 1
    embedded_watch_app_path = os.path.join(app_path, "Watch", "WorkoutWatchApp.app")
    if not os.path.isdir(embedded_watch_app_path):
        print("Refusing to install an iPhone bundle without its Watch companion at "
              f"{embedded_watch_app_path}")
        return 1

    print(f"\nInstalling on {args.device}...")
    install = subprocess.run([
        "xcrun", "devicectl", "device", "install", "app",
        "--device", args.device,
        app_path,
    ])
    if install.returncode != 0:
        print("Local install failed — see output above (often means the device is locked or unreachable).")
        return install.returncode or 1

    watch_app_path = f"{derived_data}/Build/Products/{config}-watchos/WorkoutWatchApp.app"
    watch_is_connected = device_is_connected(args.watch_device)
    should_install_watch = args.install_watch or (watch_is_connected and not args.skip_watch_install)

    if should_install_watch:
        if not os.path.isdir(watch_app_path):
            print(f"Build succeeded but watch app bundle not found at {watch_app_path}")
            return 1

        print(f"\nInstalling watch app build {build_number} on {args.watch_device}...")
        watch_install = subprocess.run([
            "xcrun", "devicectl", "device", "install", "app",
            "--device", args.watch_device,
            "--timeout", "120",
            watch_app_path,
        ])
        if watch_install.returncode != 0:
            print("\nWatch install failed.")
            print("Check that Apple Watch Developer Mode is enabled, the watch is unlocked/on-wrist or on charger,")
            print("Bluetooth and Wi-Fi are enabled, and the paired iPhone is connected to this Mac.")
            if args.install_watch:
                return watch_install.returncode or 1
            print("Phone deployment will continue; re-run with --install-watch to make this failure blocking.")
    elif args.skip_watch_install:
        print("\nSkipping direct Watch install (--skip-watch-install).")
    else:
        print("\nWatch is currently unreachable; direct install skipped. The newer companion build remains embedded")
        print("in the iPhone app, but run this command again when the watch is connected to guarantee its update.")

    if args.no_launch:
        print("\nInstalled locally. Skipping launch (--no-launch).")
        return 0

    print("\nLaunching...")
    launch = subprocess.run([
        "xcrun", "devicectl", "device", "process", "launch",
        "--device", args.device,
        BUNDLE_ID,
    ])
    if launch.returncode != 0:
        print("\nInstalled, but launch failed — this is almost always just a locked screen.")
        print("Unlock the phone and either open the app by hand, or re-run with --no-launch omitted.")
    else:
        print("\nLocal deployment installed and launched.")

    print("\nWatch app: normal deploys direct-install it whenever CoreDevice reports the watch connected.")
    print("Use --install-watch to require that step and surface its concrete installation error.")
    return 0


def upload_testflight(build_number):
    print(f"\nUploading build {build_number} to TestFlight...")
    result = subprocess.run([
        "bash", RELEASE_SCRIPT,
        "--build-number", build_number,
        "--skip-xcodegen",
    ])
    if result.returncode == 0:
        print(f"\nTestFlight upload accepted for build {build_number}.")
    else:
        print("\nTestFlight upload failed — see archive, export, or altool output above.")
    return result.returncode


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    config_group = parser.add_mutually_exclusive_group()
    config_group.add_argument("--release", action="store_true", help="Build Release (default)")
    config_group.add_argument("--debug", action="store_true", help="Build Debug instead of Release")
    parser.add_argument("--no-launch", action="store_true", help="Install but don't launch")
    delivery_group = parser.add_mutually_exclusive_group()
    delivery_group.add_argument(
        "--skip-testflight",
        action="store_true",
        help="Deploy locally without uploading to TestFlight",
    )
    delivery_group.add_argument(
        "--testflight-only",
        action="store_true",
        help="Upload to TestFlight without attempting a local deploy",
    )
    watch_install_group = parser.add_mutually_exclusive_group()
    watch_install_group.add_argument(
        "--install-watch",
        action="store_true",
        help="Require a direct Watch install and fail if it cannot complete",
    )
    watch_install_group.add_argument(
        "--skip-watch-install",
        action="store_true",
        help="Never direct-install the Watch app",
    )
    parser.add_argument("--timing-summary", action="store_true", help="Pass -showBuildTimingSummary to xcodebuild")
    parser.add_argument("--with-dsym", action="store_true", help="Generate dSYMs for the local deploy build")
    parser.add_argument("--skip-xcodegen", action="store_true", help="Reuse WorkoutApp.xcodeproj without regenerating")
    parser.add_argument("--device", default=setting("PHONE_UDID"), help="Target device UDID")
    parser.add_argument("--watch-device", default=setting("WATCH_ID"), help="Target Apple Watch identifier")
    parser.add_argument("--build-number", help="Override the generated CFBundleVersion for this deploy")
    args = parser.parse_args()
    if not args.testflight_only:
        args.device = args.device or require("PHONE_UDID")
        if not args.skip_watch_install:
            args.watch_device = args.watch_device or require("WATCH_ID")

    config = "Debug" if args.debug else "Release"
    scheme = "WorkoutApp"
    derived_data = f"/tmp/workout-device-build-{config.lower()}"
    build_number = args.build_number or local_build_number()

    if args.skip_xcodegen:
        print("Reusing existing Xcode project (--skip-xcodegen).")
    else:
        print("Regenerating Xcode project from project.yml...")
        if run(["xcodegen", "generate"]).returncode != 0:
            sys.exit("xcodegen failed.")

    local_status = 0
    if args.testflight_only:
        print("Skipping local deployment (--testflight-only).")
    else:
        local_status = deploy_locally(args, config, scheme, derived_data, build_number)

    testflight_status = 0
    if args.skip_testflight:
        print("\nSkipping TestFlight upload (--skip-testflight).")
    else:
        testflight_status = upload_testflight(build_number)

    print("\nDelivery summary:")
    if not args.testflight_only:
        print(f"  Local: {'succeeded' if local_status == 0 else 'failed'}")
    if not args.skip_testflight:
        print(f"  TestFlight: {'uploaded' if testflight_status == 0 else 'failed'}")

    if local_status != 0 or testflight_status != 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
