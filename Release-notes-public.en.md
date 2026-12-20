## DockLock 1.3.4 — Cleaner, clearer cache categories

Rebuildable cache cleanup no longer leads with every cache path. The main table now shows two plain-language groups: **Everyday caches** (system/package caches, browser caches, Xcode DerivedData) and **Developer tool caches** (npm, uv, pip, Gradle, Homebrew and other package-manager/build-tool caches).

- Each row includes a category-wide checkbox and total size. Select a category to choose all its scanned cache roots; partial selections show a mixed state.
- Expand the disclosure triangle only when you want to inspect exact locations, kind, file count and size. You can select a category without expanding it.
- Opening the window, previewing, expanding or selecting never deletes anything. Deletion still requires the confirmation dialog, with Cancel as the default and an explicit irreversible-action checkbox.
- The allowlist, exclusions (Trash, Xcode Archives, DeviceSupport, simulator devices, Documents, Git history, Containers and personal app data) and per-root identity checks are unchanged. See the [disk cleanup guide](https://github.com/paarai/docklock/blob/main/docs/disk-cleanup.md).

---

## DockLock 1.3.3 — Developer cache cleanup

New **Developer caches (rebuildable)**: open it from the menu or Control Center, preview first, then explicitly confirm permanent deletion of package-manager caches, browser/system caches and Xcode DerivedData. Trash, Xcode Archives, DeviceSupport, simulator devices, Documents, Git history, Containers and personal app data stay excluded. Cancel is the default, an irreversible-action checkbox is required, and no scheduled task is installed. See the [disk cleanup guide](https://github.com/paarai/docklock/blob/main/docs/disk-cleanup.md).

---

## DockLock 1.2.1 — Apple Silicon

Keep your Dock on the display you choose, and help long-running desktop AI agents avoid idle display-sleep interruptions.

### New: bilingual native app

- Native menus, status messages, dialogs, and help now support **English and 简体中文**.
- Open **语言 / Language** and choose **Follow System**, **English**, or **简体中文**. Your choice is saved on your Mac and takes effect immediately, without restarting.

### Existing features

- Choose a display for the Dock; primary-display locking and secondary-display edge protection are managed automatically.
- Optional **Prevent Automatic Screen Lock** keeps the display awake without moving the pointer. The setting is remembered; disabling it or quitting releases the wake requests.
- Menu-bar controls include launch at login. The [English website](https://docklock.greencat.cc/en/) and [中文网页](https://docklock.greencat.cc/) retain light/dark themes with a locally saved preference.

### Download and install

1. Download and open **[DockLock-1.2.1.dmg](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.dmg)**.
2. Drag **DockLock.app** to **Applications**, then eject the disk image and launch the app.
3. Select your display from the menu bar. Grant Accessibility access if prompted for secondary-display protection or automatic Dock relocation.

A **[DockLock-1.2.1.zip](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.zip)** alternative is also available. Downloads are **Apple Silicon (arm64)** only. The compilation target is macOS 13.0; not every macOS version or hardware configuration has been tested.

The official app uses **Developer ID signing and Hardened Runtime**; the app and DMG are **Apple notarized with stapled tickets**. You do not need to disable Gatekeeper or other system security features.

### Permissions and limits

Keep-awake does not unlock the computer or bypass manual locking, lid-close sleep, or organization security policies. Agent tools still need their own permissions. Screen-saver and automatic-lock behavior can vary by macOS version; keeping the display on uses additional power.

This is direct distribution, not a Mac App Store release. Some Dock-control behavior relies on undocumented macOS interfaces; notarization is not a guarantee of long-term compatibility.

### Verify downloads

Use the release’s **[SHA256SUMS.txt](https://github.com/paarai/docklock/releases/latest/download/SHA256SUMS.txt)** to verify the DMG or ZIP. Checksums are published alongside the final release assets.
