import AppKit

@main
struct LocalizationTests {
    static func table(_ bundle: Bundle, _ name: String = "Localizable") throws -> [String: String] {
        let url = bundle.url(forResource: name, withExtension: "strings")!
        let data = try Data(contentsOf: url)
        return try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as! [String: String]
    }

    static func main() throws {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        let root = Bundle.main
        let en = Bundle(path: root.path(forResource: "en", ofType: "lproj")!)!
        let zh = Bundle(path: root.path(forResource: "zh-Hans", ofType: "lproj")!)!
        let english = try table(en), chinese = try table(zh)
        precondition(english.count >= 28 && Set(english.keys) == Set(chinese.keys))
        let placeholders = try NSRegularExpression(pattern: "%(?:ld|d|@)")
        func formats(_ text: String) -> [String] {
            placeholders.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
                (text as NSString).substring(with: $0.range)
            }
        }
        for key in english.keys { precondition(formats(english[key]!) == formats(chinese[key]!), "Format mismatch: \(key)") }
        // 落盘键不是运行中 Dock 已加载的证据,状态文案不能误报。
        precondition(english["dock.systemLocked"] == " · System switch configured")
        precondition(chinese["dock.systemLocked"] == " · 已设置系统总闸")
        precondition(english["move.manualBody"]!.contains("Dock-side edge"))
        precondition(chinese["move.manualBody"]!.contains("Dock 方向"))
        for bundle in [en, zh] {
            for (key, expected) in try table(bundle) {
                precondition(!expected.isEmpty)
                precondition(bundle.localizedString(forKey: key, value: nil, table: nil) == expected)
            }
            let info = try table(bundle, "InfoPlist")
            precondition(!info["NSAppleEventsUsageDescription"]!.isEmpty)
            precondition(bundle.url(forResource: "README", withExtension: "md") != nil)
        }
        precondition(english["cleanup.confirmBody"]!.contains("only released after you manually empty Trash"))
        precondition(chinese["cleanup.confirmBody"]!.contains("手动清空废纸篓"))
        print("PASS: \(english.count) matching translation keys and format placeholders, localized metadata and help resources")

        for languages in [["zh"], ["zh-CN"], ["zh-TW"], ["zh-Hant-TW"], ["ZH-hk"]] {
            precondition(L10n.resolve(selection: .system, preferredLanguages: languages) == .simplifiedChinese)
        }
        for languages in [[], ["en-US"], ["fr"], ["en", "zh"], ["zhfoo"]] {
            precondition(L10n.resolve(selection: .system, preferredLanguages: languages) == .english)
        }
        precondition(L10n.resolve(selection: .english, preferredLanguages: ["zh"]) == .english)
        precondition(L10n.resolve(selection: .simplifiedChinese, preferredLanguages: ["en"]) == .simplifiedChinese)
        let suite = "DockLock.LocalizationTests.\(UUID().uuidString)"
        let isolated = UserDefaults(suiteName: suite)!
        defer { isolated.removePersistentDomain(forName: suite) }
        precondition(L10n.savedLanguage(in: isolated) == .system)
        isolated.set("invalid", forKey: "appLanguage")
        precondition(L10n.savedLanguage(in: isolated) == .system)
        for choice in AppLanguage.allCases {
            L10n.saveLanguage(choice, in: isolated)
            precondition(L10n.savedLanguage(in: UserDefaults(suiteName: suite)!) == choice)
        }
        print("PASS: system locale resolution, explicit overrides, invalid preference, isolated persistence")

        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        let delegate = AppDelegate()
        let cleanupWindow = DiskCleanupWindowController()
        for choice in [AppLanguage.english, .simplifiedChinese, .english] {
            var domain = original
            domain["appLanguage"] = choice.rawValue
            defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
            precondition(L10n.language == choice && L10n.resolvedLanguage == choice)
            precondition(L10n.localizedBundle().bundleURL.lastPathComponent == "\(choice.rawValue).lproj")
            let translations = choice == .english ? english : chinese
            precondition(L10n.text("dock.current", "Studio Display") == String(format: translations["dock.current"]!, "Studio Display"))
            precondition(L10n.text("awake.errorBody", Int32(42)).contains("42"))
            precondition(L10n.text("move.manualBody", "Studio Display").contains("Studio Display"))
            precondition(L10n.text("missing.key") == "missing.key")
            let menu = NSMenu()
            delegate.menuNeedsUpdate(menu)
            for key in ["menu.keepAwake", "menu.diskCleanup", "developer.title", "menu.login", "menu.about", "menu.quit", "menu.language"] {
                precondition(menu.items.contains { $0.title.hasPrefix(translations[key]!) }, "Missing translated menu: \(key)")
            }
            let languages = menu.items.first { $0.title == translations["menu.language"]! }!.submenu!
            precondition(languages.items.count == 3)
            precondition(languages.items.filter { $0.state == .on }.count == 1)
            precondition(languages.items.first { $0.state == .on }!.representedObject as? String == choice.rawValue)
            precondition(languages.items.allSatisfy { $0.action != nil && $0.target === delegate })
            let lock = menu.items.first { $0.title == translations["menu.lockTo"]! }
            if let lock {
                precondition(lock.submenu == nil && !lock.isEnabled)
                let displays = menu.items.filter { $0.indentationLevel == 1 }
                precondition(!displays.isEmpty && displays.allSatisfy { $0.action != nil && $0.representedObject is String })
            } else {
                precondition(menu.items.contains { $0.title == translations["display.single"]! })
            }
            let cleanupItem = menu.items.first { $0.title == translations["menu.diskCleanup"]! }!
            precondition(cleanupItem.action != nil && cleanupItem.target === delegate)
            cleanupWindow.refreshLocalization()
            precondition(cleanupWindow.window!.title == translations["cleanup.title"]!)
            func allSubviews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allSubviews) }
            let views = allSubviews(cleanupWindow.window!.contentView!)
            let buttons = views.compactMap { $0 as? NSButton }
            let move = buttons.first { $0.title == translations["cleanup.move"]! }!
            precondition(!move.isEnabled && move.keyEquivalent.isEmpty)
            precondition(views.compactMap { $0 as? NSTextField }.contains { $0.stringValue == translations["cleanup.ready"]! })
            precondition(buttons.first { $0.title == translations["cleanup.scan"]! }!.isEnabled)
            precondition(!buttons.first { $0.title == translations["cleanup.selectAll"]! }!.isEnabled)
            precondition(views.compactMap { $0 as? NSTableView }.first!.numberOfRows == 0)
            let devWindow = DeveloperCleanupWindowController(cleanup: DeveloperCleanup(home: FileManager.default.temporaryDirectory))
            devWindow.refreshLocalization()
            let devViews = allSubviews(devWindow.window!.contentView!)
            let devButtons = devViews.compactMap { $0 as? NSButton }
            precondition(devButtons.first { $0.title == translations["developer.scan"]! } != nil)
            precondition(devButtons.first { $0.title == translations["developer.delete"]! }!.isEnabled == false)
            devWindow.window?.close()
        }
        print("PASS: English → Chinese → English bundle lookup, real AppKit menu generation and language checkmarks")
        print("PASS: disk cleanup menu/window translations, empty preview and disabled non-default move action; no scan or cleanup invoked")
        try DiskCleanupWindowTests.run()
        DockControlWindowTests.run()
        print("PASS: no app launch, Dock changes, login changes, or persistent user preferences modified")
    }
}
