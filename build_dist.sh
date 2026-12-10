#!/bin/bash
# 站外分发:Developer ID + Hardened Runtime + Apple 公证,不是 Mac App Store 提审。
# 推荐:NOTARY_KEYCHAIN_PROFILE=DockLockNotary ./build_dist.sh
# 其他凭据:NOTARY_KEY_PATH/NOTARY_KEY_ID/NOTARY_ISSUER。
# 不接受明文密码参数;Apple ID 凭据请先安全保存到 notarytool 钥匙串配置。
# 无凭据仅准备签名包:./build_dist.sh --sign-only (明确标为未公证)。
set +x # 不跟踪公证参数
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd -P)"
SIGN_ONLY=false
case "${1:-}" in
    "") ;;
    --sign-only) SIGN_ONLY=true ;;
    *) echo "Usage: $0 [--sign-only]" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then echo "Too many arguments" >&2; exit 2; fi

IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}')
if [ -z "$IDENTITY" ]; then
    echo "未找到 Developer ID Application 证书,不能生成正式签名包。" >&2
    exit 1
fi
NOTARY_ARGS=()
if ! $SIGN_ONLY; then
    if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
        NOTARY_ARGS=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
    elif [ -n "${NOTARY_KEY_PATH:-}" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER:-}" ]; then
        NOTARY_ARGS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
    else
        echo "缺少 Apple 公证凭据。推荐设置 NOTARY_KEYCHAIN_PROFILE 为已有钥匙串配置名。" >&2
        echo "也可使用 --sign-only 生成明确标注未公证的签名包。" >&2
        exit 1
    fi
fi

# 在构建前验证当前凭据读取方式；不要擅自指定 login 钥匙串，
# 默认查找与 --keychain 指定文件可能属于不同的存储域。
if ! $SIGN_ONLY; then
    if ! xcrun notarytool history "${NOTARY_ARGS[@]}" --output-format json >/dev/null; then
        echo "无法读取或验证公证凭据，尚未开始构建。请先用相同参数运行 notarytool history。" >&2
        echo "这不代表密码已过期；检查配置名、用户和保存时的钥匙串选项，不要反复重存。" >&2
        exit 1
    fi
fi

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Info.plist")
if ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "Invalid release version: expected numeric dotted version" >&2; exit 1
fi
# 每次独立目录,失败的新构建不能继承旧 ZIP 或旧“已公证”状态。
DIST="$ROOT/build/dist/release-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$DIST"
WORK=$(mktemp -d "$DIST/.work.XXXXXX")
printf '{"version":"%s","stage":"building","signed":false,"hardenedRuntime":false,"notarized":false,"stapled":false}\n' "$VERSION" > "$DIST/release-status.json"
APP="$DIST/DockLock.app"
DOCKLOCK_APP_OUTPUT="$APP" ./build.sh
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
SIGNED_ZIP="$DIST/DockLock-$VERSION-signed-unnotarized.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$SIGNED_ZIP"
echo "Signed with Developer ID + Hardened Runtime: $APP"
write_status() {
    /usr/bin/python3 - "$DIST/release-status.json" "$VERSION" "$1" "$2" "$3" "$4" "$5" <<'PY'
import hashlib, json, sys
from pathlib import Path
status_path, version, package, stage, notarized, stapled, submission_id = sys.argv[1:]
data = dict(version=version, stage=stage, signed=True, hardenedRuntime=True,
            notarized=notarized == 'true', stapled=stapled == 'true',
            package=Path(package).name, sha256=hashlib.sha256(Path(package).read_bytes()).hexdigest())
if submission_id:
    data['submissionId'] = submission_id
Path(status_path).write_text(json.dumps(data, indent=2) + '\n')
PY
}

if $SIGN_ONLY; then
    write_status "$SIGNED_ZIP" signed-unnotarized false false ""
    echo "已签名,未公证。尚不是完成 Gatekeeper 验证的正式分发包: $SIGNED_ZIP"
    exit 0
fi

RESULT="$WORK/notarization-result.json"
SUBMIT_CODE=0
xcrun notarytool submit "$SIGNED_ZIP" "${NOTARY_ARGS[@]}" --wait --output-format json \
    > "$RESULT" 2> "$DIST/notarization-stderr-$VERSION.log" || SUBMIT_CODE=$?
cp "$RESULT" "$DIST/notarization-result-$VERSION.json"
STATUS=$(/usr/bin/python3 - "$RESULT" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1])).get('status', 'Unknown'))
except (ValueError, OSError, AttributeError):
    print('Unknown')
PY
)
ID=$(/usr/bin/python3 - "$RESULT" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1])).get('id', ''))
except (ValueError, OSError, AttributeError):
    print('')
PY
)
if [ "$SUBMIT_CODE" -ne 0 ] || [ "$STATUS" != Accepted ]; then
    printf '{"version":"%s","stage":"notarization-failed","signed":true,"hardenedRuntime":true,"notarized":false,"stapled":false}\n' "$VERSION" > "$DIST/release-status.json"
    echo "Apple 公证未通过: $STATUS; exit=$SUBMIT_CODE; submission=$ID" >&2
    echo "诊断已保存到: $DIST" >&2
    if [ -n "$ID" ]; then
        xcrun notarytool log "$ID" "${NOTARY_ARGS[@]}" "$DIST/notarization-log-$VERSION.json" || true
    fi
    exit 1
fi
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
spctl --assess --type execute -vv "$APP"
FINAL_ZIP="$DIST/DockLock-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$FINAL_ZIP"
write_status "$FINAL_ZIP" complete true true "$ID"
echo "正式站外分发包已完成签名、公证、装订和 Gatekeeper 检查: $FINAL_ZIP"
# 保留原始签名包和公证结果用于审计,未公证 ZIP 不应对外发布。
