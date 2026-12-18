import AppKit

enum DockControlWindowTests {
    static func run() {
        let screens = [
            ScreenInfo(id: 101, name: "Built-in", nsFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), cgBounds: .zero, isMain: true),
            ScreenInfo(id: 102, name: "Studio Display", nsFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), cgBounds: .zero, isMain: false)
        ]
        var state = DockControlSnapshot(screens: screens, targetID: 101, currentID: 102,
            accessibility: false, moving: false, awakeEnabled: true, awakeActive: false,
            awakeSuspended: true, loginEnabled: false, loginNeedsApproval: true)
        let controller = DockControlWindowController()
        controller.snapshotProvider = { state }
        var selections: [String] = []
        controller.selectScreen = { selections.append($0) }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func texts() -> [String] { descendants(controller.window!.contentView!).compactMap { ($0 as? NSTextField)?.stringValue } }
        func buttons() -> [NSButton] { descendants(controller.window!.contentView!).compactMap { $0 as? NSButton } }
        controller.refresh(force: true)
        controller.window!.contentView!.layoutSubtreeIfNeeded()
        precondition(controller.window!.contentView!.bounds.width >= 620,
                     "Scroll content must never collapse the fixed-width window")
        precondition(selections.isEmpty, "Opening must not change target or move Dock")
        precondition(texts().contains(DockUI.text("目标已保存 · Dock 尚未到位", "Target saved · Dock has not arrived yet")))
        precondition(texts().contains(L10n.text("menu.keepAwake") + L10n.text("awake.paused")))
        let selected = buttons().first { $0.identifier?.rawValue == screens[0].key }!
        precondition(selected.isEnabled && selected.title == DockUI.text("重试移动", "Retry movement"))
        buttons().first { $0.identifier?.rawValue == screens[1].key }!.performClick(nil)
        precondition(selections == [screens[1].key], "Explicit selection must call only the supplied action")
        state.moving = true
        controller.refresh()
        precondition(texts().contains(DockUI.text("正在移动 Dock…", "Moving the Dock…")))
        state.moving = false; state.currentID = 101; state.accessibility = true
        controller.refresh()
        precondition(texts().contains(DockUI.text("Dock 已在目标屏幕", "Dock is on the selected display")))
        let before = buttons().first { $0.identifier?.rawValue == screens[0].key }!
        precondition(!before.isEnabled, "An aligned target must not repeat movement")
        controller.refresh()
        precondition(buttons().first { $0.identifier?.rawValue == screens[0].key } === before,
                     "Unchanged timer snapshots must preserve controls and focus")
        state.currentID = nil
        controller.refresh()
        precondition(texts().contains(DockUI.text("暂时无法读取 Dock 位置", "Dock location is temporarily unavailable")))
        state.screens = [screens[0]]
        controller.refresh()
        precondition(texts().contains(DockUI.text("单显示器 · 无需跨屏保护", "One display · no cross-display protection needed")))
        controller.window?.close()
        print("PASS: control center read-only opening, explicit display selection, honest location states, paused power state and stable refresh")
    }
}
