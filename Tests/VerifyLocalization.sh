#!/bin/bash
# 独立测试 AppKit 菜单与双语资源；不启动或替换安装版。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/docklock-localization-tests.XXXXXX")
TEST_APP="$WORK/LocalizationTests.app"
printf 'Evidence directory: %s\n' "$WORK"
mkdir -p "$TEST_APP/Contents/MacOS" "$TEST_APP/Contents/Resources"
cp Info.plist "$TEST_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable LocalizationTests' "$TEST_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.docklock.localization-tests' "$TEST_APP/Contents/Info.plist"
cp -R Resources/en.lproj Resources/zh-Hans.lproj "$TEST_APP/Contents/Resources/"
plutil -lint Info.plist Resources/en.lproj/*.strings Resources/zh-Hans.lproj/*.strings
swiftc -parse-as-library -module-name DockLockLocalizationTests \
    -o "$TEST_APP/Contents/MacOS/LocalizationTests" \
    Sources/AppDelegate.swift Sources/DockState.swift Sources/Engines.swift \
    Sources/HIDEventPoster.swift Sources/KeepAwake.swift Sources/Localization.swift \
    Sources/CursorVisibility.swift Sources/DockMoveCoordinator.swift \
    Sources/DiskCleanup.swift Sources/DiskCleanupPolicy.swift Sources/DiskCleanupWindow.swift \
    Sources/DeveloperCleanup.swift Sources/DeveloperCleanupWindow.swift \
    Sources/DockDesign.swift Sources/DockControlWindow.swift Tests/DockControlWindowTests.swift \
    Tests/LocalizationTests.swift Tests/DiskCleanupWindowTests.swift
"$TEST_APP/Contents/MacOS/LocalizationTests"
