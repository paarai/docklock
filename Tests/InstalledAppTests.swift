import AppKit
import ApplicationServices

@main
struct InstalledAppTests {
    struct Failure: Error, CustomStringConvertible { let description: String }
    static func check(_ value: Bool, _ message: String) throws {
        if !value { throw Failure(description: message) }
        print("PASS:", message)
    }
    static func output(_ command: String, _ args: [String]) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    static func running() throws -> NSRunningApplication {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.docklock.app")
        guard apps.count == 1, let app = apps.first else { throw Failure(description: "Expected one DockLock instance") }
        return app
    }
    static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success else { return nil }
        return value
    }
    static func children(_ e: AXUIElement) -> [AXUIElement] {
        attribute(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func statusItem() throws -> AXUIElement {
        let root = AXUIElementCreateApplication(try running().processIdentifier)
        guard let bar = children(root).first(where: { attribute($0, kAXRoleAttribute) as? String == kAXMenuBarRole }),
              let item = children(bar).first else { throw Failure(description: "Missing status menu") }
        AXUIElementSetMessagingTimeout(item, 0.5)
        return item
    }
    static func awakeItem(_ status: AXUIElement) throws -> AXUIElement {
        guard let item = children(status).flatMap({ children($0) }).first(where: {
            guard let title = attribute($0, kAXTitleAttribute) as? String else { return false }
            return title.hasPrefix("防止自动锁屏") || title.hasPrefix("Prevent Automatic Screen Lock")
        }) else { throw Failure(description: "Missing prevent-auto-lock menu item") }
        return item
    }
    static func toggle() throws {
        let status = try statusItem()
        let open = AXUIElementPerformAction(status, kAXPressAction as CFString)
        // NSStatusItem 的同步 AXPress 可在菜单跟踪循环中超时,但菜单已打开。
        guard open == .success || open == .cannotComplete else {
            throw Failure(description: "Cannot open menu: \(open.rawValue)")
        }
        let item = try awakeItem(status)
        let press = AXUIElementPerformAction(item, kAXPressAction as CFString)
        guard press == .success else { throw Failure(description: "Cannot toggle menu: \(press.rawValue)") }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        print("STATE after toggle: enabled=\(try enabled()), displayAssertions=\(try displayCount(running().processIdentifier))")
    }
    static func enabled() throws -> Bool {
        // defaults CLI 可能读到历史容器,磁盘偏好异步刷新也有延迟。
        // 使用刚重建的真实菜单状态;持久化通过退出并重启 App 单独验收。
        let status = try statusItem()
        _ = AXUIElementPerformAction(status, kAXPressAction as CFString)
        let item = try awakeItem(status)
        let mark = attribute(item, "AXMenuItemMarkChar") as? String ?? ""
        if let menu = children(status).first {
            _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        }
        return !mark.isEmpty
    }
    static func displayCount(_ pid: pid_t) throws -> Int {
        let value = try output("/usr/bin/pmset", ["-g", "assertions"])
        guard value.0 == 0 else { throw Failure(description: "pmset failed") }
        return value.1.components(separatedBy: "\n").filter {
            $0.contains("pid \(pid)(") && $0.contains("DockLock: prevent automatic screen lock")
        }.count
    }
    static func restart() throws {
        let app = try running()
        guard app.terminate() else { throw Failure(description: "Cannot terminate DockLock") }
        let deadline = Date().addingTimeInterval(5)
        while !app.isTerminated && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        try check(app.isTerminated && displayCount(app.processIdentifier) == 0, "Quit releases display assertion")
        let launch = try output("/usr/bin/open", ["/Applications/DockLock.app"])
        guard launch.0 == 0 else { throw Failure(description: "Cannot restart DockLock") }
        let launchDeadline = Date().addingTimeInterval(5)
        while NSRunningApplication.runningApplications(withBundleIdentifier: "com.docklock.app").isEmpty && Date() < launchDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
    static func main() {
        let original = CommandLine.arguments.contains("--restore-off") ? false : ((try? enabled()) ?? false)
        defer {
            if let current = try? enabled(), current != original { try? toggle() }
        }
        do {
            try check(AXIsProcessTrusted(), "Accessibility test permission available")
            let app = try running()
            try check(app.bundleURL?.path == "/Applications/DockLock.app", "Single installed instance running")
            let item = try awakeItem(statusItem())
            let awakeTitle = attribute(item, kAXTitleAttribute) as? String ?? ""
            try check(awakeTitle.hasPrefix("防止自动锁屏") || awakeTitle.hasPrefix("Prevent Automatic Screen Lock"),
                      "Localized keep-awake menu item exists")
            if try enabled() { try toggle() }
            try check(displayCount(running().processIdentifier) == 0, "Disabled has no display assertion")
            try toggle()
            try check(enabled() && displayCount(running().processIdentifier) == 1, "Menu enables and persists one display assertion")
            let status = try statusItem()
            _ = AXUIElementPerformAction(status, kAXPressAction as CFString)
            let marked = try awakeItem(status)
            try check(!(attribute(marked, "AXMenuItemMarkChar") as? String ?? "").isEmpty, "Enabled menu shows checkmark")
            if let menu = children(status).first {
                _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(16))
            try check(displayCount(running().processIdentifier) == 1, "Actual app retains one assertion across activity timer")
            try restart()
            try check(enabled() && displayCount(running().processIdentifier) == 1, "Restart restores enabled preference and assertion")
            try toggle()
            try check(!enabled() && displayCount(running().processIdentifier) == 0, "Menu disables and releases display assertion")
            try restart()
            try check(!enabled() && displayCount(running().processIdentifier) == 0, "Restart retains disabled preference")
            print("PASS: installed app GUI and restart integration; original preference restored on exit")
        } catch {
            FileHandle.standardError.write("FAIL: \(error)\n".data(using: .utf8)!)
            if let current = try? enabled(), current != original { try? toggle() }
            exit(1)
        }
    }
}
