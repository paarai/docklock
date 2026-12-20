import AppKit
import Darwin

@main
struct DeveloperCleanupTests {
    static func main() throws {
        setbuf(stdout, nil)
        let requestedLanguage = CommandLine.arguments.contains("--english") ? "en" : "zh-Hans"
        UserDefaults.standard.setVolatileDomain(["appLanguage": requestedLanguage], forName: UserDefaults.argumentDomain)
        precondition(L10n.text("developer.title") != "developer.title", "Test bundle must include real localizations")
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
        // The primary table must be plain-language categories, not individual cache paths.
        controller.beginScanForTests()
        let deadline = Date().addingTimeInterval(8)
        while !scanButton.isEnabled && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        let afterScan = views.compactMap { $0 as? NSTableView }.first!
        precondition(afterScan.numberOfRows == 2, "Main scan result must show exactly two broad categories, got \(afterScan.numberOfRows)")
        let categoryView = controller.tableView(afterScan, viewFor: afterScan.tableColumns[1], row: 0)!
        let sectionButton = Self.views(categoryView).compactMap { $0 as? NSButton }.first!
        precondition(sectionButton.title.contains(L10n.text("developer.section.ordinary")))
        precondition(DeveloperCleanupKind.xcode.section == .ordinary && DeveloperCleanupKind.tools.section == .developerTools)
        let categoryCheck = controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 0) as? NSButton
        precondition(categoryCheck != nil, "Ordinary cache class needs its own checkbox")
        categoryCheck!.performClick(nil)
        precondition(deleteButton.isEnabled, "Selecting a category must enable deletion without expanding details")
        // Choosing a whole category must include every cache root in that class.
        let ordinaryRoots = scan.items.filter { $0.kind.section == .ordinary }
        precondition(ordinaryRoots.count > 1)
        let selectAllClass = controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 0) as! NSButton
        precondition(selectAllClass.state == .on, "Category checkbox must reflect a full selection")
        selectAllClass.performClick(nil)
        precondition(!deleteButton.isEnabled, "Unchecking a category must clear its whole class")
        // Expand to reveal paths; the detail remains available for curious users.
        sectionButton.performClick(nil)
        precondition(afterScan.numberOfRows > 2, "Expanding a category must reveal its cache locations")
        let firstItem = controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 1) as! NSButton
        firstItem.performClick(nil)
        let mixedCategory = controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 0) as! NSButton
        precondition(mixedCategory.state == .mixed)
        mixedCategory.performClick(nil)
        precondition((controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 0) as! NSButton).state == .on)
        sectionButton.performClick(nil)
        precondition(afterScan.numberOfRows == 2 && deleteButton.isEnabled, "Collapse must preserve selection")
        let toolCategory = controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 1) as! NSButton
        toolCategory.performClick(nil)
        precondition(toolCategory.identifier?.rawValue == "developerTools")
        (controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 0) as! NSButton).performClick(nil)
        precondition(deleteButton.isEnabled, "Clearing ordinary caches must preserve selected developer tools")
        (controller.tableView(afterScan, viewFor: afterScan.tableColumns[0], row: 1) as! NSButton).performClick(nil)
        precondition(!deleteButton.isEnabled)
        // The default-width table must keep every column inside the visible viewport.
        afterScan.layoutSubtreeIfNeeded()
        let viewport = afterScan.enclosingScrollView!.contentView.bounds
        let lastColumn = afterScan.tableColumns.count - 1
        precondition(afterScan.rect(ofColumn: lastColumn).maxX <= viewport.width + 1,
                     "Size column must fit in the default table viewport")
        precondition(afterScan.tableColumns.allSatisfy {
            controller.tableView(afterScan, viewFor: $0, row: 0) != nil
        }, "Every column must provide a cell for category rows")
        print("PASS developer-window/category-focused-table-class-selection-and-disclosure")
        let selected = Array(scan.items.prefix(2))
        let alert = controller.confirmationAlert(for: selected)
        let expectedBytes = selected.reduce(Int64(0)) { DeveloperCleanup.adding($0, $1.bytes) }
        let formattedBytes = ByteCountFormatter.string(fromByteCount: expectedBytes, countStyle: .file)
        precondition(alert.messageText.contains(formattedBytes), "Confirmation must show selected bytes with real localized resources")
        precondition(alert.buttons.count == 2 && alert.buttons[0].title == L10n.text("developer.cancel") && alert.buttons[0].keyEquivalent == "\r")
        precondition(alert.buttons[1].keyEquivalent.isEmpty && (alert.accessoryView as? NSButton)?.state == .off)
        print("PASS developer-confirm/default-cancel-and-confidence-unchecked")
        for language in ["en", "zh-Hans", "en", requestedLanguage] {
            UserDefaults.standard.setVolatileDomain(["appLanguage": language], forName: UserDefaults.argumentDomain)
            controller.refreshLocalization()
            precondition(controller.window?.title == L10n.text("developer.title"))
            precondition(Self.views(controller.window!.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue == L10n.text("developer.sectionLegend") })
            precondition(controller.confirmationAlert(for: selected).messageText.contains(formattedBytes))
        }
        if CommandLine.arguments.contains("--render") {
            let mockItems = scan.items.enumerated().map { index, item in
                DeveloperCleanupItem(id: item.id, relativePath: item.relativePath, url: item.url, kind: item.kind,
                    bytes: Int64(index + 1) * 512 * 1024 * 1024, fileCount: (index + 1) * 420, isRoot: true)
            }
            controller.installPreviewForTests(DeveloperCleanupScan(items: mockItems, skippedCount: 0, truncated: false, cancelled: false))
            controller.window?.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua)
            let theme = CommandLine.arguments.contains("--light") ? "light" : "dark"
            func render(_ state: String) throws {
                let view = controller.window!.contentView!
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let composite = NSImage(size: view.bounds.size)
                composite.lockFocus()
                controller.window!.effectiveAppearance.performAsCurrentDrawingAppearance {
                    DockDesign.canvas.setFill()
                    view.bounds.fill()
                }
                let rendered = NSImage(size: view.bounds.size)
                rendered.addRepresentation(bitmap)
                rendered.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1)
                composite.unlockFocus()
                let finalBitmap = NSBitmapImageRep(data: composite.tiffRepresentation!)!
                try finalBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/ui-preview/cache-categories-\(requestedLanguage)-\(theme)\(state).png"))
            }
            try render("")
            let previewTable = controller.previewTableView()
            (controller.tableView(previewTable, viewFor: previewTable.tableColumns[0], row: 0) as! NSButton).performClick(nil)
            try render("-selected")
            let category = controller.tableView(previewTable, viewFor: previewTable.tableColumns[1], row: 0)!
            Self.views(category).compactMap { $0 as? NSButton }.first!.performClick(nil)
            try render("-expanded")
            print("PASS developer-window/offscreen-render-mock-data-only")
        }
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
