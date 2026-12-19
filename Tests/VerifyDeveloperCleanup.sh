#!/bin/bash
# Build the real developer-cache engine and window against an isolated temporary home.
# This script never reads or deletes the user's real caches.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/docklock-developer-cleanup-tests.XXXXXX")"
printf 'developer-cleanup fixture\n' > "$WORK/fixture.marker"
printf 'Evidence directory (retained): %s\n' "$WORK"
swiftc -parse-as-library -module-name DockLockDeveloperCleanupTests -o "$WORK/DeveloperCleanupTests" \
  Sources/Localization.swift Sources/DockDesign.swift Sources/DiskCleanupPolicy.swift Sources/DiskCleanup.swift \
  Sources/DiskCleanupWindow.swift Sources/DeveloperCleanup.swift Sources/DeveloperCleanupWindow.swift \
  Tests/DeveloperCleanupTests.swift
"$WORK/DeveloperCleanupTests"
