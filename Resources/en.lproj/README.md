# DockLock — Instructions

Keep the macOS Dock on the display you choose.

## Menu controls

- **Lock to**: choose a display. Main-display locking uses a system-level switch; secondary displays use edge clamping, which needs Accessibility permission.
- **Prevent Automatic Screen Lock**: keep the display awake without moving the pointer. Disable it or quit to release wake requests. Manual locking, lid-close sleep and organization security policies still apply.
- **Disk Cleanup…**: scan old user cache files and logs, review the list, then explicitly confirm a move to Trash. Nothing is preselected.
- **Launch at Login**: start DockLock when you sign in.
- **语言 / Language**: choose Follow System, 简体中文 or English. Your choice is remembered and takes effect without restarting DockLock.

If automatic relocation fails, hold your real mouse pointer at the target display's Dock-side edge for 2 seconds, as prompted by the app. The main-display system switch is read only when Dock starts; a saved switch is not proof that the running Dock has loaded it.

The global shortcut **Control–Option–Command–D** opens the menu.

## Disk cleanup and recovery

Opening the window does not start a scan. Files must be ordinary, current-user-owned, and not modified or accessed for at least 30 days. Close related apps and builds first; old files are not guaranteed to be unused. Permission failures and scan limits are reported, not bypassed.

### Four risk levels

- **1 · Routine:** old ordinary logs in `~/Library/Logs`. Eligible for daily review, never automatically deleted.
- **2 · Low Risk:** `~/Library/Caches`, Xcode DerivedData, CoreSimulator Caches, selected `.cache` download/runtime caches, npm `_cacache`, and `Library/pnpm/store`. Rebuilding or downloading may be needed. The default scan includes levels 1–2; nothing is preselected.
- **3 · User Approval:** old installer/archive files directly in Downloads (`dmg`, `pkg`, `zip`, `tar`, `gz`, `tgz`, `7z`). You must opt in before scanning, individually select files, and confirm they have no unique data or have a backup. **Select Levels 1–2** never selects these files.
- **4 · Excluded:** Documents, photos, Application Support, Containers, Docker/Colima volumes, simulator Devices, Xcode Archives/DeviceSupport, keys/certificates, system data and existing Trash contents. No scan/delete action is provided. Use specialist tools and backups; accepting risk is not permission to bypass safety checks.

Downloads subdirectories, packages, symbolic links, hard links, locked files, database/key files and other users' files are excluded. Changing scope clears the preview. The scan follows a fixed allowlist, not arbitrary user-selected folders.

Check only files you want to move, then click **Move to Trash** and confirm. **Cancel** is the default. Files are rechecked before each move; changed or inaccessible files are skipped. Cancelling stops further work but does not undo completed moves.

Moved files are kept in a `DockLock-<batch>` recovery folder inside your Trash, with original home-relative paths and a JSON manifest. Use **Open Recovery Folder** to inspect them. To recover, quit related apps and manually restore the original paths from the manifest; check for conflicts rather than overwriting newly generated files. Parent folders are not deleted.

**Moving to Trash does not free disk space.** Only manually empty Trash in Finder after reviewing all its contents; this also permanently deletes other files in Trash. Listed file sizes are estimates, not guaranteed reclaimable space (APFS snapshots and compression may affect this). DockLock never empties Trash, uses administrator privileges, or requests Full Disk Access for cleanup.

## Limitations

Secondary-display edge protection limits pointer access within 24 pixels of the Dock-side edge of other displays, except while dragging. Some Dock controls use undocumented macOS interfaces and may change with system updates. Keeping the display awake uses additional power and cannot unlock a locked computer.
