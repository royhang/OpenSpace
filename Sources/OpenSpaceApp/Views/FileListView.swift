import AppKit
import OpenSpaceCore
import SwiftUI

/// Native AppKit NSTableView-backed file list view supporting user-resizable columns,
/// responsive column auto-hiding, rubber-band/multi selection, type-select, inline stem rename,
/// and Finder-compatible drag & drop.
struct FileListView: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let items: [FileItem]

    var body: some View {
        ZStack {
            NativeFileTableRepresentable(
                store: store,
                pane: pane,
                items: items,
                selectedIDs: store.selectionByPane[pane.id] ?? [],
                sortConfig: pane.activeTab.sortConfig,
                renamingItemID: store.renamingItemID,
                isActivePane: store.activePaneID == pane.id,
                folderSizes: store.folderSizes
            )

            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text(pane.activeTab.filterText.isEmpty ? "此文件夹为空" : "没有匹配“\(pane.activeTab.filterText)”的项目")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - NSTableView Subclass

@MainActor
final class OpenSpaceTableView: NSTableView {
    var onFocusPane: (() -> Void)?
    var onQuickLook: (() -> Void)?
    var onReturnKey: (() -> Void)?
    var onGoUp: (() -> Void)?
    var onNextPane: (() -> Void)?
    var onOpenSelected: (() -> Void)?
    var onBuildContextMenu: ((Int?) -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        onFocusPane?()
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        if clickedRow < 0 {
            deselectAll(nil)
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if currentEditor() != nil || (window?.firstResponder is NSTextView) {
            super.keyDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 49 && flags.isEmpty { // Space
            onQuickLook?()
            return
        }
        if event.keyCode == 36 && flags.isEmpty { // Return
            onReturnKey?()
            return
        }
        if event.keyCode == 51 && flags.isEmpty { // Backspace
            onGoUp?()
            return
        }
        if event.keyCode == 48 && flags.isEmpty { // Tab
            onNextPane?()
            return
        }
        if event.keyCode == 125 && flags == .command { // Command + Down
            onOpenSelected?()
            return
        }

        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onFocusPane?()
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        if clickedRow >= 0 && !isRowSelected(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }
        return onBuildContextMenu?(clickedRow >= 0 ? clickedRow : nil)
    }
}

// MARK: - Custom Name Cell View

@MainActor
final class NameTableCellView: NSTableCellView {
    let iconView = NSImageView()
    let nameField = NSTextField()
    let symlinkBadge = NSImageView()
    private let trailingStack = NSStackView()
    private var tagDotViews: [NSView] = []
    private var isHiddenItem = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupSubviews()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            applyContrastColors()
        }
    }

    private func setupSubviews() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.isEditable = false
        nameField.isSelectable = false
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.font = .systemFont(ofSize: 13)
        nameField.cell?.sendsActionOnEndEditing = true

        symlinkBadge.translatesAutoresizingMaskIntoConstraints = false
        symlinkBadge.image = NSImage(systemSymbolName: "arrowshape.turn.up.right.fill", accessibilityDescription: "替身")
        symlinkBadge.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
        symlinkBadge.contentTintColor = .secondaryLabelColor
        symlinkBadge.isHidden = true
        NSLayoutConstraint.activate([
            symlinkBadge.widthAnchor.constraint(equalToConstant: 11),
            symlinkBadge.heightAnchor.constraint(equalToConstant: 11)
        ])

        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 4
        trailingStack.addArrangedSubview(symlinkBadge)

        for _ in 0..<3 {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 7),
                dot.heightAnchor.constraint(equalToConstant: 7)
            ])
            dot.isHidden = true
            tagDotViews.append(dot)
            trailingStack.addArrangedSubview(dot)
        }

        self.imageView = iconView
        self.textField = nameField

        addSubview(iconView)
        addSubview(nameField)
        addSubview(trailingStack)

        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            nameField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 7),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),

            trailingStack.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 5),
            trailingStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func configure(with item: FileItem, icon: NSImage) {
        isHiddenItem = item.isHidden
        iconView.image = icon
        nameField.stringValue = item.name
        symlinkBadge.isHidden = !item.isSymlink

        let visibleTags = Array(item.tagNames.prefix(3))
        for (idx, dot) in tagDotViews.enumerated() {
            if idx < visibleTags.count {
                dot.isHidden = false
                dot.layer?.backgroundColor = Self.nsColor(forTag: visibleTags[idx]).cgColor
            } else {
                dot.isHidden = true
            }
        }
        trailingStack.isHidden = !item.isSymlink && visibleTags.isEmpty
        applyContrastColors()
    }

    private func applyContrastColors() {
        let emphasized = backgroundStyle == .emphasized
        if !nameField.isEditable {
            nameField.textColor = emphasized ? .white : (isHiddenItem ? .secondaryLabelColor : .labelColor)
        }
        symlinkBadge.contentTintColor = emphasized ? .white.withAlphaComponent(0.88) : .secondaryLabelColor
    }

    func beginEditing(item: FileItem, delegate: NSTextFieldDelegate) {
        nameField.delegate = delegate
        nameField.isEditable = true
        nameField.isSelectable = true
        nameField.isBezeled = true
        nameField.bezelStyle = .roundedBezel
        nameField.drawsBackground = true
        nameField.textColor = .labelColor
        nameField.stringValue = item.name
        window?.makeFirstResponder(nameField)

        // Select filename stem before extension for regular files.
        if !item.isNavigableFolder,
           let dotRange = item.name.range(of: ".", options: .backwards),
           dotRange.lowerBound > item.name.startIndex {
            let stemLength = item.name.distance(from: item.name.startIndex, to: dotRange.lowerBound)
            nameField.currentEditor()?.selectedRange = NSRange(location: 0, length: stemLength)
        } else {
            nameField.currentEditor()?.selectAll(nil)
        }
    }

    func endEditingVisuals() {
        nameField.isEditable = false
        nameField.isSelectable = false
        nameField.isBezeled = false
        nameField.drawsBackground = false
        applyContrastColors()
    }

    private static func nsColor(forTag tagName: String) -> NSColor {
        switch tagName.lowercased() {
        case "红色", "red": return .systemRed
        case "橙色", "orange": return .systemOrange
        case "黄色", "yellow": return .systemYellow
        case "绿色", "green": return .systemGreen
        case "蓝色", "blue": return .systemBlue
        case "紫色", "purple": return .systemPurple
        case "灰色", "gray", "grey": return .systemGray
        default: return .controlAccentColor
        }
    }
}

