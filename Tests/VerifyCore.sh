#!/bin/bash
# 完整安全原生target:事件处理/资源/HID编码/取消事务;不启动App或投递输入。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
bash Tests/VerifyEngine.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/docklock-hid-tests.XXXXXX")
printf 'Evidence directory: %s\n' "$WORK"
swiftc -parse-as-library -module-name DockLockHIDTests -o "$WORK/HIDLifecycleTests" \
  Sources/DockState.swift Sources/HIDEventPoster.swift Sources/CursorVisibility.swift \
  Sources/DockMoveCoordinator.swift Tests/HIDLifecycleTests.swift
"$WORK/HIDLifecycleTests"
