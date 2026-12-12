#!/bin/bash
# 验证最终 ZIP 本身:状态/校验和、解压后签名、公证票据、Gatekeeper。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
if [ "$#" -ne 1 ]; then echo "Usage: bash $0 /absolute/path/DockLock-version.zip" >&2; exit 2; fi
ARCHIVE="$1"
/usr/bin/python3 - "$ARCHIVE" <<'PY'
from pathlib import Path, PurePosixPath
import hashlib, json, sys, zipfile
archive = Path(sys.argv[1])
if not archive.is_absolute() or not archive.is_file():
    raise SystemExit('Expected absolute existing package path')
def require(condition, message):
    if not condition:
        raise SystemExit(message)
try:
    status = json.loads((archive.parent / 'release-status.json').read_text())
except (ValueError, OSError) as error:
    raise SystemExit('Cannot read release status: ' + str(error))
require(isinstance(status, dict), 'Release status must be an object')
require(status.get('stage') == 'complete', 'Release is not complete')
require(all(status.get(flag) is True for flag in ('signed', 'hardenedRuntime', 'notarized', 'stapled')),
        'Release signature/notarization flags must be true')
require(status.get('package') == archive.name, 'Package name differs from release status')
require(hashlib.sha256(archive.read_bytes()).hexdigest() == status.get('sha256'), 'Package SHA-256 differs')
with zipfile.ZipFile(archive) as z:
    names = z.namelist()
    require(len(names) == len(set(names)), 'Duplicate archive entries')
    require(all(not PurePosixPath(n).is_absolute() and '..' not in PurePosixPath(n).parts for n in names),
            'Unsafe archive path')
    require('DockLock.app/Contents/MacOS/DockLock' in names, 'Archive executable is missing')
print('PASS: final notarized package metadata, SHA-256 and safe archive paths')
PY
mkdir -p "$ROOT/build/verification"
WORK=$(mktemp -d "$ROOT/build/verification/package.XXXXXX")
ditto -x -k "$ARCHIVE" "$WORK"
APP="$WORK/DockLock.app"
plutil -lint "$APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"
echo "PASS: extracted final ZIP passes signature, notarization-ticket and Gatekeeper checks"
echo "Evidence app: $APP"
