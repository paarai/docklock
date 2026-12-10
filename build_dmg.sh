#!/bin/bash
# Create a signed/notarized drag-to-Applications DMG from an already notarized app.
# Usage: NOTARY_KEYCHAIN_PROFILE=YourProfile ./build_dmg.sh /absolute/path/DockLock.app
# Optional second argument: --sign-only (clearly marked as not notarized).
set +x
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd -P)"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then echo "Usage: $0 /absolute/path/DockLock.app [--sign-only]" >&2; exit 2; fi
SOURCE="$1"
SIGN_ONLY=false
if [ "${2:-}" = --sign-only ]; then SIGN_ONLY=true; elif [ -n "${2:-}" ]; then echo "Unknown option" >&2; exit 2; fi
/usr/bin/python3 - "$SOURCE" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1])
if not p.is_absolute() or not p.is_dir() or p.name != 'DockLock.app' or p.resolve() != p:
    raise SystemExit('Expected a canonical absolute DockLock.app directory')
PY
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SOURCE/Contents/Info.plist")
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SOURCE/Contents/Info.plist")
if [ "$BUNDLE" != com.docklock.app ] || ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then echo "Unexpected bundle/version" >&2; exit 1; fi
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}')
if [ -z "$IDENTITY" ]; then echo "Developer ID Application identity is required" >&2; exit 1; fi
if ! $SIGN_ONLY && [ -z "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then echo "Set NOTARY_KEYCHAIN_PROFILE; never pass a password to this script" >&2; exit 1; fi
if ! $SIGN_ONLY; then
    if ! xcrun notarytool history --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --output-format json >/dev/null; then
        echo "无法读取或验证公证配置；请先使用相同的默认查找方式运行 notarytool history。" >&2
        echo "不要仅凭此错误认定密码过期，也不要强制改用 login 钥匙串。" >&2
        exit 1
    fi
fi
codesign --verify --deep --strict --verbose=2 "$SOURCE"
xcrun stapler validate "$SOURCE"
spctl --assess --type execute -vv "$SOURCE"

DIST="$ROOT/build/installers/release-$(date +%Y%m%d-%H%M%S)-$$"
STAGE="$DIST/staging"
mkdir -p "$STAGE"
printf '{"version":"%s","stage":"building","signed":false,"notarized":false,"stapled":false}\n' "$VERSION" > "$DIST/installer-status.json"
ditto "$SOURCE" "$STAGE/DockLock.app"
ln -s /Applications "$STAGE/Applications"
cp "$SOURCE/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
if xcrun --find SetFile >/dev/null 2>&1; then xcrun SetFile -a C "$STAGE"; fi
cat > "$STAGE/Install DockLock.txt" <<'TEXT'
DockLock — installation / 安装说明

1. Drag DockLock.app onto the Applications shortcut.
2. Open DockLock from Applications. Select your display from the menu bar.
3. Grant Accessibility access if prompted for secondary-display protection.
4. Use 语言 / Language in the menu to choose Follow System, English or 简体中文.

1. 将 DockLock.app 拖到 Applications（应用程序）快捷方式。
2. 从应用程序启动，在菜单栏选择目标显示器。
3. 副屏保护及自动挪屏需要辅助功能权限，按系统提示授权。
4. 在「语言 / Language」菜单选择跟随系统、简体中文或 English。

Keep awake can help long-running AI agents avoid idle display-sleep interruptions.
It does not unlock the computer or bypass manual locking, lid-close sleep or security policies.
保持唤醒可减少长时间 Agent 桌面操作被空闲息屏打断，但不能解锁电脑或绕过手动锁屏、合盖休眠及安全策略。

Website / 官网: https://docklock.greencat.cc/
English: https://docklock.greencat.cc/en/
Do not disable Gatekeeper to install. / 无需关闭系统安全功能。
TEXT
RAW="$DIST/DockLock-$VERSION-signed-pending.dmg"
hdiutil create -volname "DockLock $VERSION" -srcfolder "$STAGE" -format UDZO -imagekey zlib-level=9 -fs HFS+ "$RAW"
codesign --force --timestamp --sign "$IDENTITY" "$RAW"
codesign --verify --strict --verbose=2 "$RAW"
hdiutil verify "$RAW"
write_status() {
    /usr/bin/python3 - "$DIST/installer-status.json" "$VERSION" "$1" "$2" "$3" "$4" "$5" <<'PY'
from pathlib import Path
import hashlib,json,sys
out,version,package,stage,notarized,stapled,submission=sys.argv[1:]
data=dict(version=version,format='dmg',stage=stage,signed=True,notarized=notarized=='true',stapled=stapled=='true',package=Path(package).name,sha256=hashlib.sha256(Path(package).read_bytes()).hexdigest())
if submission:data['submissionId']=submission
Path(out).write_text(json.dumps(data,indent=2)+'\n')
PY
}
write_status "$RAW" signed-pending false false ""
if $SIGN_ONLY; then echo "Signed installer only; NOT notarized: $RAW"; exit 0; fi
RC=0
xcrun notarytool submit "$RAW" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait --output-format json > "$DIST/notarization-result.json" 2> "$DIST/notarization-stderr.log" || RC=$?
read -r STATUS ID < <(/usr/bin/python3 - "$DIST/notarization-result.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1])); print(d.get('status','Unknown'),d.get('id','none'))
except (ValueError,OSError,AttributeError):
    print('Unknown none')
PY
)
if [ "$RC" -ne 0 ] || [ "$STATUS" != Accepted ]; then
    write_status "$RAW" notarization-failed false false "$ID"
    echo "Notarization failed: $STATUS (exit $RC). Diagnostics: $DIST" >&2
    if [ "$ID" != none ]; then xcrun notarytool log "$ID" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" "$DIST/notarization-log.json" || true; fi
    exit 1
fi
xcrun notarytool log "$ID" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" "$DIST/notarization-log.json"
xcrun stapler staple "$RAW"
xcrun stapler validate "$RAW"
codesign --verify --strict --verbose=2 "$RAW"
spctl --assess --type open --context context:primary-signature -vv "$RAW"
FINAL="$DIST/DockLock-$VERSION.dmg"
cp -p "$RAW" "$FINAL"
xcrun stapler validate "$FINAL"
hdiutil verify "$FINAL"
write_status "$FINAL" complete true true "$ID"
echo "Final notarized macOS installer: $FINAL"
