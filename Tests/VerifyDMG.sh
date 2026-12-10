#!/bin/bash
# Verify a notarized DMG, its Applications shortcut, and its copied app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
if [ "$#" -ne 2 ]; then echo "Usage: bash $0 /absolute/path/DockLock.dmg /absolute/path/DockLock.app" >&2; exit 2; fi
DMG="$1"
SOURCE="$2"
/usr/bin/python3 - "$DMG" "$SOURCE" <<'PY'
from pathlib import Path
import hashlib,json,sys
image,app=map(Path,sys.argv[1:])
def require(condition,message):
    if not condition: raise SystemExit(message)
require(image.is_absolute() and image.is_file() and image.resolve()==image,'Invalid installer path')
require(app.is_absolute() and app.is_dir() and app.resolve()==app,'Invalid source app path')
state=json.loads((image.parent/'installer-status.json').read_text())
require(state['stage']=='complete' and state['signed'] and state['notarized'] and state['stapled'],'Installer is not a completed notarized release')
require(state['package']==image.name,'Installer filename differs from release state')
require(hashlib.sha256(image.read_bytes()).hexdigest()==state['sha256'],'Installer SHA-256 differs')
print('PASS: signed/notarized DMG status and SHA-256')
PY
codesign --verify --strict --verbose=2 "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature -vv "$DMG"
hdiutil verify "$DMG"
mkdir -p "$ROOT/build/verification"
WORK=$(mktemp -d "$ROOT/build/verification/dmg.XXXXXX")
MOUNT="$WORK/mount"
mkdir -p "$MOUNT"
ATTACHED=false
cleanup() {
    if $ATTACHED; then
        /usr/bin/python3 - "$MOUNT" "$WORK" <<'PY'
from pathlib import Path
import sys
mount,work=map(Path,sys.argv[1:])
if not (mount==work/'mount' and mount.is_absolute() and mount.resolve()==mount and work.resolve()==work):
    raise SystemExit('Refusing cleanup of an unverified mountpoint')
if 'build/verification/dmg.' not in str(work):
    raise SystemExit('Refusing cleanup outside the installer verification directory')
PY
        hdiutil detach "$MOUNT"
    fi
}
trap cleanup EXIT
hdiutil attach "$DMG" -readonly -nobrowse -mountpoint "$MOUNT" -plist > "$WORK/attachment.plist"
ATTACHED=true
/usr/bin/python3 - "$MOUNT" "$WORK/attachment.plist" <<'PY'
from pathlib import Path
import plistlib,sys
mount,report=map(Path,sys.argv[1:])
d=plistlib.loads(report.read_bytes())
if not any(e.get('mount-point')==str(mount) for e in d['system-entities']):
    raise SystemExit('Attachment does not belong to the expected mountpoint')
if not (mount/'DockLock.app').is_dir(): raise SystemExit('Installer app is missing')
if not ((mount/'Applications').is_symlink() and (mount/'Applications').readlink()==Path('/Applications')):
    raise SystemExit('Unexpected Applications shortcut')
if not (mount/'Install DockLock.txt').is_file(): raise SystemExit('Install instructions are missing')
print('PASS: read-only mounted installer contains app, Applications shortcut and bilingual instructions')
PY
cmp "$MOUNT/DockLock.app/Contents/MacOS/DockLock" "$SOURCE/Contents/MacOS/DockLock"
/usr/bin/python3 - "$SOURCE" "$MOUNT/DockLock.app" <<'PY'
from pathlib import Path
import hashlib,sys
def manifest(root):
    entries={}
    for p in root.rglob('*'):
        key=str(p.relative_to(root))
        if p.is_symlink(): entries[key]=('link',str(p.readlink()))
        elif p.is_file(): entries[key]=('file',hashlib.sha256(p.read_bytes()).hexdigest())
        elif p.is_dir(): entries[key]=('dir','')
    return entries
if manifest(Path(sys.argv[1]))!=manifest(Path(sys.argv[2])):
    raise SystemExit('Mounted app bundle content differs from notarized source')
print('PASS: entire mounted app bundle content matches source')
PY
codesign --verify --deep --strict --verbose=2 "$MOUNT/DockLock.app"
xcrun stapler validate "$MOUNT/DockLock.app"
spctl --assess --type execute -vv "$MOUNT/DockLock.app"
mkdir -p "$WORK/installed"
ditto "$MOUNT/DockLock.app" "$WORK/installed/DockLock.app"
codesign --verify --deep --strict --verbose=2 "$WORK/installed/DockLock.app"
xcrun stapler validate "$WORK/installed/DockLock.app"
spctl --assess --type execute -vv "$WORK/installed/DockLock.app"
echo "PASS: source binary unchanged; mounted and copied app pass signature, ticket and Gatekeeper"
echo "Evidence copy: $WORK/installed/DockLock.app"
cleanup
ATTACHED=false
