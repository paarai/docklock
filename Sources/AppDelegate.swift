import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let openMenuNotification = Notification.Name("OpenDockLockMenu")
    static var shared: AppDelegate?
    private var statusItem: NSStatusItem?
    private var engine: TapEngine { TapEngine.shared }
    private var monitorTimer: Timer?
    private let keepAwake = KeepAwake()
    private var diskCleanupController: DiskCleanupWindowController?
    private var developerCleanupController: DeveloperCleanupWindowController?
    private var controlController: DockControlWindowController?
    private var keepAwakeSuspended = false
    private var lastPrefs: DockPrefs?
    private var lastScreens: [ScreenInfo] = []
    private var lastDockScreenID: CGDirectDisplayID?
    private var lastAXOK = false
    private var wrongSince: Date?
    private var lastRelocate = Date.distantPast
    private let moveCoordinator = DockMoveCoordinator()
    private var isTerminating = false
    private var moveDisplayHidden = false
    private lazy var moveCursorVisibility = CursorVisibility(hide: { [weak self] in
        NSCursor.hide()
        // CG 的 display 参数被忽略,只获取一次全局隐藏计数。
        self?.moveDisplayHidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
    }, show: { [weak self] in
        NSCursor.unhide()
        if self?.moveDisplayHidden == true {
            let result = CGDisplayShowCursor(CGMainDisplayID())
            if result != .success {
                FileHandle.standardError.write("[DockLock] 恢复光标失败: \(result.rawValue)\n".data(using: .utf8)!)
            }
            self?.moveDisplayHidden = false
        }
    })

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ note: Notification) {
        AppDelegate.shared = self
        // 单实例保护:已有同 bundle 实例运行时自动退出
        // (防 Xcode 运行实例与 /Applications 安装实例叠加,双 tap 互相干扰)
        let mine = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "com.docklock.app")
            .filter { $0.processIdentifier != mine }
        if !others.isEmpty {
            FileHandle.standardError.write("[DockLock] 已有实例运行(\(others.map { String($0.processIdentifier) }.joined(separator: ","))), 本实例退出\n".data(using: .utf8)!)
            exit(0)
        }
        registerHotkeys()
        NotificationCenter.default.addObserver(self, selector: #selector(openMenu),
                                               name: AppDelegate.openMenuNotification, object: nil)
        UserDefaults.standard.register(defaults: [
            "tapEnabled": true,
            "autoRelocate": true,
            "preventAutoLock": false,
        ])
        makeStatusItem()
        // 边缘钳制依赖辅助功能权限;未授权时主动引导一次(仅首次)
        if !TapEngine.accessibilityGranted(prompt: false) {
            _ = TapEngine.accessibilityGranted(prompt: true)
        }
        apply(force: true)
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged),
                                                          name: NSWorkspace.sessionDidBecomeActiveNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged),
                                                          name: NSWorkspace.didWakeNotification,
                                                          object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(suspendKeepAwake), name: name, object: nil)
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(resumeKeepAwake), name: name, object: nil)
        }
        // macOS 锁屏通知未公开;同时以每次活动声明前的会话检查兜底。
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(suspendKeepAwake),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(resumeKeepAwake),
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        keepAwake.shouldDeclareActivity = { [weak self] in
            guard let self else { return false }
            return !self.keepAwakeSuspended && self.currentSessionActive
        }
        // 若从非活跃会话启动,等用户回来再声明活动。
        keepAwakeSuspended = !currentSessionActive
        syncKeepAwake()
    }

    func applicationWillTerminate(_ note: Notification) {
        isTerminating = true
        diskCleanupController?.cancelPendingWork()
        developerCleanupController?.cancelPendingWork()
        moveCoordinator.cancel()
        moveCursorVisibility.setHidden(false)
        monitorTimer?.invalidate()
        keepAwake.stop()
        engine.stop()
    }

    private var currentSessionActive: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session[kCGSessionOnConsoleKey as String] as? Bool) == true
            && (session["CGSSessionScreenIsLocked"] as? Bool) != true
    }

    @objc private func suspendKeepAwake() {
        moveCoordinator.cancel()  // 锁屏/睡眠时停止继续注入,由事务完成路径释放光标。
        keepAwakeSuspended = true
        keepAwake.stop()
    }

    @objc private func resumeKeepAwake() {
        guard currentSessionActive else { return }
        keepAwakeSuspended = false
        syncKeepAwake()
    }

    private func syncKeepAwake(showError: Bool = false) {
        if !currentSessionActive { keepAwakeSuspended = true }
        guard UserDefaults.standard.bool(forKey: "preventAutoLock"), !keepAwakeSuspended else {
            keepAwake.stop()
            return
        }
        let result = keepAwake.start()
        if result != 0 {
            FileHandle.standardError.write("[DockLock] 开启防自动锁屏失败: \(result)\n".data(using: .utf8)!)
            if showError {
                let alert = NSAlert()
                alert.messageText = L10n.text("awake.errorTitle")
                alert.informativeText = L10n.text("awake.errorBody", result)
                alert.addButton(withTitle: L10n.text("button.ok"))
                alert.runModal()
            }
        }
    }

    @objc private func toggleKeepAwake() {
        if !UserDefaults.standard.bool(forKey: "preventAutoLock"), keepAwake.isActive {
            keepAwake.stop() // 上次释放失败时,点击菜单重试关闭。
            return
        }
        let enabled = !UserDefaults.standard.bool(forKey: "preventAutoLock")
        UserDefaults.standard.set(enabled, forKey: "preventAutoLock")
        syncKeepAwake(showError: true)
        if enabled && !keepAwakeSuspended && !keepAwake.isActive {
            UserDefaults.standard.set(false, forKey: "preventAutoLock")
        }
    }

    @objc private func screensChanged() {
        DispatchQueue.main.async {
            // 屏幕或会话变化使当前注入快照失效,由原事务统一清理。
            self.moveCoordinator.cancel()
            self.apply(force: true)
        }
    }

    // MARK: 全局快捷键 ⌃⌥⌘D 打开菜单

    private var hotkeyRef: EventHotKeyRef?

    /// ⌃⌥⌘D 打开菜单。
    /// 注意:macOS 27 的 RegisterEventHotKey 要求 outRef 非 nil,否则返回 paramErr(-50)。
    private func registerHotkeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            switch id.id {
            case 1: NotificationCenter.default.post(name: AppDelegate.openMenuNotification, object: nil)
            default: break
            }
            return noErr
        }, 1, &eventType, nil, nil)
        let mods = UInt32(cmdKey | optionKey | controlKey)
        let st1 = RegisterEventHotKey(UInt32(kVK_ANSI_D), mods,
                                      EventHotKeyID(signature: OSType(0x444C_4B4B), id: 1),
                                      GetApplicationEventTarget(), 0, &hotkeyRef)
        FileHandle.standardError.write("[DockLock] hotkey registered D=\(st1)\n".data(using: .utf8)!)
    }

    @objc private func openMenu() {
        statusItem?.button?.performClick(nil)
    }

    // MARK: 状态项与菜单

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let img = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "DockLock") {
                button.image = img
            } else {
                button.title = "DL"
            }
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild(menu: menu) }

    /// 自动归位可行性:锁定屏为主屏时,Dock 重启后必然落回主屏(免鼠标归位)
    var autoRelocateAvailable: Bool { lockedScreen?.isMain == true }

    /// 系统级锁定总闸自动管理(2026-11-28 简化:机制跟随锁定目标,用户不感知):
    /// 主屏目标 → 总闸开启(零权限,重启落主屏即锁定);副屏目标 → 总闸关闭(由边缘钳制保护)。
    /// 仅在状态变化时写键(总闸只在 Dock 进程启动时读取,prefchanged 热重载实测无效)。
    private func syncSystemLockWithTarget() {
        let targetIsMain = lockedScreen?.isMain ?? true
        if targetIsMain && !DockSwitchGuard.isLocked() {
            DockSwitchGuard.setLocked(true)
        } else if !targetIsMain && DockSwitchGuard.isLocked() {
            DockSwitchGuard.setLocked(false)
        }
    }

    var lockedScreen: ScreenInfo? {
        let screens = Screens.all()
        let savedKey = UserDefaults.standard.string(forKey: "lockScreenKey") ?? ""
        if let s = screens.first(where: { $0.key == savedKey }) { return s }
        if let d = DockState.display(on: screens) { return d }
        return Screens.primary()
    }

    private func poll() {
        guard !isTerminating else { return }
        if moveCoordinator.isMoving {
            // 方向/拓扑变更取消旧快照,但不能在注入中重开 tap 或重启 Dock。
            if DockState.prefs() != lastPrefs || Screens.all() != lastScreens {
                moveCoordinator.cancel()
            }
            return
        }
        let screens = Screens.all()
        let prefs = DockState.prefs()
        let dockScreen = DockState.display(on: screens)
        // 辅助功能授权从无到有时自动武装(TCC 授权传播可能有延迟)
        let axOK = TapEngine.accessibilityGranted(prompt: false)
        if axOK && !lastAXOK {
            apply(force: true)
        }
        lastAXOK = axOK
        if prefs != lastPrefs || screens != lastScreens {
            apply(force: false)
            return
        }
        // Dock 状态角标:跳到非锁定屏时提示
        var wrong = false
        if let locked = lockedScreen, let dock = dockScreen {
            wrong = dock.id != locked.id
            statusItem?.button?.title = wrong ? " ⚠️" : ""
        }
        // 自动归位:锁定屏=主屏时,Dock 落错屏持续 3s → 重启 Dock 归位(免鼠标,
        // 实测:Dock 进程重启后必然落回主屏)。带防抖与频次限制,避免循环重启。
        if wrong, autoRelocateEnabled, lockedScreen?.isMain == true {
            if wrongSince == nil { wrongSince = Date() }
            if Date().timeIntervalSince(wrongSince!) > 3, Date().timeIntervalSince(lastRelocate) > 30 {
                lastRelocate = Date()
                wrongSince = nil
                restartDockToRelocate()
            }
        } else if !wrong {
            wrongSince = nil
        }
        lastDockScreenID = dockScreen?.id
        _ = lastDockScreenID
    }

    /// 重启 Dock 使其归位主屏(免鼠标;Dock 进程重启后必落主屏,实测确认)。
    private func restartDockToRelocate() {
        let t = Process()
        t.launchPath = "/usr/bin/killall"
        t.arguments = ["Dock"]
        t.launch()
        t.waitUntilExit()
        FileHandle.standardError.write("[DockLock] Dock 落错屏, 已自动重启归位\n".data(using: .utf8)!)
    }

    /// 自动归位开关(锁定屏=主屏时可用;副屏锁定时 Dock 无法免鼠标归位,不启用)
    var autoRelocateEnabled: Bool {
        UserDefaults.standard.object(forKey: "autoRelocate") == nil
            ? true
            : UserDefaults.standard.bool(forKey: "autoRelocate")
    }

    func apply(force: Bool) {
        guard !isTerminating else { return }
        if moveCoordinator.isMoving {
            engine.stop()
            updateStatusIcon()
            return
        }
        lastPrefs = DockState.prefs()
        lastScreens = Screens.all()
        let prefs = lastPrefs!
        let screens = lastScreens
        let locked = lockedScreen
        // 锁定机制全自动(用户只选目标屏):总闸跟随锁定目标自动开关
        syncSystemLockWithTarget()
        // 钳制带 24px:实测距边 17px 停留不触发、贴边 0.3s 即触发,取 24px 留足余量。
        // 不再受 tapEnabled 开关门控(2026-11-28:该键曾被 cfprefsd 缓存回写冲成 false,
        // 导致钳制静默失效、用户「无法锁定」——钳制是核心保护,辅助功能在即武装)
        if TapEngine.accessibilityGranted(prompt: false) {
            engine.start(screens: screens, locked: locked, orientation: prefs.orientation, clampPx: 24)
        } else {
            engine.stop()
        }
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        if let img = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "DockLock") {
            if button.image != img { button.image = img; button.title = "" }
        }
    }

    private func rebuild(menu: NSMenu) {
        menu.removeAllItems()
        let screens = Screens.all()
        let dockScreen = DockState.display(on: screens)
        let locked = lockedScreen

        let title = NSMenuItem(title: L10n.text("dock.current", dockScreen?.name ?? "?")
                               + (DockSwitchGuard.isLocked() ? L10n.text("dock.systemLocked") : ""),
                               action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let control = NSMenuItem(title: DockUI.text("打开控制中心…", "Open Control Center…"),
                                 action: #selector(openControlCenter), keyEquivalent: "")
        control.target = self
        menu.addItem(control)
        menu.addItem(.separator())

        if screens.count < 2 {
            let hint = NSMenuItem(title: L10n.text("display.single"), action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        } else {
            let heading = NSMenuItem(title: L10n.text("menu.lockTo"), action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            for s in screens {
                let it = NSMenuItem(title: s.name + (s.isMain ? L10n.text("display.mainSuffix") : ""),
                                    action: #selector(pickScreen(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = s.key
                it.state = (s.id == locked?.id) ? .on : .off
                it.indentationLevel = 1
                menu.addItem(it)
            }
        }

        menu.addItem(.separator())
        let preventAutoLock = UserDefaults.standard.bool(forKey: "preventAutoLock")
        let closeFailed = !preventAutoLock && keepAwake.isActive
        let awakeState = closeFailed ? L10n.text("awake.closeFailed")
            : (preventAutoLock && !keepAwake.isActive
               ? (keepAwakeSuspended ? L10n.text("awake.paused") : L10n.text("awake.inactive")) : "")
        let awake = NSMenuItem(title: L10n.text("menu.keepAwake") + awakeState,
                               action: #selector(toggleKeepAwake), keyEquivalent: "")
        awake.target = self
        awake.state = closeFailed ? .mixed : (preventAutoLock ? .on : .off)
        awake.toolTip = L10n.text("awake.tooltip")
        menu.addItem(awake)

        let cleanup = NSMenuItem(title: L10n.text("menu.diskCleanup"), action: #selector(openDiskCleanup), keyEquivalent: "")
        cleanup.target = self
        menu.addItem(cleanup)

        let developerCleanup = NSMenuItem(title: L10n.text("developer.title"), action: #selector(openDeveloperCleanup), keyEquivalent: "")
        developerCleanup.target = self
        menu.addItem(developerCleanup)

        let login = NSMenuItem(title: L10n.text("menu.login"), action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(login)

        let languageMenu = NSMenu()
        for language in AppLanguage.allCases {
            let key: String
            switch language {
            case .system: key = "language.system"
            case .english: key = "language.english"
            case .simplifiedChinese: key = "language.chinese"
            }
            let option = NSMenuItem(title: L10n.text(key), action: #selector(pickLanguage(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = language.rawValue
            option.state = L10n.language == language ? .on : .off
            languageMenu.addItem(option)
        }
        let languageItem = NSMenuItem(title: L10n.text("menu.language"), action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        menu.addItem(.separator())
        let about = NSMenuItem(title: L10n.text("menu.about"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: L10n.text("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let language = AppLanguage(rawValue: value) else { return }
        L10n.language = language
        diskCleanupController?.refreshLocalization()
        developerCleanupController?.refreshLocalization()
        controlController?.refresh(force: true)
        // 菜单下次打开时由 menuNeedsUpdate 重建；弹窗立即读取新语言。
        // 不在 AppKit 正在执行子菜单动作时删除菜单项。
    }

    /// 「关于」对话框:版本 + 锁定机制一句话说明。
    @objc private func showAbout() {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let a = NSAlert()
        a.messageText = "DockLock v\(v)"
        a.informativeText = L10n.text("about.body")
        a.addButton(withTitle: L10n.text("button.ok"))
        a.addButton(withTitle: L10n.text("button.help"))
        if a.runModal() == .alertSecondButtonReturn { openHelp() }
    }

    // MARK: 动作

    @objc private func openControlCenter() {
        if controlController == nil {
            let controller = DockControlWindowController()
            controller.snapshotProvider = { [weak self] in
                guard let self else {
                    return DockControlSnapshot(screens: [], accessibility: false, moving: false,
                        awakeEnabled: false, awakeActive: false, awakeSuspended: false,
                        loginEnabled: false, loginNeedsApproval: false)
                }
                let screens = Screens.all()
                return DockControlSnapshot(screens: screens, targetID: self.lockedScreen?.id,
                    currentID: DockState.display(on: screens)?.id,
                    accessibility: TapEngine.accessibilityGranted(prompt: false), moving: self.moveCoordinator.isMoving,
                    awakeEnabled: UserDefaults.standard.bool(forKey: "preventAutoLock"),
                    awakeActive: self.keepAwake.isActive, awakeSuspended: self.keepAwakeSuspended,
                    loginEnabled: SMAppService.mainApp.status == .enabled,
                    loginNeedsApproval: SMAppService.mainApp.status == .requiresApproval)
            }
            controller.selectScreen = { [weak self] key in self?.switchLockTarget(to: key) }
            controller.toggleAwake = { [weak self] in self?.toggleKeepAwake() }
            controller.toggleLogin = { [weak self] in self?.toggleLogin() }
            controller.openCleanup = { [weak self] in self?.openDiskCleanup() }
            controller.openDeveloperCleanup = { [weak self] in self?.openDeveloperCleanup() }
            controller.openPermissions = {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            controller.openLoginSettings = { SMAppService.openSystemSettingsLoginItems() }
            controller.changeLanguage = { [weak self] language in
                L10n.language = language
                self?.diskCleanupController?.refreshLocalization()
            }
            controlController = controller
        }
        controlController?.show()
    }

    @objc private func openDiskCleanup() {
        if diskCleanupController == nil { diskCleanupController = DiskCleanupWindowController() }
        diskCleanupController?.show()
    }

    @objc private func openDeveloperCleanup() {
        if developerCleanupController == nil { developerCleanupController = DeveloperCleanupWindowController() }
        developerCleanupController?.show()
    }

    @objc private func pickScreen(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        switchLockTarget(to: key)
    }

    /// 锁定目标切换(用户唯一操作入口)。锁定机制全自动,用户不感知:
    /// 主屏目标 → 系统级总闸自动开启(零权限),Dock 重启即落主屏 = 锁定完成;
    /// 副屏目标 → 总闸自动关闭(总闸只能固定主屏),由边缘钳制保护,优先 HID 注入,
    ///            再用 sweep,失败引导真实鼠标贴目标屏的 Dock 方向边缘。
    func switchLockTarget(to key: String) {
        guard !isTerminating else { return }
        // 连续选屏保留最后一次请求;必须等旧事务恢复光标/tap后再开始。
        if moveCoordinator.deferSelectionIfMoving(key) { return }
        let wasLocked = DockSwitchGuard.isLocked()
        let originalCursor = CGEvent(source: nil)?.location ?? .zero
        UserDefaults.standard.set(key, forKey: "lockScreenKey")
        apply(force: true)   // 自动管理总闸键 + 重新武装钳制
        guard let target = lockedScreen,
              let dock = DockState.display(on: Screens.all()) else { return }
        guard dock.id != target.id else { return }   // 已在目标屏,无需挪动

        if target.isMain {
            // 副屏→主屏:运行中 Dock 通常仍有跟随权(总闸只在主屏锁定态加载)——
            // 先注入挪回主屏(零重启零闪动),总闸写盘于下次 Dock 启动生效,期间钳制保护。
            // 仅当总闸已锁定运行中 Dock(主屏锁定态内 Dock 意外落副屏)才需重启归位。
            if wasLocked {
                DockSwitchGuard.setLocked(true)
                restartDockToRelocate()
                apply(force: true)
                return
            }
            DockSwitchGuard.setLocked(true)   // 写盘,下次 Dock 启动生效
            apply(force: true)
            moveDockToTarget(target, waitForRestart: false, originalCursor: originalCursor)
            return
        }
        // 副屏目标:总闸必须关闭;若主屏锁定态切过来,运行中 Dock 不理睬挪屏——重启恢复跟随(唯一闪动点)
        var waitForRestart = false
        if wasLocked || DockSwitchGuard.isLocked() {
            DockSwitchGuard.setLocked(false)
            restartDockToRelocate()
            waitForRestart = true
        }
        moveDockToTarget(target, waitForRestart: waitForRestart, originalCursor: originalCursor)
    }

    // MARK: 单一挪屏事务与成对光标隐藏

    /// IOHIDPostEvent → sweep → 手动引导;任何出口先统一恢复资源。
    /// hide/show 是计数资源,不能定时重复 hide 或按屏幕循环获取。
    private func moveDockToTarget(_ target: ScreenInfo, waitForRestart: Bool, originalCursor: CGPoint) {
        guard TapEngine.accessibilityGranted(prompt: false) else {
            let alert = NSAlert()
            alert.messageText = L10n.text("move.title", target.name)
            alert.informativeText = L10n.text("move.permission")
            alert.addButton(withTitle: L10n.text("button.accessibility"))
            alert.addButton(withTitle: L10n.text("button.ok"))
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let session = moveCoordinator.begin()
        let screens = Screens.all()                 // AppKit 屏幕快照只在主线程读取。
        let orientation = DockState.prefs().orientation
        engine.stop()
        moveCursorVisibility.setHidden(true)       // 同步获取,后台开始前已经隐藏。
        DispatchQueue.global().async {
            if waitForRestart {
                Self.waitForDockReady(timeout: 2.5, isCancelled: { session.isCancelled })
            }
            var moved = false
            if !session.isCancelled {
                moved = HIDEventPoster.moveDockToEdge(of: target, orientation: orientation,
                                                     screens: screens, isCancelled: { session.isCancelled })
            }
            if !moved && !session.isCancelled {
                // 保留旧 sweep 兜底,但取消后的旧请求不得继续移动光标。
                AppDelegate.sweep(to: HIDEventPoster.edgePoint(of: target, orientation: orientation),
                                  isCancelled: { session.isCancelled })
                moved = DockState.display(on: screens)?.id == target.id
            }
            let didMove = moved
            DispatchQueue.main.async {
                guard self.moveCoordinator.current === session else { return }
                if !self.isTerminating { CGWarpMouseCursorPosition(originalCursor) }
                self.moveCursorVisibility.setHidden(false)
                let pending = self.moveCoordinator.finish(session)
                guard !self.isTerminating else { return }
                self.apply(force: true)             // 按最新屏幕/偏好重建,不恢复旧快照。
                if let pending {
                    self.switchLockTarget(to: pending)
                } else if !didMove && !session.isCancelled {
                    let a = NSAlert()
                    a.messageText = L10n.text("move.manualTitle")
                    a.informativeText = L10n.text("move.manualBody", target.name)
                    a.addButton(withTitle: L10n.text("button.ok"))
                    a.runModal()
                }
            }
        }
    }

    /// 等待重启后的 Dock 就绪:进程存活 + layer-20 窗口可读即视为就绪,再给 250ms 稳定。
    /// 注意:不以「pid 更换」为判据——killall 与重拉之间采样时机不定,若新 Dock 已起
    /// 则 pid 比较恒假,会白等满超时(2026-11-28 自查发现的时序缺陷,已修)。
    private static func waitForDockReady(timeout: Double, isCancelled: () -> Bool = { false }) {
        let t0 = Date()
        while !isCancelled() && Date().timeIntervalSince(t0) < timeout {
            usleep(100_000)
            if DockState.pid() != 0 && DockState.windowFrame() != nil {
                usleep(250_000)   // 窗口已出,再给首帧一点稳定时间
                return
            }
        }
    }

    @objc private func toggleLogin() {
        setLoginItem(SMAppService.mainApp.status != .enabled)
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L10n.text("login.errorTitle")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: L10n.text("button.ok"))
            alert.runModal()
        }
    }

    @objc private func openHelp() {
        if let url = L10n.localizedBundle().url(forResource: "README", withExtension: "md")
            ?? Bundle.main.url(forResource: "README", withExtension: "md") {
            NSWorkspace.shared.open(url)
        }
    }

    static func sweep(to p: CGPoint, isCancelled: () -> Bool = { false }) {
        guard !isCancelled() else { return }
        let start = CGEvent(source: nil)?.location ?? p
        for i in 1...14 {
            guard !isCancelled() else { return }
            let t = CGFloat(i) / 14.0
            let q = CGPoint(x: start.x + (p.x - start.x) * t, y: start.y + (p.y - start.y) * t)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: q, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        for _ in 0..<6 {
            guard !isCancelled() else { return }
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(150_000)
        }
    }
}
