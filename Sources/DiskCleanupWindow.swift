import AppKit

/// Presentation only: grouping never authorizes a directory move or changes scan candidates.
struct DiskCleanupGroup {
    let path: String
    let items: [DiskCleanupItem]
    var bytes: Int64 {
        items.reduce(0) { sum, item in
            let (value, overflow) = sum.addingReportingOverflow(item.bytes)
            return overflow ? Int64.max : value
        }
    }
    var risk: DiskCleanupRisk { items.map(\.risk).max(by: { $0.rawValue < $1.rawValue }) ?? .excluded }
    var url: URL {
        var url = items[0].url
        for _ in 0..<(items[0].relativePath.split(separator: "/").count - path.split(separator: "/").count) {
            url.deleteLastPathComponent()
        }
        return url
    }
    static func make(_ items: [DiskCleanupItem]) -> [DiskCleanupGroup] {
        let buckets = Dictionary(grouping: items) { item -> String in
            let parent = (item.relativePath as NSString).deletingLastPathComponent
            guard let root = DiskCleanupPolicy.roots(for: .userApproved).first(where: {
                $0.category == item.category && item.relativePath.hasPrefix($0.relativePath + "/")
            }) else { return parent }
            let parts = parent.split(separator: "/")
            let count = root.relativePath.split(separator: "/").count
            return parts.prefix(count + 1).joined(separator: "/")
        }
        return buckets.map { DiskCleanupGroup(path: $0.key, items: $0.value.sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }) }.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }
}

