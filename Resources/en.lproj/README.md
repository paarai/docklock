# DockLock — Instructions

Keep the macOS Dock on the display you choose.

## Menu controls

- **Lock to**: choose a display. Main-display locking uses a system-level switch; secondary displays use edge clamping, which needs Accessibility permission.
- **Prevent Automatic Screen Lock**: keep the display awake without moving the pointer. Disable it or quit to release wake requests. Manual locking, lid-close sleep and organization security policies still apply.
- **Launch at Login**: start DockLock when you sign in.
- **语言 / Language**: choose Follow System, 简体中文 or English. Your choice is remembered and takes effect without restarting DockLock.

If automatic relocation fails, hold your real mouse pointer at the target display's Dock-side edge for 2 seconds, as prompted by the app. The main-display system switch is read only when Dock starts; a saved switch is not proof that the running Dock has loaded it.

The global shortcut **Control–Option–Command–D** opens the menu.

## Limitations

Secondary-display edge protection limits pointer access within 24 pixels of the Dock-side edge of other displays, except while dragging. Some Dock controls use undocumented macOS interfaces and may change with system updates. Keeping the display awake uses additional power and cannot unlock a locked computer.
