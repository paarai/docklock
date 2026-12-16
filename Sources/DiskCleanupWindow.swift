import AppKit

/// Preview first. Merely opening this window never scans, moves, or deletes files.
final class DiskCleanupWindowController: NSWindowController, NSWindowDelegate,
                                         NSTableViewDataSource, NSTableViewDelegate {
    private let cleanup: DiskCleanup
    private let queue = DispatchQueue(label: "com.docklock.disk-cleanup", qos: .utility)
    private var cancellation: DiskCleanupCancellation?
    private var isWorking = false
    private var items: [DiskCleanupItem] = []
    private var checked = Set<String>()
    private var batchURL: URL?
    private var interactionGeneration = UUID()
    private enum Status {
        case ready, scanning, moving, cancelling
        case scanned(DiskCleanupScan)
        case moved(DiskCleanupResult)
    }
    private var status = Status.ready

    private let capacityLabel = NSTextField(labelWithString: "")
    private let scopeLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let selectionLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let table = NSTableView()
    private let scanButton = NSButton()
    private let allButton = NSButton()
    private let noneButton = NSButton()
    private let revealButton = NSButton()
    private let batchButton = NSButton()
    private let moveButton = NSButton()
    private let cancelButton = NSButton()

    init(cleanup: DiskCleanup = DiskCleanup()) {
        self.cleanup = cleanup
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 570),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 700, height: 500)
        super.init(window: window)
        window.delegate = self
        buildInterface()
        refreshLocalization()
    }

    required init?(coder: NSCoder) { fatalError("unsupported") }

    func show() {
        refreshLocalization()
        if let window, !window.isVisible { window.center() }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func cancelPendingWork() {
        interactionGeneration = UUID() // Invalidate an outstanding confirmation, including close/reopen.
        cancellation?.cancel()
    }

    func windowWillClose(_ notification: Notification) { cancelPendingWork() }

    private func buildInterface() {
        guard let content = window?.contentView else { return }
        capacityLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        scopeLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 3
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        for (identifier, width) in [("check", 40.0), ("path", 490.0), ("category", 95.0), ("size", 110.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.width = width
            column.minWidth = identifier == "path" ? 250 : width
            column.resizingMask = identifier == "path" ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 28
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.target = self
        table.doubleAction = #selector(revealFile)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder

        for button in [scanButton, allButton, noneButton, revealButton, batchButton, moveButton, cancelButton] {
            button.bezelStyle = .rounded
            button.target = self
        }
        scanButton.action = #selector(scan)
        allButton.action = #selector(selectAllFiles)
        noneButton.action = #selector(selectNoFiles)
        revealButton.action = #selector(revealFile)
        batchButton.action = #selector(openBatch)
        moveButton.action = #selector(confirmMove)
        cancelButton.action = #selector(cancel)
        // Moving files is deliberately not the default Return-key action.
        moveButton.keyEquivalent = ""

        let toolbar = NSStackView(views: [scanButton, allButton, noneButton, revealButton])
        toolbar.spacing = 8
        let statusRow = NSStackView(views: [progress, statusLabel])
        statusRow.alignment = .centerY
        statusRow.spacing = 8
        let footer = NSStackView(views: [selectionLabel, NSView(), batchButton, cancelButton, moveButton])
        footer.spacing = 8
        let stack = NSStackView(views: [capacityLabel, scopeLabel, toolbar, scroll, statusRow, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [scopeLabel, toolbar, scroll, statusRow, footer] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ])
    }

    func refreshLocalization() {
        window?.title = L10n.text("cleanup.title")
        scopeLabel.stringValue = L10n.text("cleanup.scope")
        scanButton.title = L10n.text("cleanup.scan")
        allButton.title = L10n.text("cleanup.selectAll")
        noneButton.title = L10n.text("cleanup.selectNone")
        revealButton.title = L10n.text("cleanup.reveal")
        batchButton.title = L10n.text("cleanup.openBatch")
        moveButton.title = L10n.text("cleanup.move")
        cancelButton.title = L10n.text("button.cancel")
        for (identifier, key) in [("check", "cleanup.columnSelect"), ("path", "cleanup.columnPath"),
                                  ("category", "cleanup.columnCategory"), ("size", "cleanup.columnSize")] {
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier))?.title = L10n.text(key)
        }
        table.setAccessibilityLabel(L10n.text("cleanup.files"))
        updateStatus()
        updateCapacity()
        updateButtons()
        table.reloadData()
    }

    private func updateCapacity() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
           let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity {
            capacityLabel.stringValue = L10n.text("cleanup.capacity", Self.bytes(Int64(available)), Self.bytes(Int64(total)))
        } else {
            capacityLabel.stringValue = L10n.text("cleanup.capacityUnknown")
        }
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private var selectedItems: [DiskCleanupItem] { items.filter { checked.contains($0.id) } }

    private static func totalBytes(_ items: [DiskCleanupItem]) -> Int64 {
        items.reduce(Int64(0)) { sum, item in
            let (value, overflow) = sum.addingReportingOverflow(item.bytes)
            return overflow ? Int64.max : value
        }
    }

    private func updateButtons() {
        table.isEnabled = !isWorking
        scanButton.isEnabled = !isWorking
        allButton.isEnabled = !isWorking && !items.isEmpty
        noneButton.isEnabled = !isWorking && !checked.isEmpty
        revealButton.isEnabled = !isWorking && table.selectedRow >= 0 && table.selectedRow < items.count
        batchButton.isEnabled = !isWorking && batchURL != nil
        moveButton.isEnabled = !isWorking && !checked.isEmpty
        cancelButton.isEnabled = isWorking
        let selection = selectedItems
        let size = Self.totalBytes(selection)
        selectionLabel.stringValue = L10n.text("cleanup.selection", selection.count, Self.bytes(size))
    }

    private func updateStatus() {
        switch status {
        case .ready: statusLabel.stringValue = L10n.text("cleanup.ready")
        case .scanning: statusLabel.stringValue = L10n.text("cleanup.scanning")
        case .moving: statusLabel.stringValue = L10n.text("cleanup.moving")
        case .cancelling: statusLabel.stringValue = L10n.text("cleanup.cancelling")
        case .scanned(let result):
            statusLabel.stringValue = L10n.text("cleanup.scanResult", result.items.count,
                                               Self.bytes(result.totalBytes), result.skippedCount)
            if result.truncated { statusLabel.stringValue += " " + L10n.text("cleanup.truncated") }
            if result.cancelled { statusLabel.stringValue += " " + L10n.text("cleanup.scanCancelled") }
            if !result.errors.isEmpty { statusLabel.stringValue += " " + L10n.text("cleanup.errors", result.errors.count) }
        case .moved(let result):
            statusLabel.stringValue = L10n.text("cleanup.moveResult", result.movedCount,
                                               Self.bytes(result.movedBytes), result.skippedCount)
            if result.cancelled { statusLabel.stringValue += " " + L10n.text("cleanup.cancelled") }
            if !result.errors.isEmpty { statusLabel.stringValue += " " + L10n.text("cleanup.errors", result.errors.count) }
        }
    }

    private func showErrors(_ errors: [String], title: String) {
        guard !errors.isEmpty, let window, window.isVisible else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text(title)
        alert.informativeText = errors.prefix(8).joined(separator: "\n")
        alert.addButton(withTitle: L10n.text("button.ok"))
        alert.beginSheetModal(for: window)
    }

    private func beginWork(_ newStatus: Status) -> DiskCleanupCancellation {
        let token = DiskCleanupCancellation()
        cancellation = token
        isWorking = true
        table.reloadData()
        status = newStatus
        updateStatus()
        progress.startAnimation(nil)
        updateButtons()
        return token
    }

    private func endWork() {
        isWorking = false
        cancellation = nil
        table.reloadData()
        progress.stopAnimation(nil)
        updateCapacity()
        updateButtons()
    }

    @objc private func scan() {
        guard !isWorking else { return }
        items = []
        checked.removeAll()
        table.reloadData()
        let token = beginWork(.scanning)
        queue.async { [self] in
            let result = cleanup.scan(cancellation: token)
            DispatchQueue.main.async { [self] in
                items = result.items.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
                checked.removeAll() // Nothing is preselected, even after rescanning.
                table.reloadData()
                status = .scanned(result)
                updateStatus()
                endWork()
                showErrors(result.errors, title: "cleanup.scanIssueTitle")
            }
        }
    }

    @objc private func selectAllFiles() {
        guard !isWorking else { return }
        checked = Set(items.map(\.id))
        table.reloadData()
        updateButtons()
    }

    @objc private func selectNoFiles() {
        guard !isWorking else { return }
        checked.removeAll()
        table.reloadData()
        updateButtons()
    }

    @objc private func toggleFile(_ sender: NSButton) {
        guard !isWorking, items.indices.contains(sender.tag) else { return }
        let id = items[sender.tag].id
        if sender.state == .on { checked.insert(id) } else { checked.remove(id) }
        updateButtons()
    }

    @objc private func revealFile() {
        guard !isWorking, items.indices.contains(table.selectedRow) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([items[table.selectedRow].url])
    }

    @objc private func openBatch() {
        guard !isWorking, let batchURL else { return }
        NSWorkspace.shared.open(batchURL)
    }

    /// Build the real confirmation without presenting it; tests can verify its safe default without moving files.
    func confirmationAlert(for selected: [DiskCleanupItem]) -> NSAlert {
        let total = Self.totalBytes(selected)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("cleanup.confirmTitle", selected.count)
        alert.informativeText = L10n.text("cleanup.confirmBody", Self.bytes(total))
        alert.addButton(withTitle: L10n.text("button.cancel"))
        alert.addButton(withTitle: L10n.text("cleanup.move"))
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        return alert
    }

    @objc private func confirmMove() {
        guard !isWorking, let window, !selectedItems.isEmpty else { return }
        let selected = selectedItems
        let generation = interactionGeneration
        let alert = confirmationAlert(for: selected)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, !self.isWorking,
                  self.interactionGeneration == generation, window.isVisible else { return }
            self.move(selected)
        }
    }

    private func move(_ selected: [DiskCleanupItem]) {
        let token = beginWork(.moving)
        queue.async { [self] in
            let result = cleanup.moveToTrash(selected, cancellation: token)
            DispatchQueue.main.async { [self] in
                batchURL = result.batchURL
                // Never reuse a stale scan after a partially completed operation.
                items = []
                checked.removeAll()
                table.reloadData()
                status = .moved(result)
                updateStatus()
                endWork()
                showErrors(result.errors, title: "cleanup.partialTitle")
            }
        }
    }

    @objc private func cancel() {
        guard isWorking else { return }
        cancelPendingWork()
        status = .cancelling
        updateStatus()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row), let identifier = tableColumn?.identifier.rawValue else { return nil }
        let item = items[row]
        if identifier == "check" {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleFile(_:)))
            button.tag = row
            button.state = checked.contains(item.id) ? .on : .off
            button.isEnabled = !isWorking
            button.setAccessibilityLabel(L10n.text("cleanup.selectFile", item.relativePath))
            return button
        }
        let label = NSTextField(labelWithString: identifier == "path" ? item.relativePath
                                  : identifier == "category" ? L10n.text("cleanup.category.\(item.category.rawValue)")
                                  : Self.bytes(item.bytes))
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = item.url.path
        return label
    }
}
