#!/bin/bash
# 构建 DockLock.app
# 签名:优先使用本机 Developer ID Application 证书(稳定身份);
# 找不到证书时退回 ad-hoc。正式分发须使用 build_dist.sh 完成公证。
set -euo pipefail
cd "$(dirname "$0")"

ROOT="$(pwd -P)"
APP="${DOCKLOCK_APP_OUTPUT:-$ROOT/DockLock.app}"
# 删除前验证绝对路径,只允许项目根目录或 build 下的 DockLock.app。
/usr/bin/python3 - "$ROOT" "$APP" <<'PY'
from pathlib import Path
import sys
root, app = map(Path, sys.argv[1:])
resolved = app.resolve()
if not app.is_absolute() or app != resolved or app.name != 'DockLock.app':
    raise SystemExit('拒绝非规范绝对路径或符号链接: ' + str(app))
if resolved != root / 'DockLock.app' and root / 'build' not in resolved.parents:
    raise SystemExit('拒绝项目构建目录之外的删除目标: ' + str(resolved))
print('Verified build replacement target:', resolved)
PY
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ARCH="${DOCKLOCK_ARCH:-$(uname -m)}"
case "$ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;; esac

swiftc -O -module-name DockLock -target "$ARCH-apple-macos13.0" \
    -o "$APP/Contents/MacOS/DockLock" \
    Sources/*.swift

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
for LANGUAGE in en zh-Hans; do
    cp -R "Resources/$LANGUAGE.lproj" "$APP/Contents/Resources/"
done
[ -f README.md ] && cp README.md "$APP/Contents/Resources/"

IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}')
if [ -n "${IDENTITY:-}" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "Signed with: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "Signed ad-hoc (无 Developer ID 证书)"
fi
codesign --verify --strict "$APP"
echo "Built: $APP"
