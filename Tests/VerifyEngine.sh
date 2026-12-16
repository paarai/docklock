#!/bin/bash
# 编译真实生产事件处理,不创建 tap、不投递事件、不调用真实光标隐藏。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/docklock-engine-tests.XXXXXX")
printf 'Evidence directory: %s\n' "$WORK"
cd "$ROOT"
swiftc -parse-as-library -module-name DockLockEngineTests \
  -o "$WORK/EngineTests" Sources/DockState.swift Sources/CursorVisibility.swift \
  Sources/Engines.swift Tests/EngineTests.swift
"$WORK/EngineTests"
