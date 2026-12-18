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
        let sibling = home.appendingPathComponent("Library/Caches/example/nested/another-cache")
        let other = home.appendingPathComponent("Library/Caches/second-app/old-cache")
        for url in [sibling, other] {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, options: .withoutOverwriting)
            precondition(times.withUnsafeBufferPointer { utimes(url.path, $0.baseAddress) } == 0)
        }
        let blocked = home.appendingPathComponent("Library/Caches/blocked")
        try manager.createDirectory(at: blocked, withIntermediateDirectories: true)
        precondition(chmod(blocked.path, 0) == 0)
        defer { _ = chmod(blocked.path, 0o700) }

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
        let search = views.compactMap { $0 as? NSSearchField }.first!
        let fields = views.compactMap { $0 as? NSTextField }
        func text(_ chinese: String, _ english: String) -> String {
            L10n.resolvedLanguage == .simplifiedChinese ? chinese : english
        }
        func filter(_ value: String) {
            search.stringValue = value
            controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        }
        func selection(_ count: Int, bytes: Int64) -> Bool {
            fields.contains { $0.stringValue == L10n.text("cleanup.selection", count,
                ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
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
        let projection = DiskCleanupGroup.make([preview, third])
        precondition(Set(projection.flatMap { $0.items.map(\.id) }) == Set([preview.id, third.id]))
        precondition(projection.reduce(Int64(0)) { $0 + $1.bytes } == preview.bytes + third.bytes)
        precondition(projection.first { $0.path == "Downloads" }?.risk == .userApproved)
        precondition(projection.first { $0.path == "Library/Caches/example" }?.url == file.deletingLastPathComponent())
        print("PASS cleanup-window/grouping-preserves-members-size-risk-and-directory-url")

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
        precondition(table.numberOfRows == 2 && !move.isEnabled, "Three files must appear as two collapsed directories")
        precondition(controller.window?.attachedSheet == nil, "Scanning must not present an automatic error sheet")
        if getuid() != 0 {
            precondition(!button("cleanup.permissions").isHidden && button("cleanup.permissions").isEnabled)
            precondition(views.compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == L10n.text("cleanup.permissionSummary", 1) && !$0.isHidden
            }, "Permission failures must appear as an inline summary")
        }
        let directory = controller.tableView(table, viewFor: table.tableColumns[1], row: 0) as! NSButton
        directory.performClick(nil)
        precondition(table.numberOfRows == 4, "Nested files must expand within their app directory")
        let childPaths = [1, 2].map {
            (controller.tableView(table, viewFor: table.tableColumns[1], row: $0) as! NSTextField).stringValue
        }
        precondition(childPaths.contains("    nested/another-cache"), "Nested paths must stay distinguishable within the directory")
        let checkbox = controller.tableView(table, viewFor: table.tableColumns[0], row: 0) as! NSButton
        precondition(checkbox.isEnabled && checkbox.state == .off)
        checkbox.performClick(nil)
        precondition(move.isEnabled && move.keyEquivalent.isEmpty)
        let child = controller.tableView(table, viewFor: table.tableColumns[0], row: 1) as! NSButton
        precondition(child.state == .on, "Directory selection must select its scanned members")
        child.performClick(nil)
        precondition((controller.tableView(table, viewFor: table.tableColumns[0], row: 0) as! NSButton).state == .mixed)
        (controller.tableView(table, viewFor: table.tableColumns[1], row: 0) as! NSButton).performClick(nil)
        precondition(table.numberOfRows == 2 && move.isEnabled, "Collapsing must retain selection")
        button("cleanup.selectNone").performClick(nil)
        precondition(!move.isEnabled)
        button("cleanup.selectAll").performClick(nil)
        precondition(move.isEnabled)
        print("PASS cleanup-window/scan-completes-and-checkboxes-enable-with-explicit-selection")

        button("cleanup.selectNone").performClick(nil)
        filter("nested/another-cache")
        precondition(table.numberOfRows == 2, "Search must expose a matching file under its directory without clicking expand")
        precondition((controller.tableView(table, viewFor: table.tableColumns[1], row: 1) as! NSTextField).stringValue == "    nested/another-cache")
        precondition((controller.tableView(table, viewFor: table.tableColumns[1], row: 0) as! NSButton).title.hasPrefix("▾"))
        precondition(selection(0, bytes: 0), "Filtering must not automatically select matches")
        button("cleanup.selectAll").performClick(nil)
        precondition(selection(1, bytes: Int64(contents.count)), "Filtered bulk selection must select only the matching file, not its siblings")
        filter("no-fixture-path-matches-this")
        precondition(table.numberOfRows == 0 && move.isEnabled)
        let noMatch = fields.first { $0.stringValue == text("没有匹配的路径", "No matching paths") }!
        precondition(!noMatch.isHidden && noMatch.superview?.isHidden == false, "No-match empty state must be visible")
        precondition(fields.contains { $0.stringValue == text("其中 1 项被筛选隐藏；确认操作仍包含它们。", "1 selected files are hidden by the filter; confirmation still includes them.") })
        let clear = buttons.first { $0.title == text("清除筛选", "Clear filter") }!
        precondition(!clear.isHidden && clear.isEnabled)
        clear.performClick(nil)
        precondition(search.stringValue.isEmpty && table.numberOfRows == 2)
        precondition(selection(1, bytes: Int64(contents.count)), "Clearing a search must preserve selection")
        precondition((controller.tableView(table, viewFor: table.tableColumns[0], row: 0) as! NSButton).state == .mixed)
        precondition((controller.tableView(table, viewFor: table.tableColumns[0], row: 1) as! NSButton).state == .off)
        print("PASS cleanup-window/search-auto-expands-empty-state-and-filtered-bulk-selection")
        print("PASS cleanup-window/hidden-selection-count-and-clear-filter-retains-checked-files")

        button("cleanup.selectAll").performClick(nil)
        filter("nested/another-cache")
        precondition(selection(3, bytes: Int64(contents.count * 3)))
        precondition(fields.contains { $0.stringValue == text("其中 2 项被筛选隐藏；确认操作仍包含它们。", "2 selected files are hidden by the filter; confirmation still includes them.") })
        let fullSelection = [preview] + [sibling, other].map { url in
            DiskCleanupItem(id: url.path, url: url, category: .caches, bytes: Int64(contents.count),
                            modifiedAt: Date(timeIntervalSince1970: Double(old)),
                            relativePath: String(url.path.dropFirst(home.path.count + 1)))
        }
        // Build the actual production alert without displaying a window or sheet. The separate
        // confirmMove sheet's appended hidden-selection warning still needs real GUI validation.
        let fullConfirmation = controller.confirmationAlert(for: fullSelection)
        precondition(fullConfirmation.messageText == L10n.text("cleanup.confirmTitle", 3))
        precondition(fullConfirmation.informativeText.contains(ByteCountFormatter.string(
            fromByteCount: Int64(contents.count * 3), countStyle: .file)))
        precondition(fullConfirmation.buttons[0].keyEquivalent == "\r" && fullConfirmation.buttons[1].keyEquivalent.isEmpty)
        precondition(controller.window?.isVisible == false && controller.window?.attachedSheet == nil)
        precondition(selection(3, bytes: Int64(contents.count * 3)))
        precondition(!manager.fileExists(atPath: home.appendingPathComponent(".Trash").path))
        print("PASS cleanup-window/full-selection-confirmation-model-count-size-and-safe-default-without-display")

        let download = home.appendingPathComponent("Downloads/old.zip")
        try manager.createDirectory(at: download.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 8).write(to: download, options: .withoutOverwriting)
        precondition(times.withUnsafeBufferPointer { utimes(download.path, $0.baseAddress) } == 0)
        scan.performClick(nil)
        finish()
        precondition(table.numberOfRows == 2 && selection(0, bytes: 0))
        filter("old.zip")
        precondition(table.numberOfRows == 0 && !button("cleanup.selectAll").isEnabled,
                     "An unapproved tier-three fixture must not enter the preview or bulk selection")
        button("cleanup.selectAll").performClick(nil)
        precondition(selection(0, bytes: 0))
        clear.performClick(nil)
        button("cleanup.selectAll").performClick(nil)
        precondition(selection(3, bytes: Int64(contents.count * 3)), "Unfiltered bulk selection must exclude the level 3 download")
        let tiers = DiskCleanupGroup.make(fullSelection + [third])
        let bulkEligible = tiers.flatMap(\.items).filter { $0.risk.rawValue < DiskCleanupRisk.userApproved.rawValue }
        precondition(bulkEligible.count == 3 && !bulkEligible.contains { $0.id == third.id })
        precondition(!manager.fileExists(atPath: home.appendingPathComponent(".Trash").path))
        precondition(controller.window?.isVisible == false)
        print("PASS cleanup-window/unapproved-tier-three-fixture-excluded-from-preview-and-bulk-selection")
        print("NOTE cleanup-window/approved-tier-three-GUI-and-hidden-confirmation-sheet-require-separate-visible-window-validation")

        scan.performClick(nil)
        finish()
        precondition(table.numberOfRows == 2 && !move.isEnabled)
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
