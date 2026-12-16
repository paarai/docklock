#!/bin/bash
# Compile the actual engine. Never launch DockLock or scan/move real user caches/Trash.
# Keep the mktemp directory as evidence; this script has no deletion/cleanup command.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/docklock-disk-tests.XXXXXX")"
# macOS /var can be a symlink; the engine deliberately refuses symlink ancestors.
WORK="$(cd "$WORK" && pwd -P)"
printf 'fixture-only\n' > "$WORK/fixture-only.marker"
printf 'Evidence directory (retained): %s\n' "$WORK"
swiftc -parse-as-library -module-name DockLockDiskTests -o "$WORK/DiskCleanupTests" \
    "$ROOT/Sources/DiskCleanupPolicy.swift" "$ROOT/Sources/DiskCleanup.swift" "$ROOT/Tests/DiskCleanupTests.swift"
"$WORK/DiskCleanupTests" --fixture-root "$WORK" | tee "$WORK/results.txt"
