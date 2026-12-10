import AppKit
import ApplicationServices

@main
struct InstalledLocalizationTests {
    struct Failure: Error, CustomStringConvertible { let description: String }
    static func require(_ value: Bool, _ text: String) throws {
        if !value { throw Failure(description: text) }
        print("PASS:", text)
    }
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func title(_ element: AXUIElement) -> String { attribute(element, kAXTitleAttribute) as? String ?? "" }
    static func running() throws -> NSRunningApplication {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.docklock.app")
        guard apps.count == 1, let app = apps.first,
              app.bundleURL?.path == "/Applications/DockLock.app" else {
            throw Failure(description: "Expected one installed DockLock instance")
        }
        return app
    }
    static func menu() throws -> (AXUIElement, [AXUIElement]) {
        let root = AXUIElementCreateApplication(try running().processIdentifier)
        guard let bar = children(root).first(where: { attribute($0, kAXRoleAttribute) as? String == kAXMenuBarRole }),
              let status = children(bar).first else { throw Failure(description: "Status menu unavailable; check Accessibility permission") }
        AXUIElementSetMessagingTimeout(status, 0.5)
        // AXCancel 可能只关闭当前子菜单；确保旧跟踪菜单退出后再开新菜单。
        for existing in children(status) {
            _ = AXUIElementPerformAction(existing, kAXCancelAction as CFString)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let result = AXUIElementPerformAction(status, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete,
              let opened = children(status).first else { throw Failure(description: "Could not open installed app menu") }
        return (opened, children(opened))
    }
    static func languageOptions(_ items: [AXUIElement]) throws -> [AXUIElement] {
        guard let language = items.first(where: { title($0) == "语言 / Language" }) else {
            throw Failure(description: "Bilingual language menu missing")
        }
        let result = AXUIElementPerformAction(language, "AXShowMenu" as CFString)
        if result != .success { _ = AXUIElementPerformAction(language, kAXPressAction as CFString) }
        let direct = children(language)
        let options = direct.flatMap { attribute($0, kAXRoleAttribute) as? String == kAXMenuRole ? children($0) : [$0] }
        guard options.count == 3 else { throw Failure(description: "Language submenu has \(options.count) options, expected 3") }
        return options
    }
    static func choice(_ option: AXUIElement) -> String {
        switch title(option) {
        case "English": return "en"
        case "简体中文": return "zh-Hans"
        default: return "system"
        }
    }
    static func select(_ wanted: String) throws {
        let (opened, items) = try menu()
        let options = try languageOptions(items)
        guard let option = options.first(where: { choice($0) == wanted }) else {
            _ = AXUIElementPerformAction(opened, kAXCancelAction as CFString)
            throw Failure(description: "Requested language not found")
        }
        guard AXUIElementPerformAction(option, kAXPressAction as CFString) == .success else {
            _ = AXUIElementPerformAction(opened, kAXCancelAction as CFString)
            throw Failure(description: "Could not select language")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        _ = AXUIElementPerformAction(opened, kAXCancelAction as CFString)
    }
    static func checkMenu(_ wanted: String) throws {
        let (opened, items) = try menu()
        defer { _ = AXUIElementPerformAction(opened, kAXCancelAction as CFString) }
        let expected = wanted == "en" ? ["Prevent Automatic Screen Lock", "Launch at Login", "About DockLock…", "Quit DockLock"]
            : ["防止自动锁屏", "开机自启", "关于 DockLock…", "退出 DockLock"]
        print("MENU TITLES:", items.map(title))
        for text in expected { try require(items.contains { title($0).hasPrefix(text) }, "Installed menu contains \(text)") }
        let checked = try languageOptions(items).filter { !(attribute($0, "AXMenuItemMarkChar") as? String ?? "").isEmpty }
        try require(checked.count == 1 && choice(checked[0]) == wanted, "Language selection checkmark = \(wanted)")
    }
    static func restart() throws {
        let app = try running()
        try require(app.terminate(), "Graceful quit accepted")
        let deadline = Date().addingTimeInterval(8)
        while !app.isTerminated && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        try require(app.isTerminated, "Installed app stopped")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["/Applications/DockLock.app"]
        try process.run(); process.waitUntilExit()
        try require(process.terminationStatus == 0, "Installed app relaunched")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
    static func main() {
        do {
            try require(AXIsProcessTrusted(), "Test runner has Accessibility access")
            let version = Bundle(url: try running().bundleURL!)?.infoDictionary?["CFBundleShortVersionString"] as? String
            try require(version == "1.2.1", "Running installed version is 1.2.1")
            let (opened, items) = try menu()
            let checked = try languageOptions(items).first { !(attribute($0, "AXMenuItemMarkChar") as? String ?? "").isEmpty }
            guard let checked else { throw Failure(description: "Original language preference not readable") }
            let original = CommandLine.arguments.contains("--restore-system") ? "system" : choice(checked)
            _ = AXUIElementPerformAction(opened, kAXCancelAction as CFString)
            defer {
                do { try select(original); print("PASS: restored original language preference", original) }
                catch { print("RESTORE FAILED:", error) }
            }
            for language in ["en", "zh-Hans"] {
                try select(language)
                try checkMenu(language)
                try restart()
                try checkMenu(language)
            }
            print("PASS: installed English/Chinese menu actions and persistence across real relaunches")
        } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }
}