@MainActor
final class SecondaryTextCellView: NSTableCellView {
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            textField?.textColor = backgroundStyle == .emphasized
                ? .white.withAlphaComponent(0.88)
                : .secondaryLabelColor
        }
    }
}

// MARK: - NSViewRepresentable Bridge

private struct NativeFileTableRepresentable: NSViewRepresentable {
    let store: AppStore
    let pane: PaneState
    let items: [FileItem]
    let selectedIDs: Set<String>
    let sortConfig: SortDescriptorConfig
    let renamingItemID: String?
    let isActivePane: Bool
    let folderSizes: [URL: Int64]

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, paneID: pane.id)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.postsFrameChangedNotifications = true

        let tableView = OpenSpaceTableView()
        tableView.style = .inset
        tableView.rowHeight = 26
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsTypeSelect = true
        tableView.allowsColumnResizing = true
        tableView.allowsColumnReordering = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy], forLocal: false)

        let nameCol = NSTableColumn(identifier: Coordinator.ColID.name)
        nameCol.title = "名称"
        nameCol.minWidth = 180
        nameCol.width = 340
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortField.name.rawValue, ascending: true)

        let sizeCol = NSTableColumn(identifier: Coordinator.ColID.size)
        sizeCol.title = "大小"
        sizeCol.width = 82
        sizeCol.minWidth = 64
        sizeCol.maxWidth = 140
        sizeCol.resizingMask = .userResizingMask
        sizeCol.headerCell.alignment = .right
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortField.size.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: Coordinator.ColID.dateModified)
        dateCol.title = "修改日期"
        dateCol.width = 136
        dateCol.minWidth = 108
        dateCol.maxWidth = 190
        dateCol.resizingMask = .userResizingMask
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortField.dateModified.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: Coordinator.ColID.kind)
        kindCol.title = "种类"
        kindCol.width = 104
        kindCol.minWidth = 76
        kindCol.maxWidth = 180
        kindCol.resizingMask = .userResizingMask
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortField.kind.rawValue, ascending: true)

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.addTableColumn(dateCol)
        tableView.addTableColumn(kindCol)

        let coordinator = context.coordinator
        coordinator.tableView = tableView
        coordinator.scrollView = scrollView
        coordinator.restoreColumnWidths()
        coordinator.installHeaderMenu()

        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        tableView.target = coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)

        tableView.onFocusPane = { [weak coordinator] in
            coordinator?.focusPane()
        }
        tableView.onQuickLook = { [weak coordinator] in
            coordinator?.store.toggleQuickLook()
        }
        tableView.onReturnKey = { [weak coordinator] in
            coordinator?.handleReturnKey()
        }
        tableView.onGoUp = { [weak coordinator] in
            coordinator?.goUp()
        }
        tableView.onNextPane = { [weak coordinator] in
            coordinator?.store.focusNextPane()
        }
        tableView.onOpenSelected = { [weak coordinator] in
            coordinator?.openSelected()
        }
        tableView.onBuildContextMenu = { [weak coordinator] clickedRow in
            coordinator?.buildContextMenu(for: clickedRow)
        }

        coordinator.observeFrameChanges(on: scrollView)

        scrollView.documentView = tableView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.update(
            pane: pane,
            items: items,
            selectedIDs: selectedIDs,
            sortConfig: sortConfig,
            renamingItemID: renamingItemID,
            folderSizes: folderSizes,
            scrollView: scrollView
        )
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
        enum ColID {
            static let name = NSUserInterfaceItemIdentifier("name")
            static let size = NSUserInterfaceItemIdentifier("size")
            static let dateModified = NSUserInterfaceItemIdentifier("dateModified")
            static let kind = NSUserInterfaceItemIdentifier("kind")
        }

        enum CellID {
            static let name = NSUserInterfaceItemIdentifier("NameCell")
            static let text = NSUserInterfaceItemIdentifier("TextCell")
        }

        let store: AppStore
        let paneID: UUID
        weak var tableView: OpenSpaceTableView?
        weak var scrollView: NSScrollView?

        private var pane: PaneState?
        private var items: [FileItem] = []
        private var folderSizes: [URL: Int64] = [:]
        private var isSyncingSelection = false
        private var lastDataSignature: Int = 0
        private var lastSortConfig: SortDescriptorConfig?
        private var activeRenamingID: String?
        private var isAdjustingColumns = false
        nonisolated(unsafe) private var frameObserver: NSObjectProtocol?

        private static let defaultWidths: [String: CGFloat] = [
            "size": 82,
            "dateModified": 136,
            "kind": 104
        ]

        init(store: AppStore, paneID: UUID) {
            self.store = store
            self.paneID = paneID
        }

        deinit {
            if let frameObserver {
                NotificationCenter.default.removeObserver(frameObserver)
            }
        }

        func restoreColumnWidths() {
            guard let tableView else { return }
            isAdjustingColumns = true
            for col in tableView.tableColumns where col.identifier != ColID.name {
                let saved = UserDefaults.standard.double(forKey: "OpenSpace.colWidth.\(col.identifier.rawValue)")
                if saved >= col.minWidth && saved <= col.maxWidth {
                    col.width = saved
                }
            }
            isAdjustingColumns = false
        }

        func installHeaderMenu() {
            guard let headerView = tableView?.headerView else { return }
            let menu = NSMenu(title: "显示列")
            menu.delegate = self
            headerView.menu = menu
        }

        func observeFrameChanges(on scrollView: NSScrollView) {
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateResponsiveColumns()
                }
            }
        }

        func update(
            pane: PaneState,
            items: [FileItem],
            selectedIDs: Set<String>,
            sortConfig: SortDescriptorConfig,
            renamingItemID: String?,
            folderSizes: [URL: Int64],
            scrollView: NSScrollView
        ) {
            self.pane = pane
            self.folderSizes = folderSizes

            var hasher = Hasher()
            hasher.combine(items.count)
            for item in items {
                hasher.combine(item.id)
                hasher.combine(item.name)
                hasher.combine(item.tagNames)
                if item.isNavigableFolder, let bytes = folderSizes[item.url.standardizedFileURL] {
                    hasher.combine(bytes)
                }
            }
            let signature = hasher.finalize()

            let dataChanged = signature != lastDataSignature || items.count != self.items.count
            self.items = items

            if dataChanged {
                lastDataSignature = signature
                tableView?.reloadData()
            }

            if lastSortConfig != sortConfig {
                lastSortConfig = sortConfig
                updateSortIndicator(sortConfig)
            }

            syncSelectionToTable(selectedIDs)
            updateResponsiveColumns()

            if let renamingItemID, renamingItemID != activeRenamingID {
                activeRenamingID = renamingItemID
                startInlineRename(forItemID: renamingItemID)
            } else if renamingItemID == nil {
                activeRenamingID = nil
            }
        }

        private func updateResponsiveColumns() {
            guard let tableView, let scrollView else { return }
            let width = scrollView.contentSize.width
            guard width > 0 else { return }

            isAdjustingColumns = true
            let kindCol = tableView.tableColumn(withIdentifier: ColID.kind)
            let dateCol = tableView.tableColumn(withIdentifier: ColID.dateModified)
            let sizeCol = tableView.tableColumn(withIdentifier: ColID.size)

            kindCol?.isHidden = effectiveHidden(id: ColID.kind.rawValue, autoHidden: width < 520)
            dateCol?.isHidden = effectiveHidden(id: ColID.dateModified.rawValue, autoHidden: width < 380)
            sizeCol?.isHidden = effectiveHidden(id: ColID.size.rawValue, autoHidden: width < 260)
            tableView.sizeLastColumnToFit()
            isAdjustingColumns = false
        }

        private func effectiveHidden(id: String, autoHidden: Bool) -> Bool {
            let key = "OpenSpace.colVis.\(id)"
            if let forced = UserDefaults.standard.object(forKey: key) as? Bool {
                return !forced || autoHidden
            }
            return autoHidden
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard !isAdjustingColumns,
                  let col = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
                  col.identifier != ColID.name else { return }
            UserDefaults.standard.set(Double(col.width), forKey: "OpenSpace.colWidth.\(col.identifier.rawValue)")
        }

        private func updateSortIndicator(_ config: SortDescriptorConfig) {
            guard let tableView else { return }
            for column in tableView.tableColumns {
                tableView.setIndicatorImage(nil, in: column)
            }
            let colID: NSUserInterfaceItemIdentifier? = switch config.field {
            case .name: ColID.name
            case .size: ColID.size
            case .dateModified: ColID.dateModified
            case .kind: ColID.kind
            case .dateCreated, .fileExtension: nil
            }
            if let colID, let col = tableView.tableColumn(withIdentifier: colID) {
                let image = NSImage(
                    systemSymbolName: config.direction == .ascending ? "chevron.up" : "chevron.down",
                    accessibilityDescription: nil
                )
                tableView.setIndicatorImage(image, in: col)
            }
        }

        private func syncSelectionToTable(_ selectedIDs: Set<String>) {
            guard let tableView else { return }
            var targetIndexes = IndexSet()
            for (idx, item) in items.enumerated() where selectedIDs.contains(item.id) {
                targetIndexes.insert(idx)
            }
            if tableView.selectedRowIndexes != targetIndexes {
                isSyncingSelection = true
                tableView.selectRowIndexes(targetIndexes, byExtendingSelection: false)
                if let first = targetIndexes.first {
                    tableView.scrollRowToVisible(first)
                }
                isSyncingSelection = false
            }
        }

        private func startInlineRename(forItemID itemID: String) {
            guard let tableView,
                  let row = items.firstIndex(where: { $0.id == itemID }) else { return }
            tableView.scrollRowToVisible(row)
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NameTableCellView {
                cell.beginEditing(item: items[row], delegate: self)
            }
        }

        // MARK: - Actions

        func focusPane() {
            store.focusPane(paneID)
        }

        func goUp() {
            store.focusPane(paneID)
            store.goUp(in: paneID)
        }

        func openSelected() {
            store.focusPane(paneID)
            store.openSelected(in: paneID)
        }

        func handleReturnKey() {
            store.focusPane(paneID)
            if store.settings.returnKeyRenames {
                store.beginInlineRename()
            } else {
                store.openSelected(in: paneID)
            }
        }

        @objc func handleDoubleClick() {
            guard let tableView else { return }
            let row = tableView.clickedRow
            guard items.indices.contains(row) else { return }
            store.openItem(items[row], in: paneID)
        }

        // MARK: - NSTableViewDataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            items.count
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let primary = tableView.sortDescriptors.first,
                  let key = primary.key,
                  let field = FileSortField(rawValue: key) else { return }
            let direction: SortOrderDirection = primary.ascending ? .ascending : .descending
            store.setSort(field: field, direction: direction, in: paneID)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard items.indices.contains(row) else { return nil }
            let item = items[row]
            guard case .local = item.source else { return nil }
            return item.url as NSURL
        }

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: any NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            guard let location = pane?.activeTab.location else { return [] }
            switch location {
            case .archive:
                return []
            case .remote:
                tableView.setDropRow(-1, dropOperation: .on)
                return .copy
            case .local:
                if dropOperation == .on, items.indices.contains(row), items[row].isNavigableFolder {
                    return NSEvent.modifierFlags.contains(.option) ? .copy : .move
                }
                tableView.setDropRow(-1, dropOperation: .on)
                return NSEvent.modifierFlags.contains(.option) ? .copy : .move
            }
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: any NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
                .urlReadingFileURLsOnly: true
            ]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }

            let isCopy = NSEvent.modifierFlags.contains(.option)
            if dropOperation == .on, items.indices.contains(row), items[row].isNavigableFolder, case .local = items[row].source {
                store.handleDrop(urls: urls, ontoDestination: items[row].url, inPaneID: paneID, isCopy: isCopy)
                return true
            }
            if let localDir = pane?.activeTab.location.localURL {
                store.handleDrop(urls: urls, ontoDestination: localDir, inPaneID: paneID, isCopy: isCopy)
                return true
            }
            if case .remote(let profileID, let remotePath) = pane?.activeTab.location {
                store.uploadLocalFiles(urls, toProfileID: profileID, remoteDir: remotePath)
                return true
            }
            return false
        }

        // MARK: - NSTableViewDelegate

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, items.indices.contains(row) else { return nil }
            let item = items[row]

            switch tableColumn.identifier {
            case ColID.name:
                let cell = (tableView.makeView(withIdentifier: CellID.name, owner: self) as? NameTableCellView) ?? {
                    let v = NameTableCellView()
                    v.identifier = CellID.name
                    return v
                }()
                cell.endEditingVisuals()
                cell.configure(with: item, icon: FileIconCache.shared.icon(for: item))
                return cell

            case ColID.size:
                let cell = makeTextCell(in: tableView, alignment: .right, tabular: true)
                let text: String
                if item.isNavigableFolder {
                    if let cached = folderSizes[item.url.standardizedFileURL] {
                        text = OpenSpaceFormatters.formatBytes(cached)
                    } else {
                        text = "--"
                    }
                } else {
                    text = OpenSpaceFormatters.formatBytes(item.size)
                }
                cell.textField?.stringValue = text
                cell.textField?.textColor = .secondaryLabelColor
                return cell

            case ColID.dateModified:
                let cell = makeTextCell(in: tableView, alignment: .left, tabular: true)
                cell.textField?.stringValue = OpenSpaceFormatters.formatDate(item.modificationDate)
                cell.textField?.textColor = .secondaryLabelColor
                return cell

            case ColID.kind:
                let cell = makeTextCell(in: tableView, alignment: .left, tabular: false)
                cell.textField?.stringValue = item.kindDescription
                cell.textField?.textColor = .secondaryLabelColor
                return cell

            default:
                return nil
            }
        }

        private func makeTextCell(in tableView: NSTableView, alignment: NSTextAlignment, tabular: Bool) -> SecondaryTextCellView {
            if let existing = tableView.makeView(withIdentifier: CellID.text, owner: self) as? SecondaryTextCellView,
               let field = existing.textField {
                field.alignment = alignment
                field.font = tabular ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
                return existing
            }
            let cell = SecondaryTextCellView()
            cell.identifier = CellID.text
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingTail
            field.alignment = alignment
            field.font = tabular ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
            cell.textField = field
            cell.addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView else { return }
            let selectedIndexes = tableView.selectedRowIndexes
            let ids = Set(selectedIndexes.compactMap { idx in
                items.indices.contains(idx) ? items[idx].id : nil
            })
            store.setSelection(ids, in: paneID)
        }

        // MARK: - NSTextFieldDelegate (Inline Rename)

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let movement = (obj.userInfo?["NSTextMovement"] as? Int) ?? 0
            let cancelled = movement == NSTextMovement.cancel.rawValue

            let cell = field.superview as? NameTableCellView
            cell?.endEditingVisuals()

            let targetID = activeRenamingID
            activeRenamingID = nil

            if cancelled {
                store.cancelInlineRename()
                return
            }
            if let targetID, let item = items.first(where: { $0.id == targetID }) {
                store.commitInlineRename(item: item, newName: field.stringValue)
            } else {
                store.cancelInlineRename()
            }
        }

        // MARK: - Native Context Menu

        func buildContextMenu(for clickedRow: Int?) -> NSMenu {
            let menu = NSMenu()

            guard let clickedRow, items.indices.contains(clickedRow) else {
                menu.addItem(makeMenuItem("新建文件夹", action: #selector(ctxNewFolder)))
                menu.addItem(makeMenuItem("新建空白文件", action: #selector(ctxNewFile)))

                let templateMenuItem = NSMenuItem(title: "从模板新建文件", action: nil, keyEquivalent: "")
                let templateSubmenu = NSMenu()
                for template in NewFileTemplate.allCases {
                    templateSubmenu.addItem(makeMenuItem(template.displayName, action: #selector(ctxNewTemplateFile), object: template.rawValue))
                }
                templateMenuItem.submenu = templateSubmenu
                menu.addItem(templateMenuItem)

                menu.addItem(.separator())
                menu.addItem(makeMenuItem("粘贴", action: #selector(ctxPaste)))
                menu.addItem(makeMenuItem("移动项目到这里", action: #selector(ctxMovePaste)))
                menu.addItem(.separator())
                menu.addItem(makeMenuItem("在终端中打开", action: #selector(ctxOpenTerminal)))
                menu.addItem(makeMenuItem("刷新", action: #selector(ctxRefresh)))
                return menu
            }

            let item = items[clickedRow]
            menu.addItem(makeMenuItem("打开", action: #selector(ctxOpenItem), object: item))
            menu.addItem(makeMenuItem("Quick Look 预览", action: #selector(ctxQuickLook)))
            if item.isNavigableFolder, case .local = item.source {
                menu.addItem(makeMenuItem("在新标签页中打开", action: #selector(ctxOpenNewTab), object: item))
            }
            menu.addItem(.separator())

            if store.visiblePanes.count > 1, case .local = item.source {
                menu.addItem(makeMenuItem("复制到另一窗格", action: #selector(ctxCopyOtherPane)))
                menu.addItem(makeMenuItem("移动到另一窗格", action: #selector(ctxMoveOtherPane)))
                menu.addItem(.separator())
            }

            if case .local = item.source {
                menu.addItem(makeMenuItem("加入暂存架", action: #selector(ctxAddToStash)))
                menu.addItem(.separator())
                menu.addItem(makeMenuItem("剪切", action: #selector(ctxCut)))
                menu.addItem(makeMenuItem("复制", action: #selector(ctxCopy)))
                menu.addItem(makeMenuItem("创建副本", action: #selector(ctxDuplicate)))
                menu.addItem(.separator())
                menu.addItem(makeMenuItem("重命名", action: #selector(ctxRename)))
                menu.addItem(makeMenuItem("批量重命名...", action: #selector(ctxBatchRename)))
                menu.addItem(.separator())

                let compressItem = NSMenuItem(title: "压缩", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.addItem(makeMenuItem("打包为 ZIP", action: #selector(ctxCompressZip)))
                sub.addItem(makeMenuItem("打包为 TAR.GZ", action: #selector(ctxCompressTarGz)))
                compressItem.submenu = sub
                menu.addItem(compressItem)

                if item.isArchive {
                    menu.addItem(makeMenuItem("解压到此处", action: #selector(ctxExtractHere), object: item))
                    menu.addItem(makeMenuItem("在窗格中浏览压缩包", action: #selector(ctxBrowseArchive), object: item))
                }

                menu.addItem(.separator())
                menu.addItem(makeMenuItem("在 Finder 中显示", action: #selector(ctxRevealFinder)))
                menu.addItem(makeMenuItem("在终端中打开", action: #selector(ctxOpenItemTerminal), object: item))
                menu.addItem(makeMenuItem("复制路径", action: #selector(ctxCopyPath)))
                menu.addItem(makeMenuItem("显示简介", action: #selector(ctxInspector), object: item))
                menu.addItem(.separator())
                menu.addItem(makeMenuItem("移到废纸篓", action: #selector(ctxTrash)))
            } else if case .archive(let archiveURL, _) = item.source {
                menu.addItem(makeMenuItem("提取所选到当前目录", action: #selector(ctxExtractArchiveEntries), object: archiveURL))
            } else if case .remote = item.source {
                menu.addItem(makeMenuItem("删除远程项目", action: #selector(ctxTrash)))
            }

            return menu
        }

        private func makeMenuItem(_ title: String, action: Selector, object: Any? = nil) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
            mi.target = self
            mi.representedObject = object
            return mi
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard menu === tableView?.headerView?.menu else { return }
            menu.removeAllItems()
            let columns: [(id: String, title: String)] = [
                (ColID.size.rawValue, "大小"),
                (ColID.dateModified.rawValue, "修改日期"),
                (ColID.kind.rawValue, "种类")
            ]
            for (id, title) in columns {
                let item = makeMenuItem(title, action: #selector(ctxToggleColumn), object: id)
                let isEnabled = (UserDefaults.standard.object(forKey: "OpenSpace.colVis.\(id)") as? Bool) ?? true
                item.state = isEnabled ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(makeMenuItem("重置默认列宽与可见性", action: #selector(ctxResetColumns)))
        }

        @objc private func ctxNewFolder() { store.createNewFolder(in: paneID) }
        @objc private func ctxNewFile() { store.createNewFile(in: paneID) }
        @objc private func ctxNewTemplateFile(_ sender: NSMenuItem) {
            if let raw = sender.representedObject as? String,
               let template = NewFileTemplate(rawValue: raw) {
                store.createNewFile(template: template, in: paneID)
            }
        }
        @objc private func ctxToggleColumn(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String else { return }
            let key = "OpenSpace.colVis.\(id)"
            let current = (UserDefaults.standard.object(forKey: key) as? Bool) ?? true
            UserDefaults.standard.set(!current, forKey: key)
            updateResponsiveColumns()
        }
        @objc private func ctxResetColumns() {
            for (id, width) in Self.defaultWidths {
                UserDefaults.standard.removeObject(forKey: "OpenSpace.colVis.\(id)")
                UserDefaults.standard.set(Double(width), forKey: "OpenSpace.colWidth.\(id)")
                tableView?.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id))?.width = width
            }
            updateResponsiveColumns()
        }
        @objc private func ctxPaste() { store.focusPane(paneID); store.pasteIntoActivePane(forceMove: false) }
        @objc private func ctxMovePaste() { store.focusPane(paneID); store.pasteIntoActivePane(forceMove: true) }
        @objc private func ctxOpenTerminal() { store.focusPane(paneID); store.openActiveInTerminal() }
        @objc private func ctxRefresh() { store.loadPane(paneID) }

        @objc private func ctxOpenItem(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem { store.openItem(item, in: paneID) }
        }
        @objc private func ctxQuickLook() { store.focusPane(paneID); store.toggleQuickLook() }
        @objc private func ctxOpenNewTab(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem { store.addTab(in: paneID, location: .local(item.url)) }
        }
        @objc private func ctxCopyOtherPane() { store.focusPane(paneID); store.copyToOtherPane() }
        @objc private func ctxMoveOtherPane() { store.focusPane(paneID); store.moveToOtherPane() }
        @objc private func ctxAddToStash() { store.addToStash(urls: store.selectedLocalURLs(for: paneID)) }
        @objc private func ctxCut() { store.cutSelected(from: paneID) }
        @objc private func ctxCopy() { store.copySelected(from: paneID) }
        @objc private func ctxDuplicate() { store.focusPane(paneID); store.duplicateSelected() }
        @objc private func ctxRename() { store.focusPane(paneID); store.beginInlineRename() }
        @objc private func ctxBatchRename() { store.focusPane(paneID); store.showBatchRenameSheet = true }
        @objc private func ctxCompressZip() { store.focusPane(paneID); store.compressSelected(format: .zip) }
        @objc private func ctxCompressTarGz() { store.focusPane(paneID); store.compressSelected(format: .tarGz) }
        @objc private func ctxExtractHere(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem { store.extractArchiveToCurrentFolder(item.url) }
        }
        @objc private func ctxBrowseArchive(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem {
                store.navigate(paneID: paneID, to: .archive(archiveURL: item.url, innerPath: ""))
            }
        }
        @objc private func ctxRevealFinder() { store.focusPane(paneID); store.revealSelectedInFinder() }
        @objc private func ctxOpenItemTerminal(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem, item.isNavigableFolder {
                Task { try? await store.fileService.openInTerminal(directory: item.url, appName: store.settings.preferredTerminal) }
            } else {
                store.focusPane(paneID)
                store.openActiveInTerminal()
            }
        }
        @objc private func ctxCopyPath() { store.focusPane(paneID); store.copySelectedPaths() }
        @objc private func ctxInspector(_ sender: NSMenuItem) {
            if let item = sender.representedObject as? FileItem { store.inspectorItem = item }
        }
        @objc private func ctxTrash() { store.trashSelected(in: paneID) }
        @objc private func ctxExtractArchiveEntries(_ sender: NSMenuItem) {
            if let archiveURL = sender.representedObject as? URL {
                store.extractSelectedArchiveEntries(archiveURL: archiveURL, in: paneID)
            }
        }
    }
}

/// Reusable context menu shared across Grid and Column SwiftUI views.
struct FileItemContextMenu: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let item: FileItem

    private func ensureSelected() {
        let current = store.selectionByPane[pane.id] ?? []
        if !current.contains(item.id) {
            store.selectItem(item, in: pane.id, extending: false, toggling: false)
        } else {
            store.focusPane(pane.id)
        }
    }

    var body: some View {
        Button("打开") {
            store.openItem(item, in: pane.id)
        }
        Button("Quick Look 预览") {
            ensureSelected()
            store.toggleQuickLook()
        }
        if item.isNavigableFolder, case .local = item.source {
            Button("在新标签页中打开") {
                store.addTab(in: pane.id, location: .local(item.url))
            }
        }
        Divider()

        if store.visiblePanes.count > 1, case .local = item.source {
            Button("复制到另一窗格") {
                ensureSelected()
                store.copyToOtherPane()
            }
            Button("移动到另一窗格") {
                ensureSelected()
                store.moveToOtherPane()
            }
            Divider()
        }

        if case .local = item.source {
            Button("加入暂存架") {
                ensureSelected()
                store.addToStash(urls: store.selectedLocalURLs(for: pane.id))
            }
            Divider()
            Button("剪切") {
                ensureSelected()
                store.cutSelected(from: pane.id)
            }
            Button("复制") {
                ensureSelected()
                store.copySelected(from: pane.id)
            }
            Button("创建副本") {
                ensureSelected()
                store.duplicateSelected()
            }
            Divider()
            Button("重命名") {
                ensureSelected()
                store.beginInlineRename()
            }
            Button("批量重命名...") {
                ensureSelected()
                store.showBatchRenameSheet = true
            }
            Divider()
            Menu("压缩") {
                Button("打包为 ZIP") {
                    ensureSelected()
                    store.compressSelected(format: .zip)
                }
                Button("打包为 TAR.GZ") {
                    ensureSelected()
                    store.compressSelected(format: .tarGz)
                }
            }
            if item.isArchive {
                Button("解压到此处") {
                    store.extractArchiveToCurrentFolder(item.url)
                }
                Button("在窗格中浏览压缩包") {
                    store.navigate(paneID: pane.id, to: .archive(archiveURL: item.url, innerPath: ""))
                }
            }
            Divider()
            Button("在 Finder 中显示") {
                ensureSelected()
                store.revealSelectedInFinder()
            }
            Button("在终端中打开") {
                if item.isNavigableFolder {
                    Task { try? await store.fileService.openInTerminal(directory: item.url, appName: store.settings.preferredTerminal) }
                } else {
                    store.openActiveInTerminal()
                }
            }
            Button("复制路径") {
                ensureSelected()
                store.copySelectedPaths()
            }
            Button("显示简介") {
                store.inspectorItem = item
            }
            Divider()
            Button("移到废纸篓", role: .destructive) {
                ensureSelected()
                store.trashSelected(in: pane.id)
            }
        } else if case .archive(let archiveURL, _) = item.source {
            Button("提取所选到当前目录") {
                ensureSelected()
                store.extractSelectedArchiveEntries(archiveURL: archiveURL, in: pane.id)
            }
        } else if case .remote = item.source {
            Button("删除远程项目", role: .destructive) {
                ensureSelected()
                store.trashSelected(in: pane.id)
            }
        }
    }
}
