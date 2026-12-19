import AppKit
import Darwin

@main
struct DeveloperCleanupTests {
    static func main() throws {
        setbuf(stdout, nil)
        let manager = FileManager.default
        let requested = manager.temporaryDirectory.appendingPathComponent("docklock-dev-cleanup-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: requested, withIntermediateDirectories: true)
        guard let physical = realpath(requested.path, nil) else { fatalError("fixture realpath") }
        let home = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        free(physical)
        func write(_ relative: String, bytes: Int = 64) throws -> URL {
            let url = home.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: bytes).write(to: url, options: .withoutOverwriting)
            return url
        }
        let npm = try write(".npm/_cacache/content-v2/blob")
        let derived = try write("Library/Developer/Xcode/DerivedData/App/Build/cache.o")
        _ = try [
            write("Library/Developer/Xcode/Archives/App.dSYM/meta"),
            try write("Library/Developer/Xcode/iOS DeviceSupport/iPhone/data"),
            try write("Library/Developer/CoreSimulator/Devices/UUID/data"),
            try write("Library/Developer/Xcode/DerivedData/App/important.app/data"),
            try write("Documents/thesis.tex"),
            try write(".git/objects/ab/cdef"),
            try write("Library/Containers/wechat/data"),
            try write("Downloads/unique.zip"),
            try write("Library/Caches/OtherApp/private-db.sqlite"),
            write(".Trash/old-file"),
        ]
        let _ = try write(".cache/uv/archive/blob")
        let _ = try write("Library/Caches/GeoServices/disk")
        let _ = try write("Library/Caches/Google/Chrome/file")
        // Symlinks must never be followed or removed.
        let link = home.appendingPathComponent(".cache/uv/link")
        try manager.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent("Documents"))
        // Forged path outside the allowlist.
        let forged = DeveloperCleanupItem(id: "Documents/thesis.tex", relativePath: "Documents/thesis.tex",
            url: home.appendingPathComponent("Documents/thesis.tex"), kind: .tools, bytes: 1, fileCount: 1, isRoot: true)
        let engine = DeveloperCleanup(home: home)
        let token = DiskCleanupCancellation()
        let scan = engine.scan(cancellation: token)
        let paths = Set(scan.items.map(\.relativePath))
        precondition(paths == [".npm/_cacache", "Library/Developer/Xcode/DerivedData", "Library/Caches/GeoServices", "Library/Caches/Google"], "unexpected allowlist scan: \(paths)")
        precondition(scan.totalBytes >= 64 * 4 && scan.skippedCount > 0)
        print("PASS developer-scan/allowlist-only-and-read-only")
        let controller = DeveloperCleanupWindowController(cleanup: engine)
        let views = { (view: NSView) -> [NSView] in [view] + view.subviews.flatMap { self.views($0) } }(controller.window!.contentView!)
        let buttons = views.compactMap { $0 as? NSButton }
        let scanButton = buttons.first { $0.title == L10n.text("developer.scan") }!
        let deleteButton = buttons.first { $0.title == L10n.text("developer.delete") }!
        precondition(scanButton.isEnabled && !deleteButton.isEnabled)
        precondition(manager.fileExists(atPath: npm.path) && manager.fileExists(atPath: derived.path))
        print("PASS developer-window/opening-is-read-only-nothing-selected")
        let selected = Array(scan.items.prefix(2))
        let alert = controller.confirmationAlert(for: selected)
        precondition(alert.buttons.count == 2 && alert.buttons[0].title == L10n.text("developer.cancel") && alert.buttons[0].keyEquivalent == "\r")
        precondition(alert.buttons[1].keyEquivalent.isEmpty && (alert.accessoryView as? NSButton)?.state == .off)
        print("PASS developer-confirm/default-cancel-and-confidence-unchecked")
        // Deleting an unscanned item must be refused; selected scanned roots must be checked, not forged.
        let forgedResult = engine.delete([forged], cancellation: token)
        precondition(forgedResult.deletedCount == 0 && manager.fileExists(atPath: home.appendingPathComponent("Documents/thesis.tex").path))
        let cancelToken = DiskCleanupCancellation()
        let delete = engine.delete(selected, cancellation: cancelToken)
        precondition(delete.deletedCount == 2 && delete.deletedBytes > 0)
        precondition(!manager.fileExists(atPath: scan.items[0].url.path) && !manager.fileExists(atPath: scan.items[1].url.path))
        precondition(manager.fileExists(atPath: derived.path))
        print("PASS developer-delete/only-scanned-allowlisted-roots")
        // A second delete cannot reuse a finished scan token or delete unscanned roots.
        let repeatResult = engine.delete(selected, cancellation: DiskCleanupCancellation())
        precondition(repeatResult.deletedCount == 0 && manager.fileExists(atPath: derived.path))
        for relative in ["Library/Developer/Xcode/Archives/App.dSYM/meta", "Library/Developer/Xcode/iOS DeviceSupport/iPhone/data", "Library/Developer/CoreSimulator/Devices/UUID/data", "Library/Developer/Xcode/DerivedData/App/important.app/data", "Documents/thesis.tex", ".git/objects/ab/cdef", "Library/Containers/wechat/data", "Downloads/unique.zip", "Library/Caches/OtherApp/private-db.sqlite", ".Trash/old-file"] {
            precondition(manager.fileExists(atPath: home.appendingPathComponent(relative).path), "must preserve \(relative)")
        }
        print("PASS developer-delete/preserves-archives-device-support-simulators-git-documents-containers-trash")
        controller.cancelPendingWork()
        controller.window?.close()
        print("PASS: developer cleanup fixture retained at \(home.path); no real caches touched")
    }
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }
}
