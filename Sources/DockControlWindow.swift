import AppKit

enum DockUI {
    static func text(_ chinese: String, _ english: String) -> String {
        L10n.resolvedLanguage == .simplifiedChinese ? chinese : english
    }
}

/// A read-only snapshot keeps presentation separate from Dock and power operations.
struct DockControlSnapshot: Equatable {
    var screens: [ScreenInfo]
    var targetID: CGDirectDisplayID?
    var currentID: CGDirectDisplayID?
    var accessibility: Bool
    var moving: Bool
    var awakeEnabled: Bool
    var awakeActive: Bool
    var awakeSuspended: Bool
    var loginEnabled: Bool
    var loginNeedsApproval: Bool
}

private final class DockControlDocumentView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        DockDesign.canvas.setFill()
        dirtyRect.fill()
    }
}

final class DockControlWindowController: NSWindowController {
    var selectScreen: ((String) -> Void)?
    var toggleAwake: (() -> Void)?
    var toggleLogin: (() -> Void)?
    var openCleanup: (() -> Void)?
    var openDeveloperCleanup: (() -> Void)?
    var openPermissions: (() -> Void)?
    var openLoginSettings: (() -> Void)?
    var changeLanguage: ((AppLanguage) -> Void)?
    var snapshotProvider: (() -> DockControlSnapshot)?

