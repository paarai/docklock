> **v1.3.1 pre-release / 预发布版:** adds four risk levels and gated Downloads review. Stable v1.2.1 downloads remain unchanged; this is not a new stable release. [Pre-release notes](docs/prerelease-v1.3.1.md) · [Disk cleanup guide](docs/disk-cleanup.md).

# DockLock

[English](README.md) · [简体中文](README.zh-CN.md)

**Keep the macOS Dock on the display you choose. Keep your screen awake when your agents need it.**

DockLock is a lightweight menu-bar utility for multi-display workspaces and long-running, screen-driven AI agent tasks.

[Website](https://docklock.greencat.cc/en/) · [中文官网](https://docklock.greencat.cc/) · [Download DMG — v1.2.1](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.dmg) · [ZIP alternative](https://github.com/paarai/docklock/releases/latest/download/DockLock-1.2.1.zip)

## Features

- **Choose a display for your Dock.** Main-display locking and secondary-display edge protection are managed automatically.
- **Keep agent workflows moving.** Optional keep-awake mode helps reduce idle display-sleep interruptions during long-running desktop-agent tasks, without moving the pointer.
- **Stay in control.** Disable keep-awake or quit the app to release its wake requests; the setting is remembered for your next launch.
- **Lightweight menu-bar controls.** Select your display, toggle keep-awake, and optionally start at login.

## Install

1. Download and open **DockLock-1.2.1.dmg**.
2. Drag **DockLock.app** onto the **Applications** shortcut, then eject the disk image.
3. Open DockLock from Applications and select your display from the menu-bar menu.
4. Grant Accessibility access if prompted for secondary-display protection or automatic Dock relocation.

The native app supports **English and 简体中文** across menus, status messages, dialogs, and help. In **语言 / Language**, choose **Follow System**, **English**, or **简体中文**. Your choice is saved on your Mac and takes effect immediately, with no restart. The website and documentation are also bilingual.

The official app is Developer ID signed, uses Hardened Runtime, and is Apple notarized with a stapled ticket. The DMG has its own signing/notarization checks. You do **not** need to disable Gatekeeper.

Current release downloads are **Apple Silicon (arm64)** only. The compilation target is macOS 13.0; that does not mean every macOS 13+ version or hardware configuration has been tested.

## Use with AI agents

Enable keep-awake before a long-running screen-driven task to help keep the desktop available. Your agent still needs its own screen-capture, Accessibility, or other permissions; DockLock does not grant them.

Keep-awake does **not** unlock a computer or bypass manual locking, lid-close sleep, or organization security policies. Screen-saver and automatic-lock behavior can vary by macOS version. Turn it off when the task finishes, and lock the computer when it should no longer remain accessible.

## Light and dark website themes

The website follows your system preference initially. Use the theme switch to choose light or dark mode; your choice is stored locally in your browser. Both language versions share the same preference.

## Privacy and limitations

App preferences and Dock-related input processing stay on your Mac. The app does not implement ads, analytics, or telemetry. The website contains no third-party tracking scripts; downloads are served by GitHub under its own policies.

Secondary-display edge protection can affect pointer access near the Dock-side screen edge; clamping is disabled while dragging. Some Dock control behavior relies on undocumented macOS interfaces and can change with system updates.

This is a **direct-download Mac app, not a Mac App Store app**. Apple notarization is not App Store review or a guarantee of long-term compatibility. Keeping a display on uses additional power.

## Build from source

### v1.3.1 tiered disk cleanup (not in the stable v1.2.1 download)

**Disk Cleanup…** has four risk levels: routine logs, low-risk user/build/tool caches, individually approved Downloads installers/archives, and excluded high-risk data. Only files not modified or accessed for at least 30 days are candidates. The default scan includes levels 1–2 with nothing preselected. Level 3 requires preview opt-in, individual selection and a risk confirmation. Level 4 has no scanner or deletion action. Files are revalidated before moving to a recovery folder in Trash with a JSON manifest.

Documents, photos, Application Support, Docker/Colima volumes, simulator Devices, Xcode Archives/DeviceSupport, system folders, packages, links and keys are excluded. The app never permanently deletes files, empties Trash or requests administrator access. Moving to Trash does not free space until you manually empty it in Finder after review. Close apps/builds first; old files are not guaranteed unused. Automated tests use temporary fixtures only. Existing stable downloads remain unchanged; see the [cleanup and recovery guide](docs/disk-cleanup.md).

Install Xcode Command Line Tools, then run:

```bash
./build.sh
```

This builds for the host architecture and produces DockLock.app. A local Developer ID identity is preferred; without one, the build uses ad-hoc signing. Rebuilt apps do not inherit the official release's notarization.

To sign and notarize your own app, use your own certificate and a locally stored notarytool Keychain profile:

```bash
NOTARY_KEYCHAIN_PROFILE=YourNotaryProfile ./build_dist.sh
```

To package an already notarized app into a signed/notarized DMG:

```bash
NOTARY_KEYCHAIN_PROFILE=YourNotaryProfile ./build_dmg.sh /absolute/path/DockLock.app
```

Build outputs and audit logs go into separate local build directories. Never commit private keys, certificates, passwords, or notarization credentials.

## Website deployment

Static pages are in `site/` and are deployed using GitHub Actions / GitHub Pages. The Chinese page is at `/`, and English is at `/en/`. The custom domain is `docklock.greencat.cc`, with a DNS-only CNAME to `paarai.github.io` and a retained ownership-verification TXT record.

## Verify downloads

Use [SHA256SUMS.txt](https://github.com/paarai/docklock/releases/latest/download/SHA256SUMS.txt) from the release to verify the DMG or ZIP. Only use the official signed/notarized release assets.
