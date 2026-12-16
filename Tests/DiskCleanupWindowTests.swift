import AppKit
import Darwin

/// Real AppKit controls and the real scanner; only an isolated temporary home is used.
enum DiskCleanupWindowTests {
    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func run() throws {
        let manager = FileManager.default
        let requestedHome = manager.temporaryDirectory
            .appendingPathComponent("docklock-cleanup-window-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: requestedHome, withIntermediateDirectories: true)
        // Foundation resolvingSymlinksInPath still returns /var here on macOS; use the physical fixture path.
        guard let physical = realpath(requestedHome.path, nil) else { fatalError("Cannot resolve window fixture") }
        let home = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        free(physical)
        try manager.createDirectory(at: home.appendingPathComponent("Library/Caches/example"), withIntermediateDirectories: true)
        try manager.createDirectory(at: home.appendingPathComponent("Library/Logs"), withIntermediateDirectories: true)
        let file = home.appendingPathComponent("Library/Caches/example/old-cache")
        let contents = Data("isolated-window-fixture".utf8)
        try contents.write(to: file, options: .withoutOverwriting)
        let old = time_t(Date().addingTimeInterval(-40 * 24 * 60 * 60).timeIntervalSince1970)
        let times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
        precondition(times.withUnsafeBufferPointer { utimes(file.path, $0.baseAddress) } == 0)

        let controller = DiskCleanupWindowController(cleanup: DiskCleanup(home: home))
        let views = descendants(controller.window!.contentView!)
        let buttons = views.compactMap { $0 as? NSButton }
        func button(_ key: String) -> NSButton { buttons.first { $0.title == L10n.text(key) }! }
        let scan = button("cleanup.scan"), move = button("cleanup.move")
        let table = views.compactMap { $0 as? NSTableView }.first!
        func finish() {
            let deadline = Date().addingTimeInterval(10)
            while !scan.isEnabled && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(scan.isEnabled, "Cleanup window stayed busy")
        }

        precondition(table.numberOfRows == 0 && !move.isEnabled)
        precondition(!manager.fileExists(atPath: home.appendingPathComponent(".Trash").path))
        print("PASS cleanup-window/open-is-read-only-and-empty")

        let preview = DiskCleanupItem(id: file.path, url: file, category: .caches,
                                      bytes: Int64(contents.count), modifiedAt: Date(timeIntervalSince1970: Double(old)),
                                      relativePath: "Library/Caches/example/old-cache")
        let confirmation = controller.confirmationAlert(for: [preview])
        precondition(confirmation.buttons.count == 2)
        precondition(confirmation.buttons[0].title == L10n.text("button.cancel"))
        precondition(confirmation.buttons[0].keyEquivalent == "\r")
        precondition(confirmation.buttons[1].title == L10n.text("cleanup.move"))
        precondition(confirmation.buttons[1].keyEquivalent.isEmpty)
        precondition(confirmation.messageText == L10n.text("cleanup.confirmTitle", 1))
        print("PASS cleanup-window/real-confirmation-default-is-cancel-not-move")

        let consent = controller.scopeConsentAlert()
        precondition(consent.buttons[0].title == L10n.text("button.cancel") && consent.buttons[0].keyEquivalent == "\r")
        precondition(consent.buttons[1].keyEquivalent.isEmpty)
        let third = DiskCleanupItem(id: home.appendingPathComponent("Downloads/old.zip").path,
                                    url: home.appendingPathComponent("Downloads/old.zip"), category: .downloads,
                                    bytes: 8, modifiedAt: Date(timeIntervalSince1970: Double(old)), relativePath: "Downloads/old.zip")
        let advanced = controller.confirmationAlert(for: [third])
        precondition(advanced.informativeText.contains(L10n.text("cleanup.userApprovedWarning")))
        precondition(advanced.informativeText.contains(L10n.text("cleanup.risk.3")))
        precondition(confirmation.informativeText.contains(L10n.text("cleanup.lowRiskWarning")))
        print("PASS cleanup-window/tier-three-preview-and-move-require-distinct-safe-confirmations")

        let picker = views.compactMap { $0 as? NSPopUpButton }.first!
        precondition(picker.numberOfItems == 3 && picker.selectedTag() == DiskCleanupScope.lowRisk.rawValue)
        picker.selectItem(withTag: DiskCleanupScope.routine.rawValue)
        precondition(NSApp.sendAction(picker.action!, to: picker.target, from: picker))
        scan.performClick(nil)
        finish()
        precondition(table.numberOfRows == 0 && !move.isEnabled)
        picker.selectItem(withTag: DiskCleanupScope.lowRisk.rawValue)
        precondition(NSApp.sendAction(picker.action!, to: picker.target, from: picker))
        print("PASS cleanup-window/routine-scope-does-not-include-cache-files")

        scan.performClick(nil)
        precondition(!scan.isEnabled && !move.isEnabled && button("button.cancel").isEnabled)
        finish()
        precondition(table.numberOfRows == 1 && !move.isEnabled, "Fixture scan must complete with one unselected file")
        let checkbox = controller.tableView(table, viewFor: table.tableColumns[0], row: 0) as! NSButton
        precondition(checkbox.isEnabled && checkbox.state == .off)
        checkbox.performClick(nil)
        precondition(move.isEnabled && move.keyEquivalent.isEmpty)
        button("cleanup.selectNone").performClick(nil)
        precondition(!move.isEnabled)
        button("cleanup.selectAll").performClick(nil)
        precondition(move.isEnabled)
        print("PASS cleanup-window/scan-completes-and-checkboxes-enable-with-explicit-selection")

        scan.performClick(nil)
        finish()
        precondition(table.numberOfRows == 1 && !move.isEnabled)
        precondition((controller.tableView(table, viewFor: table.tableColumns[0], row: 0) as! NSButton).state == .off)
        print("PASS cleanup-window/rescan-clears-selection")

        scan.performClick(nil)
        button("button.cancel").performClick(nil)
        finish()
        precondition(!button("button.cancel").isEnabled && !move.isEnabled)
        let retained = try Data(contentsOf: file)
        precondition(retained == contents)
        precondition(!manager.fileExists(atPath: home.appendingPathComponent(".Trash").path))
        controller.cancelPendingWork()
        controller.window?.close()
        print("PASS cleanup-window/cancel-ends-busy-state-without-moving-fixture")
        print("PASS: cleanup window fixture retained at \(home.path); no real cache or Trash touched")
    }
}