    private let body = NSStackView()
    private var lastSnapshot: DockControlSnapshot?
    private var lastLanguage: AppLanguage?
    private var timer: Timer?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 760)
        window.title = "DockLock"
        window.backgroundColor = DockDesign.canvas
        super.init(window: window)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let document = DockControlDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 16
        body.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(scroll)
        NSLayoutConstraint.activate([
            window.contentView!.widthAnchor.constraint(equalToConstant: 620),
            window.contentView!.heightAnchor.constraint(equalToConstant: 820),
            scroll.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 28),
            body.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -28),
            body.topAnchor.constraint(equalTo: document.topAnchor, constant: 28),
            body.bottomAnchor.constraint(greaterThanOrEqualTo: document.bottomAnchor, constant: -28),
        ])
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.refresh()
        }
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }
    deinit { timer?.invalidate() }

    func show() {
        refresh(force: true)
        if let window, !window.isVisible { window.center() }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refresh(force: Bool = false) {
        guard let snapshot = snapshotProvider?() else { return }
        guard force || snapshot != lastSnapshot || lastLanguage != L10n.resolvedLanguage else { return }
        lastSnapshot = snapshot
        lastLanguage = L10n.resolvedLanguage
        // Refresh only on semantic changes, never on every timer tick: preserves keyboard focus.
        for view in body.arrangedSubviews { body.removeArrangedSubview(view); view.removeFromSuperview() }
        let title = label(DockUI.text("让 Dock 留在你需要的屏幕", "Your Dock. On the right display."), size: 21, weight: .bold)
        body.addArrangedSubview(title)
        add(label(DockUI.text("选择目标显示器，DockLock 会自动管理保护方式。", "Choose a display. DockLock manages protection for you."), secondary: true))

        let target = snapshot.screens.first { $0.id == snapshot.targetID }
        let current = snapshot.screens.first { $0.id == snapshot.currentID }
        let aligned = target != nil && target?.id == current?.id
        let status: String
        if snapshot.moving { status = DockUI.text("正在移动 Dock…", "Moving the Dock…") }
        else if snapshot.screens.count < 2 { status = DockUI.text("单显示器 · 无需跨屏保护", "One display · no cross-display protection needed") }
        else if current == nil { status = DockUI.text("暂时无法读取 Dock 位置", "Dock location is temporarily unavailable") }
        else if !aligned { status = DockUI.text("目标已保存 · Dock 尚未到位", "Target saved · Dock has not arrived yet") }
        else { status = DockUI.text("Dock 已在目标屏幕", "Dock is on the selected display") }
        let summaryContent = vertical([
            label(status, size: 15, weight: .semibold),
            label(DockUI.text("当前：", "Current: ") + (current?.name ?? "—") + "   ·   " + DockUI.text("目标：", "Target: ") + (target?.name ?? "—"), secondary: true)
        ])
        if !aligned && !snapshot.moving && snapshot.screens.count > 1 {
            summaryContent.addArrangedSubview(label(DockUI.text("若自动移动未完成，请将鼠标贴住目标屏的 Dock 边缘约 2 秒。", "If automatic movement fails, hold the pointer at the target display’s Dock edge for about 2 seconds."), secondary: true))
        }
        let summary = DockDesign.card([summaryContent], tint: aligned ? DockDesign.accentSoft : DockDesign.warningSoft, spacing: 6,
                                      inset: NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18))
        body.addArrangedSubview(summary)
        let displayContent = vertical([label(DockUI.text("目标显示器", "Target display"), size: 13, weight: .semibold)])
        for screen in snapshot.screens {
            let selected = screen.id == snapshot.targetID
            let canRetry = selected && screen.id != snapshot.currentID && !snapshot.moving
            let details = "\(Int(screen.nsFrame.width)) × \(Int(screen.nsFrame.height)) pt" + (screen.isMain ? DockUI.text(" · 主显示器", " · Main display") : "")
            let info = vertical([label(screen.name, size: 12, weight: .medium), label(details, secondary: true)])
            let buttonTitle = canRetry ? DockUI.text("重试移动", "Retry movement") : selected ? DockUI.text("✓  已选择", "✓  Selected") : DockUI.text("选择此屏幕", "Use this display")
            let button = DockDesign.pill(buttonTitle, target: self, action: #selector(pickDisplay(_:)),
                                         fill: selected ? DockDesign.success : DockDesign.accent,
                                         corner: 16)
            button.widthAnchor.constraint(equalToConstant: selected ? 96 : 106).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.identifier = NSUserInterfaceItemIdentifier(screen.key)
            button.isEnabled = (!selected || canRetry) && snapshot.screens.count > 1
            button.setAccessibilityLabel(screen.name + " · " + button.title)
            let row = horizontal([symbol(selected ? "display.and.arrow.down" : "display", tint: selected ? DockDesign.success : DockDesign.muted, size: 20), info, NSView(), button])
            row.spacing = 10
            let rowBox = NSBox()
            rowBox.boxType = .custom
            rowBox.borderWidth = 0
            rowBox.fillColor = selected ? DockDesign.successSoft : DockDesign.surfaceSoft
            rowBox.cornerRadius = 10
            rowBox.contentViewMargins = .zero
            row.translatesAutoresizingMaskIntoConstraints = false
            rowBox.contentView!.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: rowBox.contentView!.leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: rowBox.contentView!.trailingAnchor, constant: -14),
                row.topAnchor.constraint(equalTo: rowBox.contentView!.topAnchor, constant: 14),
                row.bottomAnchor.constraint(equalTo: rowBox.contentView!.bottomAnchor, constant: -14),
                rowBox.heightAnchor.constraint(equalToConstant: 60),
            ])
            displayContent.addArrangedSubview(rowBox)
            rowBox.widthAnchor.constraint(equalTo: displayContent.widthAnchor).isActive = true
        }
        let displays = DockDesign.card([displayContent], spacing: 10, inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        body.addArrangedSubview(displays)

        var permissionViews: [NSView] = [label(DockUI.text("保护与权限", "Protection & permissions"), size: 13, weight: .semibold)]
        let access = vertical([
            label(snapshot.accessibility ? "✓  " + DockUI.text("辅助功能已授权", "Accessibility granted") : "!  " + DockUI.text("辅助功能未授权", "Accessibility not granted"), size: 11, weight: .semibold),
            label(snapshot.accessibility ? DockUI.text("边缘保护可用", "Edge protection available") : DockUI.text("副屏保护和自动移动受限", "Secondary-display protection and movement are limited"), secondary: true)
        ])
        let system = vertical([
            label("◇  " + DockUI.text("主屏系统配置", "System switch configured"), size: 11, weight: .semibold),
            label(DockUI.text("下次 Dock 启动时加载", "Loads on the next Dock launch"), secondary: true)
        ])
        let accessBox = tintBox(access, tint: snapshot.accessibility ? DockDesign.successSoft : DockDesign.warningSoft)
        let systemBox = tintBox(system, tint: DockDesign.warningSoft)
        let pair = horizontal([accessBox, systemBox])
        pair.spacing = 12
        permissionViews.append(pair)
        accessBox.widthAnchor.constraint(equalTo: pair.widthAnchor, multiplier: 0.5, constant: -6).isActive = true
        systemBox.widthAnchor.constraint(equalTo: pair.widthAnchor, multiplier: 0.5, constant: -6).isActive = true
        accessBox.heightAnchor.constraint(equalToConstant: 56).isActive = true
        systemBox.heightAnchor.constraint(equalToConstant: 56).isActive = true
        if !snapshot.accessibility {
            permissionViews.append(action(L10n.text("button.accessibility"), #selector(permissions)))
        }
        let permission = DockDesign.card(permissionViews, spacing: 10, inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        pair.widthAnchor.constraint(equalTo: permission.widthAnchor).isActive = true
        body.addArrangedSubview(permission)

        let awakeState = !snapshot.awakeEnabled && snapshot.awakeActive ? L10n.text("awake.closeFailed")
            : snapshot.awakeEnabled && !snapshot.awakeActive ? (snapshot.awakeSuspended ? L10n.text("awake.paused") : L10n.text("awake.inactive")) : ""
        let awake = NSButton(checkboxWithTitle: L10n.text("menu.keepAwake") + awakeState, target: self, action: #selector(awakeChanged))
        awake.state = !snapshot.awakeEnabled && snapshot.awakeActive ? .mixed : snapshot.awakeEnabled ? .on : .off
        awake.toolTip = L10n.text("awake.tooltip")
        let login = NSButton(checkboxWithTitle: L10n.text("menu.login"), target: self, action: #selector(loginChanged))
        login.state = snapshot.loginNeedsApproval ? .mixed : snapshot.loginEnabled ? .on : .off
        let awakeDetail = label(DockUI.text("不绕过手动锁屏 · 会增加耗电", "Manual locking still works · uses more power"), secondary: true)
        let awakeInfo = vertical([label(L10n.text("menu.keepAwake") + awakeState, size: 12, weight: .medium), awakeDetail])
        awake.isHidden = true
        let awakeControl = DockDesign.pill(DockUI.text("关闭", "Off"), target: self, action: #selector(awakeChanged), fill: DockDesign.surfaceSoft, text: DockDesign.muted, corner: 14)
        awakeControl.widthAnchor.constraint(equalToConstant: 68).isActive = true
        awakeControl.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let loginControl = DockDesign.pill(login.state == .on ? DockUI.text("开机自启 ✓", "Login ✓") : L10n.text("menu.login"), target: self, action: #selector(loginChanged), fill: DockDesign.accent, corner: 14)
        loginControl.widthAnchor.constraint(equalToConstant: 88).isActive = true
        loginControl.heightAnchor.constraint(equalToConstant: 30).isActive = true
        login.isHidden = true
        let settingsRow = horizontal([symbol("clock", tint: DockDesign.warning, size: 20), awakeInfo, NSView(), awakeControl, loginControl])
        let preferences = DockDesign.card([settingsRow], spacing: 10, inset: NSEdgeInsets(top: 17, left: 16, bottom: 17, right: 16))
        if snapshot.loginNeedsApproval {
            // Approval hint is exposed via the login control's tooltip; avoid mutating an NSBox stack.
            loginControl.toolTip = DockUI.text("在系统设置中允许开机启动…", "Allow launch at login in System Settings…")
        }
        body.addArrangedSubview(preferences)
        let cleanInfo = vertical([label(L10n.text("cleanup.title"), size: 13, weight: .semibold), label(DockUI.text("先预览，再决定 · 不会自动删除文件", "Preview first. No automatic deletion."), secondary: true)])
        let cleanButton = DockDesign.pill(DockUI.text("打开…", "Open…"), target: self, action: #selector(cleanup), corner: 16)
        cleanButton.widthAnchor.constraint(equalToConstant: 86).isActive = true
        cleanButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let cleanRow = DockDesign.card([horizontal([symbol("internaldrive", tint: DockDesign.accent, size: 22), cleanInfo, NSView(), cleanButton])],
                                       spacing: 0, inset: NSEdgeInsets(top: 17, left: 16, bottom: 17, right: 16))
        body.addArrangedSubview(cleanRow)
        let devInfo = vertical([label(DockUI.text("开发者缓存", "Developer caches"), size: 13, weight: .semibold), label(DockUI.text("包管理器 / 浏览器 / Xcode DerivedData · 可重建", "Package-manager / browser / Xcode DerivedData · rebuildable"), secondary: true)])
        let devButton = DockDesign.pill(DockUI.text("打开…", "Open…"), target: self, action: #selector(developerCleanup))
        devButton.widthAnchor.constraint(equalToConstant: 86).isActive = true
        devButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let devRow = DockDesign.card([horizontal([symbol("hammer", tint: DockDesign.accent, size: 22), devInfo, NSView(), devButton])],
                                     spacing: 0, inset: NSEdgeInsets(top: 17, left: 16, bottom: 17, right: 16))
        body.addArrangedSubview(devRow)
        let language = NSPopUpButton(frame: .zero, pullsDown: false)
        for (selection, key) in [(AppLanguage.system, "language.system"), (.english, "language.english"), (.simplifiedChinese, "language.chinese")] {
            language.addItem(withTitle: L10n.text(key))
            language.lastItem?.representedObject = selection.rawValue
            if selection == L10n.language { language.select(language.lastItem) }
        }
        language.target = self
        language.action = #selector(languageChanged(_:))
        language.setAccessibilityLabel(L10n.text("menu.language"))
        let footer = horizontal([label("⌃⌥⌘D · " + DockUI.text("快捷打开菜单", "Open quick menu"), size: 10, secondary: true), NSView(), language])
        body.addArrangedSubview(footer)
        for view in body.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
    }

    private func add(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
    private func tintBox(_ content: NSView, tint: NSColor) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.fillColor = tint
        box.cornerRadius = 10
        box.contentViewMargins = .zero
        content.translatesAutoresizingMaskIntoConstraints = false
        box.contentView!.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: box.contentView!.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: box.contentView!.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: box.contentView!.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: box.contentView!.bottomAnchor, constant: -12),
        ])
        return box
    }

    private func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? DockDesign.muted : DockDesign.text
        label.alignment = .left
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    private func vertical(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        return stack
    }
    private func horizontal(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.alignment = .centerY; stack.spacing = 12
        return stack
    }
    private func symbol(_ name: String, tint: NSColor? = nil, size: CGFloat = 28) -> NSImageView {
        DockDesign.icon(name, color: tint ?? DockDesign.accent, size: size)
    }
    private func action(_ title: String, _ selector: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: selector)
        button.bezelStyle = .rounded
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
    @objc private func pickDisplay(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue else { return }
        selectScreen?(key); refresh(force: true)
    }
    @objc private func awakeChanged() { toggleAwake?(); refresh(force: true) }
    @objc private func loginChanged() { toggleLogin?(); refresh(force: true) }
    @objc private func cleanup() { openCleanup?() }
    @objc private func developerCleanup() { openDeveloperCleanup?() }
    @objc private func permissions() { openPermissions?() }
    @objc private func loginSettings() { openLoginSettings?() }
    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard let value = sender.selectedItem?.representedObject as? String, let language = AppLanguage(rawValue: value) else { return }
        changeLanguage?(language); refresh(force: true)
    }
}
