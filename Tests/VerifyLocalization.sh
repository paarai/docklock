#!/bin/bash
# 独立测试 AppKit 菜单与双语资源；不启动或替换安装版。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
TEST_APP="$ROOT/build/localization-check/LocalizationTests.app"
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
    Tests/LocalizationTests.swift
"$TEST_APP/Contents/MacOS/LocalizationTests"
