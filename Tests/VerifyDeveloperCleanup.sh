#!/bin/bash
# Build the real developer-cache engine and window against an isolated temporary home.
# This script never reads or deletes the user's real caches.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/docklock-developer-cleanup-tests.XXXXXX")"
printf 'developer-cleanup fixture\n' > "$WORK/fixture.marker"
printf 'Evidence directory (retained): %s\n' "$WORK"
APP="$WORK/DeveloperCleanupTests.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$APP/Contents/Resources/"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>DeveloperCleanupTests</string><key>CFBundleIdentifier</key><string>com.docklock.category-tests</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > "$APP/Contents/Info.plist"
swiftc -parse-as-library -module-name DockLockDeveloperCleanupTests -o "$APP/Contents/MacOS/DeveloperCleanupTests" \
  Sources/Localization.swift Sources/DockDesign.swift Sources/DiskCleanupPolicy.swift Sources/DiskCleanup.swift \
  Sources/DiskCleanupWindow.swift Sources/DeveloperCleanup.swift Sources/DeveloperCleanupWindow.swift \
  Tests/DeveloperCleanupTests.swift
"$APP/Contents/MacOS/DeveloperCleanupTests" "$@"
"$APP/Contents/MacOS/DeveloperCleanupTests" --english "$@"