/// Preview first. Merely opening this window never scans, moves, or deletes files.
final class DiskCleanupWindowController: NSWindowController, NSWindowDelegate,
                                          NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let cleanup: DiskCleanup
    private let queue = DispatchQueue(label: "com.docklock.disk-cleanup", qos: .utility)
    private var cancellation: DiskCleanupCancellation?
    private var isWorking = false
    private var items: [DiskCleanupItem] = []
    private var groups: [DiskCleanupGroup] = []
    private enum Row { case group(Int), file(DiskCleanupItem, group: Int) }
    private var rows: [Row] = []
    private var expanded = Set<String>()
    private var checked = Set<String>()
    private var batchURL: URL?
    private var interactionGeneration = UUID()
    private var scanScope = DiskCleanupScope.lowRisk
    private let scopePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let tiersButton = NSButton()
    private enum Status {
        case ready, scanning, moving, cancelling
        case scanned(DiskCleanupScan)
        case moved(DiskCleanupResult)
    }
    private var status = Status.ready

    private let capacityLabel = NSTextField(labelWithString: "")
    private let scopeLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let issueLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionButton = NSButton()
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
    private let titleLabel = NSTextField(labelWithString: "")
    private let stepLabels = (0..<3).map { _ in NSTextField(labelWithString: "") }
    private var stepCards = (0..<3).map { _ in NSView() }
    private let reviewLabel = NSTextField(labelWithString: "")
    private let reviewHint = NSTextField(wrappingLabelWithString: "")
    private let safetyLabel = NSTextField(wrappingLabelWithString: "")
    private let hiddenSelectionLabel = NSTextField(wrappingLabelWithString: "")
    private let searchField = NSSearchField()
    private let clearFilterButton = NSButton()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyDetail = NSTextField(wrappingLabelWithString: "")
    private let emptyState = NSStackView()

    // Match the app's explicit language choice and its existing system-language fallback.
    private static func text(_ chinese: String, _ english: String) -> String {
        L10n.resolvedLanguage == .simplifiedChinese ? chinese : english
    }

    private var filter: String { searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func visibleItems(in group: DiskCleanupGroup) -> [DiskCleanupItem] {
        guard !filter.isEmpty else { return group.items }
        return group.items.filter { $0.relativePath.localizedStandardContains(filter) }
    }

    init(cleanup: DiskCleanup = DiskCleanup()) {
        self.cleanup = cleanup
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 680)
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
        interactionGeneration = UUID() // Invalidate an outstanding confirmation, including close/reopen.
        cancellation?.cancel()
    }

    func windowWillClose(_ notification: Notification) { cancelPendingWork() }

    private func buildInterface() {
        guard let content = window?.contentView else { return }
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = DockDesign.text
        capacityLabel.font = .systemFont(ofSize: 11, weight: .medium)
        capacityLabel.textColor = DockDesign.muted
        reviewLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        reviewLabel.textColor = DockDesign.text
        reviewHint.font = .systemFont(ofSize: 12)
        reviewHint.textColor = DockDesign.muted
        safetyLabel.font = .systemFont(ofSize: 11)
        safetyLabel.textColor = DockDesign.muted
        hiddenSelectionLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hiddenSelectionLabel.textColor = DockDesign.muted
        selectionLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        selectionLabel.textColor = DockDesign.text
        for label in stepLabels { label.font = .systemFont(ofSize: 12, weight: .semibold) }
        scopeLabel.textColor = DockDesign.muted
        scopeLabel.font = .systemFont(ofSize: 12)
        issueLabel.textColor = DockDesign.muted
        issueLabel.font = .systemFont(ofSize: 12)
        issueLabel.maximumNumberOfLines = 3
        statusLabel.maximumNumberOfLines = 3
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        for (identifier, width) in [("check", 50.0), ("path", 330.0), ("count", 65.0), ("category", 90.0), ("risk", 145.0), ("size", 100.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.width = width
            column.minWidth = identifier == "path" ? 250 : width
            column.maxWidth = identifier == "path" ? 2000 : width + 30
            column.resizingMask = identifier == "path" ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 36
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.target = self
        table.doubleAction = #selector(toggleExpanded)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        emptyTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        emptyTitle.textColor = DockDesign.text
        emptyDetail.font = .systemFont(ofSize: 12)
        emptyDetail.textColor = DockDesign.muted
        emptyDetail.alignment = .center
        emptyDetail.maximumNumberOfLines = 4
        emptyState.orientation = .vertical
        emptyState.alignment = .centerX
        emptyState.spacing = 8
        emptyState.addArrangedSubview(emptyTitle)
        emptyState.addArrangedSubview(emptyDetail)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        let preview = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(scroll)
        preview.addSubview(emptyState)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: preview.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
            emptyState.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: preview.centerYAnchor, constant: 12),
            emptyState.widthAnchor.constraint(lessThanOrEqualTo: preview.widthAnchor, constant: -60),
            emptyDetail.widthAnchor.constraint(lessThanOrEqualToConstant: 540),
        ])

        for button in [scanButton, allButton, noneButton, revealButton, batchButton, moveButton, cancelButton, tiersButton, permissionButton, clearFilterButton] {
            button.bezelStyle = .rounded
            button.target = self
        }
        DockDesign.apply(primary: scanButton)
        DockDesign.apply(primary: allButton)
        DockDesign.apply(primary: moveButton)
        for button in [noneButton, revealButton, batchButton, cancelButton, tiersButton, permissionButton, clearFilterButton] {
            DockDesign.apply(secondary: button)
        }
        scanButton.action = #selector(scan)
        allButton.action = #selector(selectAllFiles)
        noneButton.action = #selector(selectNoFiles)
        revealButton.action = #selector(revealFile)
        batchButton.action = #selector(openBatch)
        moveButton.action = #selector(confirmMove)
        cancelButton.action = #selector(cancel)
        tiersButton.action = #selector(showTiers)
        permissionButton.action = #selector(openPermissionSettings)
        clearFilterButton.action = #selector(clearFilter)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        scopePicker.target = self
        scopePicker.action = #selector(changeScope)
        // Moving files is deliberately not the default Return-key action.
        moveButton.keyEquivalent = ""

        let toolbar = NSStackView(views: [allButton, noneButton, revealButton, NSView(), searchField])
        toolbar.spacing = 8
        searchField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        searchField.focusRingType = .none
        let heading = NSStackView(views: [titleLabel, NSView(), capacityLabel])
        for (index, label) in stepLabels.enumerated() {
            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 8
            label.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
                label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
                label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
                pill.heightAnchor.constraint(equalToConstant: 30),
            ])
            stepCards[index] = pill
        }
        let steps = NSStackView(views: stepCards)
        steps.distribution = .fillEqually
        steps.spacing = 10
        let scopeRow = NSStackView(views: [scopePicker, tiersButton, NSView(), scanButton])
        scopeRow.spacing = 12
        let statusRow = NSStackView(views: [progress, statusLabel])
        statusRow.alignment = .centerY
        statusRow.spacing = 8
        let issueRow = NSStackView(views: [issueLabel, permissionButton])
        issueRow.spacing = 12
        issueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let selectionRow = NSStackView(views: [selectionLabel, NSView()])
        let hiddenRow = NSStackView(views: [hiddenSelectionLabel, clearFilterButton, NSView()])
        hiddenRow.spacing = 8
        let footer = NSStackView(views: [safetyLabel, NSView(), batchButton, cancelButton, moveButton])
        footer.spacing = 8
        safetyLabel.maximumNumberOfLines = 2
        safetyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = DockDesign.card([heading, steps, scopeLabel, scopeRow], spacing: 10,
                                     inset: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        let review = DockDesign.card([reviewLabel, reviewHint, toolbar, preview, statusRow, issueRow], spacing: 10,
                                     inset: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        let summary = DockDesign.card([selectionRow, hiddenRow, footer], spacing: 6,
                                      inset: NSEdgeInsets(top: 17, left: 16, bottom: 17, right: 16))
        let stack = NSStackView(views: [header, review, summary])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for view in [header, review, summary] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        header.setContentHuggingPriority(.required, for: .vertical)
        summary.setContentHuggingPriority(.required, for: .vertical)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        selectionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
    }

    func refreshLocalization() {
        window?.title = L10n.text("cleanup.title")
        titleLabel.stringValue = L10n.text("cleanup.title")
        stepLabels[0].stringValue = Self.text("1  扫描预览", "1  Scan preview")
        stepLabels[1].stringValue = Self.text("2  检查并选择", "2  Review & select")
        stepLabels[2].stringValue = Self.text("3  确认移入废纸篓", "3  Confirm move to Trash")
        reviewLabel.stringValue = Self.text("检查候选文件", "Review candidates")
        reviewHint.stringValue = Self.text("点击目录箭头展开文件。默认不选中；三级下载文件必须逐项勾选。", "Click a directory arrow to inspect files. Nothing is preselected; level 3 downloads require individual selection.")
        safetyLabel.stringValue = Self.text("下一步会再次确认，不会永久删除。清空废纸篓后才释放空间。", "The next step asks for confirmation. Nothing is permanently deleted; space is released only after emptying Trash.")
        searchField.placeholderString = Self.text("搜索目录或文件路径", "Search directory or file path")
        searchField.setAccessibilityLabel(Self.text("筛选候选文件路径", "Filter candidate file paths"))
        clearFilterButton.title = Self.text("清除筛选", "Clear filter")
        scopeLabel.stringValue = L10n.text("cleanup.scope")
        scanButton.title = L10n.text("cleanup.scan")
        allButton.title = L10n.text("cleanup.selectAll")
        noneButton.title = L10n.text("cleanup.selectNone")
        revealButton.title = L10n.text("cleanup.reveal")
        batchButton.title = L10n.text("cleanup.openBatch")
        moveButton.title = L10n.text("cleanup.move")
        cancelButton.title = L10n.text("button.cancel")
        tiersButton.title = L10n.text("cleanup.tiers")
        permissionButton.title = L10n.text("cleanup.permissions")
        scopePicker.removeAllItems()
        for scope in DiskCleanupScope.allCases {
            scopePicker.addItem(withTitle: L10n.text("cleanup.scope.\(scope.rawValue)"))
            scopePicker.lastItem?.tag = scope.rawValue
        }
        scopePicker.selectItem(withTag: scanScope.rawValue)
        scopePicker.setAccessibilityLabel(L10n.text("cleanup.scopePicker"))
        for (identifier, key) in [("check", "cleanup.columnSelect"), ("path", "cleanup.columnPath"), ("count", "cleanup.columnCount"),
                                  ("category", "cleanup.columnCategory"), ("risk", "cleanup.columnRisk"), ("size", "cleanup.columnSize")] {
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier))?.title = L10n.text(key)
        }
        table.setAccessibilityLabel(L10n.text("cleanup.files"))
        allButton.toolTip = Self.text("只选择当前筛选匹配的一级、二级文件；不会选择三级下载。", "Select matching level 1–2 files only. Level 3 downloads are never bulk selected.")
        noneButton.toolTip = Self.text("取消所有选中项，包括被筛选隐藏的文件。", "Deselect all files, including those hidden by the filter.")
        moveButton.toolTip = Self.text("检查所有选中项后，打开移入废纸篓确认。", "Review all selected files, then open the move-to-Trash confirmation.")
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
        scopePicker.isEnabled = !isWorking
        searchField.isEnabled = !isWorking && !items.isEmpty
        tiersButton.isEnabled = !isWorking
        scanButton.isEnabled = !isWorking
        allButton.isEnabled = !isWorking && groups.flatMap { visibleItems(in: $0) }.contains {
            $0.risk.rawValue < DiskCleanupRisk.userApproved.rawValue && !checked.contains($0.id)
        }
        noneButton.isEnabled = !isWorking && !checked.isEmpty
        revealButton.isEnabled = !isWorking && rows.indices.contains(table.selectedRow)
        permissionButton.isEnabled = !isWorking
        batchButton.isEnabled = !isWorking && batchURL != nil
        moveButton.isEnabled = !isWorking && !checked.isEmpty
        if case .cancelling = status { cancelButton.isEnabled = false }
        else { cancelButton.isEnabled = isWorking }
        let selection = selectedItems
        let size = Self.totalBytes(selection)
        selectionLabel.stringValue = L10n.text("cleanup.selection", selection.count, Self.bytes(size))
        let visibleIDs = Set(groups.flatMap { visibleItems(in: $0) }.map(\.id))
        reviewLabel.stringValue = filter.isEmpty ? Self.text("检查候选文件", "Review candidates")
            : Self.text("匹配文件：\(visibleIDs.count) / \(items.count)", "Matching files: \(visibleIDs.count) / \(items.count)")
        let hidden = selection.filter { !visibleIDs.contains($0.id) }.count
        hiddenSelectionLabel.stringValue = hidden > 0
            ? Self.text("其中 \(hidden) 项被筛选隐藏；确认操作仍包含它们。", "\(hidden) selected files are hidden by the filter; confirmation still includes them.")
            : Self.text("扫描与筛选不会自动勾选文件。", "Scanning and filtering never select files automatically.")
        clearFilterButton.isHidden = filter.isEmpty
        clearFilterButton.isEnabled = !isWorking
        let activeStep: Int
        switch status {
        case .ready, .scanning: activeStep = 0
        case .moving, .moved: activeStep = 2
        case .cancelling: activeStep = checked.isEmpty ? 0 : 2
        case .scanned: activeStep = checked.isEmpty ? 1 : 2
        }
        for (index, label) in stepLabels.enumerated() {
            label.textColor = index == activeStep ? DockDesign.accent : DockDesign.muted
            stepCards[index].layer?.backgroundColor = (index == activeStep ? DockDesign.accentSoft : DockDesign.surfaceSoft).cgColor
        }
        updateEmptyState()
    }

    private func updateEmptyState() {
        emptyState.isHidden = !rows.isEmpty
        guard rows.isEmpty else { return }
        switch status {
        case .ready:
            emptyTitle.stringValue = Self.text("先扫描，再决定", "Scan first. Decide later.")
            emptyDetail.stringValue = Self.text("选择风险范围并点击「扫描」。只生成预览，不会自动选中或移动文件。", "Choose a risk scope and click Scan. This creates a preview only; no files are selected or moved automatically.")
        case .scanning:
            emptyTitle.stringValue = Self.text("正在准备候选列表…", "Preparing your preview…")
            emptyDetail.stringValue = Self.text("扫描完成后可逐项检查。你可以取消扫描；不会移动任何文件。", "Review the candidates when scanning finishes. You can cancel this scan; no files are moved.")
        case .cancelling:
            emptyTitle.stringValue = Self.text("正在停止…", "Stopping…")
            emptyDetail.stringValue = L10n.text("cleanup.cancelling")
        case .moving:
            emptyTitle.stringValue = L10n.text("cleanup.moving")
            emptyDetail.stringValue = Self.text("取消会停止后续操作，已完成的移动不会撤销。", "Cancelling stops further work; completed moves are not undone.")
        case .moved:
            emptyTitle.stringValue = Self.text("操作已结束", "Operation finished")
            emptyDetail.stringValue = Self.text("检查下方结果与恢复目录。需要继续清理时，请重新扫描以获取最新预览。", "Review the result and recovery folder below. Scan again for a fresh preview before further cleanup.")
        case .scanned(let result):
            if !items.isEmpty {
                emptyTitle.stringValue = Self.text("没有匹配的路径", "No matching paths")
                emptyDetail.stringValue = Self.text("尝试其他关键词或清除筛选。已选文件仍保留，摘要会显示隐藏项。", "Try another search or clear the filter. Selections are retained; the summary shows hidden selected files.")
            } else if result.cancelled || result.truncated || result.permissionDeniedCount > 0 || !result.errors.isEmpty {
                emptyTitle.stringValue = Self.text("预览尚不完整", "Preview is incomplete")
                emptyDetail.stringValue = Self.text("当前没有可检查的文件。请查看下方扫描反馈；处理访问问题或重新扫描。", "There are no candidates to review yet. Check the scan feedback below, address access issues, or scan again.")
            } else {
                emptyTitle.stringValue = Self.text("此范围没有候选文件", "No candidates in this scope")
                emptyDetail.stringValue = Self.text("未发现符合当前规则的旧文件，不代表整个磁盘没有可清理内容。可检查风险范围后重新扫描。", "No old files match the current rules. This is not a claim that the entire disk is clean. Review the risk scope if you wish to scan again.")
            }
        }
    }

    private func updateStatus() {
        issueLabel.stringValue = ""
        issueLabel.isHidden = true
        permissionButton.isHidden = true
        switch status {
        case .ready: statusLabel.stringValue = L10n.text("cleanup.ready")
        case .scanning: statusLabel.stringValue = L10n.text("cleanup.scanning")
        case .moving: statusLabel.stringValue = L10n.text("cleanup.moving")
        case .cancelling: statusLabel.stringValue = L10n.text("cleanup.cancelling")
        case .scanned(let result):
            statusLabel.stringValue = L10n.text("cleanup.groupResult", groups.count, result.items.count,
                                                Self.bytes(result.totalBytes), result.skippedCount)
            if result.truncated { statusLabel.stringValue += " " + L10n.text("cleanup.truncated") }
            if result.cancelled { statusLabel.stringValue += " " + L10n.text("cleanup.scanCancelled") }
            if result.permissionDeniedCount > 0 {
                issueLabel.stringValue = L10n.text("cleanup.permissionSummary", result.permissionDeniedCount)
                permissionButton.isHidden = false
            } else if !result.errors.isEmpty {
                issueLabel.stringValue = L10n.text("cleanup.issueSummary", result.errors.count)
            }
        case .moved(let result):
            statusLabel.stringValue = L10n.text("cleanup.moveResult", result.movedCount,
                                               Self.bytes(result.movedBytes), result.skippedCount)
            if result.cancelled { statusLabel.stringValue += " " + L10n.text("cleanup.cancelled") }
            if !result.errors.isEmpty { issueLabel.stringValue = L10n.text("cleanup.moveIssueSummary", result.errors.count) }
        }
        issueLabel.isHidden = issueLabel.stringValue.isEmpty
    }

    @objc private func openPermissionSettings() {
        guard !isWorking, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    private func rebuildRows() {
        rows = groups.indices.flatMap { index -> [Row] in
            let visible = visibleItems(in: groups[index])
            guard !visible.isEmpty else { return [] }
            return [.group(index)] + (expanded.contains(groups[index].path) || !filter.isEmpty
                ? visible.map { Row.file($0, group: index) } : [])
        }
        table.deselectAll(nil) // A changed projection must never reveal the formerly selected row's new occupant.
        table.reloadData()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !isWorking, notification.object as? NSSearchField === searchField else { return }
        rebuildRows()
        updateButtons()
    }

    @objc private func clearFilter() {
        guard !isWorking else { return }
        searchField.stringValue = ""
        rebuildRows()
        updateButtons()
    }

    private func resetPreview() {
        items = []; groups = []; rows = []; expanded.removeAll(); checked.removeAll()
        searchField.stringValue = ""
        table.reloadData()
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
        resetPreview()
        let token = beginWork(.scanning)
        let requestedScope = scanScope
        queue.async { [self] in
            let result = cleanup.scan(cancellation: token, scope: requestedScope)
            DispatchQueue.main.async { [self] in
                items = result.items.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
                groups = DiskCleanupGroup.make(items)
                checked.removeAll() // Nothing is preselected, even after rescanning.
                rebuildRows()
                status = .scanned(result)
                updateStatus()
                endWork()
            }
        }
    }

    /// Scope changes clear the preview. Level 3 requires a separate opt-in before even scanning Downloads.
    @objc private func changeScope() {
        guard !isWorking, let requested = DiskCleanupScope(rawValue: scopePicker.selectedTag()), requested != scanScope else { return }
        let previous = scanScope
        scopePicker.selectItem(withTag: previous.rawValue)
        if requested != .userApproved {
            applyScope(requested)
            return
        }
        guard let window else { return }
        let generation = interactionGeneration
        let alert = scopeConsentAlert()
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, !self.isWorking,
                  self.interactionGeneration == generation, window.isVisible else { return }
            self.applyScope(requested)
        }
    }

    private func applyScope(_ scope: DiskCleanupScope) {
        scanScope = scope
        interactionGeneration = UUID()
        resetPreview()
        status = .ready
        scopePicker.selectItem(withTag: scope.rawValue)
        table.reloadData()
        updateStatus()
        updateButtons()
    }

    func scopeConsentAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("cleanup.scopeConsentTitle")
        alert.informativeText = L10n.text("cleanup.scopeConsentBody")
        alert.addButton(withTitle: L10n.text("button.cancel"))
        alert.addButton(withTitle: L10n.text("cleanup.allowScope"))
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        return alert
    }

    @objc private func showTiers() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("cleanup.tiers")
        alert.informativeText = L10n.text("cleanup.tiersBody")
        alert.addButton(withTitle: L10n.text("button.ok"))
        alert.beginSheetModal(for: window)
    }

    @objc private func selectAllFiles() {
        guard !isWorking else { return }
        // Bulk selection never silently selects level 3. Those items must be checked individually.
        checked.formUnion(groups.flatMap { visibleItems(in: $0) }
            .filter { $0.risk.rawValue < DiskCleanupRisk.userApproved.rawValue }.map(\.id))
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
        guard !isWorking, rows.indices.contains(sender.tag) else { return }
        let targets: [DiskCleanupItem]
        switch rows[sender.tag] {
        case .file(let item, _): targets = [item]
        case .group(let index):
            guard groups[index].risk.rawValue < DiskCleanupRisk.userApproved.rawValue else { return }
            targets = visibleItems(in: groups[index])
        }
        // AppKit cycles three-state checkboxes through mixed; derive intent from the model instead.
        if targets.allSatisfy({ checked.contains($0.id) }) { checked.subtract(targets.map(\.id)) }
        else { checked.formUnion(targets.map(\.id)) }
        table.reloadData()
        updateButtons()
    }

    @objc private func toggleExpanded(_ sender: Any?) {
        let row = (sender as? NSButton)?.tag ?? table.clickedRow
        guard !isWorking, filter.isEmpty, rows.indices.contains(row), case .group(let index) = rows[row] else { return }
        let path = groups[index].path
        if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
        rebuildRows()
        updateButtons()
    }

    @objc private func revealFile() {
        guard !isWorking, rows.indices.contains(table.selectedRow) else { return }
        let url: URL
        switch rows[table.selectedRow] {
        case .group(let index): url = groups[index].url
        case .file(let item, _): url = item.url
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
        let highest = selected.map(\.risk.rawValue).max() ?? 1
        alert.informativeText += "\n\n" + L10n.text("cleanup.highestRisk", L10n.text("cleanup.risk.\(highest)"))
        if selected.contains(where: { $0.risk == .lowRisk }) {
            alert.informativeText += "\n" + L10n.text("cleanup.lowRiskWarning")
        }
        if selected.contains(where: { $0.risk == .userApproved }) {
            alert.informativeText += "\n" + L10n.text("cleanup.userApprovedWarning")
        }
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
        let visibleIDs = Set(groups.flatMap { visibleItems(in: $0) }.map(\.id))
        let hidden = selected.filter { !visibleIDs.contains($0.id) }.count
        if hidden > 0 {
            alert.informativeText += "\n\n" + Self.text("此确认包含 \(hidden) 个被搜索筛选隐藏的已选文件。取消并清除筛选可先检查完整选择。", "This confirmation includes \(hidden) selected files hidden by the search filter. Cancel and clear the filter to review the full selection first.")
        }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, !self.isWorking,
                  self.interactionGeneration == generation, window.isVisible else { return }
            self.move(selected, allowUserApproved: selected.contains { $0.risk == .userApproved })
        }
    }

    private func move(_ selected: [DiskCleanupItem], allowUserApproved: Bool) {
        let token = beginWork(.moving)
        queue.async { [self] in
            let result = cleanup.moveToTrash(selected, cancellation: token, allowUserApproved: allowUserApproved)
            DispatchQueue.main.async { [self] in
                batchURL = result.batchURL
                // Never reuse a stale scan after a partially completed operation.
                resetPreview()
                status = .moved(result)
                updateStatus()
                endWork()
            }
        }
    }

    @objc private func cancel() {
        guard isWorking else { return }
        cancelPendingWork()
        status = .cancelling
        updateStatus()
        updateButtons()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let identifier = tableColumn?.identifier.rawValue else { return nil }
        let targets: [DiskCleanupItem], path: String, displayPath: String, size: Int64, risk: DiskCleanupRisk, isGroup: Bool
        switch rows[row] {
        case .group(let index):
            let group = groups[index]
            targets = visibleItems(in: group); path = group.path; displayPath = path
            size = Self.totalBytes(targets); risk = group.risk; isGroup = true
        case .file(let item, let index):
            targets = [item]; path = item.relativePath; size = item.bytes; risk = item.risk; isGroup = false
            displayPath = String(path.dropFirst(groups[index].path.count + 1))
        }
        if identifier == "check" {
            let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleFile(_:)))
            button.tag = row
            let count = targets.filter { checked.contains($0.id) }.count
            button.allowsMixedState = true
            button.state = count == targets.count ? .on : count == 0 ? .off : .mixed
            button.isEnabled = !isWorking && (!isGroup || risk.rawValue < DiskCleanupRisk.userApproved.rawValue)
            button.setAccessibilityLabel(L10n.text("cleanup.selectFile", path))
            if isGroup && risk == .userApproved { button.toolTip = L10n.text("cleanup.individualDownloads") }
            return button
        }
        if identifier == "path", isGroup {
            let isExpanded = expanded.contains(path) || !filter.isEmpty
            let button = NSButton(title: (isExpanded ? "▾  " : "▸  ") + path, target: self, action: #selector(toggleExpanded(_:)))
            button.isBordered = false
            button.alignment = .left
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.tag = row
            button.isEnabled = !isWorking && filter.isEmpty
            button.toolTip = filter.isEmpty ? L10n.text("cleanup.expandHint")
                : Self.text("搜索时自动展开匹配文件；清除筛选后可收起。", "Matching files expand automatically while searching; clear the filter to collapse.")
            button.setAccessibilityLabel(Self.text(isExpanded ? "收起目录：\(path)" : "展开目录：\(path)", isExpanded ? "Collapse directory: \(path)" : "Expand directory: \(path)"))
            return button
        }
        let label = NSTextField(labelWithString: identifier == "path" ? "    " + displayPath
                                   : identifier == "count" ? (isGroup ? String(targets.count) : "—")
                                   : identifier == "category" ? L10n.text("cleanup.category.\(targets[0].category.rawValue)")
                                   : identifier == "risk" ? L10n.text(risk.localizationKey)
                                   : Self.bytes(size))
        label.font = .systemFont(ofSize: 12, weight: isGroup ? .medium : .regular)
        if !isGroup { label.textColor = .secondaryLabelColor }
        if identifier == "size" || identifier == "count" { label.alignment = .right }
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = path
        return label
    }
}
