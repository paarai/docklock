import AppKit

/// Separate window for explicit permanent deletion of rebuildable developer caches.
final class DeveloperCleanupWindowController: NSWindowController, NSWindowDelegate,
                                               NSTableViewDataSource, NSTableViewDelegate {
    private let cleanup: DeveloperCleanup
    private let queue = DispatchQueue(label: "com.docklock.developer-cleanup", qos: .utility)
    private var cancellation: DiskCleanupCancellation?
    private var isWorking = false
    private var items: [DeveloperCleanupItem] = []
    private var checked = Set<String>()
    private var expandedSections = Set<DeveloperCleanupSection>()
    private var errorDetails: [String] = []

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let excludedLabel = NSTextField(wrappingLabelWithString: "")
    private let selectionLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let table = NSTableView()
    private let scanButton = NSButton()
    private let deleteButton = NSButton()
    private let cancelButton = NSButton()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let legendLabel = NSTextField(wrappingLabelWithString: "")

    init(cleanup: DeveloperCleanup = DeveloperCleanup()) {
        self.cleanup = cleanup
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 520)
        window.backgroundColor = DockDesign.canvas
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
        cancellation?.cancel()
    }

    func windowWillClose(_ notification: Notification) { cancelPendingWork() }

    private func buildInterface() {
        guard let content = window?.contentView else { return }
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = DockDesign.text
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = DockDesign.muted
        subtitleLabel.maximumNumberOfLines = 3
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = DockDesign.text
        statusLabel.maximumNumberOfLines = 3
        excludedLabel.font = .systemFont(ofSize: 11)
        excludedLabel.textColor = DockDesign.muted
        excludedLabel.maximumNumberOfLines = 2
        selectionLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        selectionLabel.textColor = DockDesign.text
        emptyLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        emptyLabel.textColor = DockDesign.muted
        emptyLabel.alignment = .center
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        // The primary view shows categories and size, not filesystem terminology.
        for (identifier, width) in [("check", 60.0), ("path", 540.0), ("size", 100.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.width = width
            column.minWidth = identifier == "path" ? 260 : width
            column.maxWidth = identifier == "path" ? 2000 : width + 30
            column.resizingMask = identifier == "path" ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(column)
        }
        table.tableColumns[0].title = L10n.text("cleanup.columnSelect")
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 56
        table.usesAlternatingRowBackgroundColors = false
        table.headerView = nil
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.setAccessibilityLabel(L10n.text("developer.title"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let preview = NSView()
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(scroll)
        preview.addSubview(emptyLabel)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: preview.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 190),
            emptyLabel.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
        ])

        for button in [scanButton, deleteButton, cancelButton] {
            button.bezelStyle = .rounded
            button.target = self
        }
        DockDesign.apply(primary: scanButton)
        DockDesign.apply(primary: deleteButton)
        DockDesign.apply(secondary: cancelButton)
        scanButton.action = #selector(scan)
        deleteButton.action = #selector(confirmDelete)
        cancelButton.action = #selector(cancel)
        deleteButton.keyEquivalent = ""

        let toolbar = NSStackView(views: [scanButton, NSView(), deleteButton, cancelButton])
        toolbar.spacing = 8
        let statusRow = NSStackView(views: [progress, statusLabel])
        statusRow.alignment = .centerY
        statusRow.spacing = 8
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        legendLabel.font = .systemFont(ofSize: 11)
        legendLabel.textColor = DockDesign.muted
        legendLabel.maximumNumberOfLines = 2
        legendLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = DockDesign.card([titleLabel, subtitleLabel, legendLabel, statusRow, toolbar, excludedLabel], spacing: 10,
                                     inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        let review = DockDesign.card([selectionLabel, preview], spacing: 10,
                                     inset: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        let stack = NSStackView(views: [header, review])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [header, review] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
    }

    func refreshLocalization() {
        window?.title = L10n.text("developer.title")
        titleLabel.stringValue = L10n.text("developer.title")
        subtitleLabel.stringValue = L10n.text("developer.subtitle")
        excludedLabel.stringValue = L10n.text("developer.excluded")
        legendLabel.stringValue = L10n.text("developer.sectionLegend")
        table.setAccessibilityLabel(L10n.text("developer.title"))
        scanButton.title = isWorking ? L10n.text("developer.scanning") : L10n.text("developer.scan")
        deleteButton.title = L10n.text("developer.delete")
        cancelButton.title = L10n.text("developer.cancel")
        let columns = [("check", "cleanup.columnSelect"), ("path", "developer.columnCache"), ("kind", "developer.columnKind"),
                       ("files", "developer.columnFiles"), ("size", "developer.columnSize")]
        for (identifier, key) in columns {
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier))?.title = L10n.text(key)
        }
        updateUI()
    }

    private func updateUI() {
        let selected = items.filter { checked.contains($0.id) }
        let bytes = selected.reduce(Int64(0)) { DeveloperCleanup.adding($0, $1.bytes) }
        selectionLabel.stringValue = selected.isEmpty
            ? L10n.text(items.isEmpty ? "developer.ready" : "developer.chooseCategory")
            : L10n.text("developer.selection", selected.count, Self.bytes(bytes))
        scanButton.isEnabled = !isWorking
        cancelButton.isEnabled = isWorking
        deleteButton.isEnabled = !isWorking && !selected.isEmpty
        table.isEnabled = !isWorking
        progress.isHidden = !isWorking
        if isWorking { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        emptyLabel.isHidden = !items.isEmpty
        if items.isEmpty && !isWorking && statusLabel.stringValue == L10n.text("developer.ready") {
            emptyLabel.stringValue = L10n.text("developer.empty")
        }
        table.reloadData()
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func beginWork() -> DiskCleanupCancellation {
        let token = DiskCleanupCancellation()
        cancellation = token
        isWorking = true
        updateUI()
        return token
    }

    private func endWork() {
        isWorking = false
        cancellation = nil
        updateUI()
    }

    /// Starts the same read-only scan path in an isolated test without touching the desktop.
    func beginScanForTests() { scan() }

    /// Offscreen preview/test hook: inject an already built result without any filesystem access.
    func installPreviewForTests(_ report: DeveloperCleanupScan) {
        items = report.items
        checked.removeAll()
        expandedSections.removeAll()
        statusLabel.stringValue = L10n.text("developer.scanResult", report.items.count,
            Self.bytes(report.totalBytes), report.items.reduce(0) { $0 + $1.fileCount }, report.skippedCount)
        updateUI()
    }

    func previewTableView() -> NSTableView { table }

    @objc private func scan() {
        guard !isWorking else { return }
        checked.removeAll()
        errorDetails = []
        statusLabel.stringValue = L10n.text("developer.scanning")
        let token = beginWork()
        queue.async { [self] in
            let result = cleanup.scan(cancellation: token)
            DispatchQueue.main.async { [self] in
                items = result.items
                errorDetails = result.errors
                var message = result.items.isEmpty ? L10n.text("developer.empty")
                    : L10n.text("developer.scanResult", result.items.count, Self.bytes(result.totalBytes),
                                result.items.reduce(0) { $0 + $1.fileCount }, result.skippedCount)
                if result.permissionDeniedCount > 0 { message += " " + L10n.text("developer.permission", result.permissionDeniedCount) }
                if result.truncated { message += " " + L10n.text("developer.truncated") }
                if result.cancelled { message += " " + L10n.text("developer.cancelled") }
                if !result.errors.isEmpty { message += " " + L10n.text("developer.errors", result.errors.count) }
                expandedSections.removeAll()
                statusLabel.stringValue = message
                endWork()
            }
        }
    }

    func confirmationAlert(for selected: [DeveloperCleanupItem]) -> NSAlert {
        let bytes = selected.reduce(Int64(0)) { DeveloperCleanup.adding($0, $1.bytes) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("developer.confirmTitle", Self.bytes(bytes))
        alert.informativeText = L10n.text("developer.confirmBody")
        alert.addButton(withTitle: L10n.text("developer.cancel"))
        alert.addButton(withTitle: L10n.text("developer.delete"))
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        let checkbox = NSButton(checkboxWithTitle: L10n.text("developer.confirmCheckbox"), target: nil, action: nil)
        checkbox.state = .off
        alert.accessoryView = checkbox
        alert.buttons.forEach { $0.toolTip = L10n.text("developer.confirmCheckbox") }
        return alert
    }

    @objc private func confirmDelete() {
        guard !isWorking, let window, !checked.isEmpty else { return }
        let selected = items.filter { checked.contains($0.id) }
        let generation = UUID()
        interactionGeneration = generation
        let alert = confirmationAlert(for: selected)
        guard let checkbox = alert.accessoryView as? NSButton else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, checkbox.state == .on,
                  let self, !self.isWorking, self.interactionGeneration == generation, window.isVisible else { return }
            self.delete(selected)
        }
    }

    private var interactionGeneration = UUID()

    private var displayedRows: [(section: DeveloperCleanupSection, item: DeveloperCleanupItem?)] {
        var result: [(section: DeveloperCleanupSection, item: DeveloperCleanupItem?)] = []
        for section in DeveloperCleanupSection.allCases {
            let matching = items.filter { $0.kind.section == section }
            guard !matching.isEmpty else { continue }
            result.append((section, nil))
            if expandedSections.contains(section) {
                result.append(contentsOf: matching.map { (section, Optional($0)) })
            }
        }
        return result
    }

    private func delete(_ selected: [DeveloperCleanupItem]) {
        statusLabel.stringValue = L10n.text("developer.deleteRunning")
        let token = beginWork()
        queue.async { [self] in
            let result = cleanup.delete(selected, cancellation: token)
            DispatchQueue.main.async { [self] in
                items.removeAll()
                checked.removeAll()
                expandedSections.removeAll()
                errorDetails = result.errors
                var message = L10n.text("developer.deleteResult", result.deletedCount, Self.bytes(result.deletedBytes), result.skippedCount)
                if result.cancelled { message += " " + L10n.text("developer.cancelled") }
                if !result.errors.isEmpty { message += " " + L10n.text("developer.errors", result.errors.count) }
                statusLabel.stringValue = message
                endWork()
            }
        }
    }

    @objc private func cancel() {
        guard isWorking else { return }
        cancelPendingWork()
        statusLabel.stringValue = L10n.text("developer.cancelling")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayedRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let rows = displayedRows
        guard rows.indices.contains(row), let identifier = tableColumn?.identifier.rawValue else { return nil }
        let (section, maybeItem) = rows[row]
        if maybeItem == nil {
            if identifier == "check" {
                let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleCategory(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(section.rawValue)
                let targets = items.filter { $0.kind.section == section }.map(\.id)
                let selected = targets.filter { checked.contains($0) }.count
                button.allowsMixedState = true
                button.state = selected == targets.count ? .on : selected == 0 ? .off : .mixed
                button.isEnabled = !isWorking
                button.setAccessibilityLabel(L10n.text("developer.section.\(section.rawValue)"))
                return button
            }
            if identifier == "path" {
                let button = NSButton(title: (expandedSections.contains(section) ? "▾  " : "▸  ") + L10n.text("developer.section.\(section.rawValue)"), target: self, action: #selector(toggleSection(_:)))
                button.tag = row
                button.isBordered = false
                button.alignment = .left
                button.font = .systemFont(ofSize: 13, weight: .semibold)
                button.toolTip = L10n.text("developer.sectionHint")
                let description = NSTextField(labelWithString: L10n.text("developer.sectionDescription.\(section.rawValue)"))
                description.font = .systemFont(ofSize: 11)
                description.textColor = DockDesign.muted
                description.lineBreakMode = .byTruncatingTail
                let stack = NSStackView(views: [button, description])
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 2
                return stack
            }
            if identifier == "size" {
                let size = items.filter { $0.kind.section == section }.reduce(Int64(0)) { DeveloperCleanup.adding($0, $1.bytes) }
                let label = NSTextField(labelWithString: Self.bytes(size))
                label.font = .systemFont(ofSize: 12, weight: .semibold)
                label.alignment = .right
                return label
            }
            return NSTextField(labelWithString: identifier == "check" ? "" : "—")
        }
        let item = maybeItem!
        if identifier == "check" {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
            button.tag = row
            button.state = checked.contains(item.id) ? .on : .off
            button.isEnabled = !isWorking
            button.setAccessibilityLabel(item.relativePath)
            return button
        }
        let label = NSTextField(labelWithString: identifier == "path" ? "    " + item.relativePath
                                   : identifier == "kind" ? L10n.text("developer.kind.\(item.kind.rawValue)")
                                   : identifier == "files" ? String(item.fileCount)
                                   : Self.bytes(item.bytes))
        label.font = .systemFont(ofSize: 12, weight: identifier == "path" ? .medium : .regular)
        if identifier == "size" || identifier == "files" { label.alignment = .right }
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = item.url.path
        return label
    }

    @objc private func toggle(_ sender: NSButton) {
        let rows = displayedRows
        guard !isWorking, rows.indices.contains(sender.tag), let item = rows[sender.tag].item else { return }
        if checked.contains(item.id) { checked.remove(item.id) } else { checked.insert(item.id) }
        updateUI()
    }

    @objc private func toggleCategory(_ sender: NSButton) {
        guard !isWorking, let raw = sender.identifier?.rawValue,
              let section = DeveloperCleanupSection(rawValue: raw) else { return }
        let targets = items.filter { $0.kind.section == section }.map(\.id)
        if targets.allSatisfy({ checked.contains($0) }) { checked.subtract(targets) } else { checked.formUnion(targets) }
        updateUI()
    }

    @objc private func toggleSection(_ sender: NSButton) {
        let rows = displayedRows
        guard !isWorking, rows.indices.contains(sender.tag) else { return }
        let section = rows[sender.tag].section
        if expandedSections.contains(section) { expandedSections.remove(section) } else { expandedSections.insert(section) }
        updateUI()
    }
}
