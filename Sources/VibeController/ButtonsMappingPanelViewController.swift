import AppKit

@MainActor
final class ButtonsMappingPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var onButtonSelected: ((RemoteButton) -> Void)?
    var onSaveButtonMapping: ((RemoteButton, ButtonPressType, ButtonActionKind, String) -> Void)?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private enum RowItem {
        case button(RemoteButton)
        case sectionHeader(String)
    }

    private let rows: [RowItem] = [
        .button(.tv), .button(.menu), .button(.select), .button(.playPause),
        .button(.volumeUp), .button(.volumeDown), .button(.mute), .button(.siri), .button(.power),
        .sectionHeader("RING (trackpad edge zones)"),
        .button(.ringUp), .button(.ringDown), .button(.ringLeft), .button(.ringRight)
    ]

    private var shortMappings: [RemoteButton: ButtonMapping] = [:]
    private var longMappings: [RemoteButton: ButtonMapping] = [:]

    // Tracks which rows are showing the shortcut recorder (short or long press)
    private var expandedShortRows: Set<Int> = []
    private var expandedLongRows: Set<Int> = []

    private var selectedButton: RemoteButton?

    // MARK: - Display Names

    private func displayName(for button: RemoteButton) -> String {
        switch button {
        case .playPause: return "Play / Pause"
        case .menu: return "Menu"
        case .select: return "Select"
        case .volumeUp: return "Volume Up"
        case .volumeDown: return "Volume Down"
        case .tv: return "TV / Home"
        case .siri: return "Siri"
        case .mute: return "Mute"
        case .power: return "Power"
        case .ringUp: return "Ring Up"
        case .ringDown: return "Ring Down"
        case .ringLeft: return "Ring Left"
        case .ringRight: return "Ring Right"
        }
    }

    override func loadView() {
        setupTableView()

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        view = container
    }

    private func setupTableView() {
        tableView.style = .inset
        tableView.headerView = makeHeaderView()
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.focusRingType = .none

        let buttonCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("button"))
        buttonCol.title = "Button"
        buttonCol.minWidth = 120
        buttonCol.width = 130
        buttonCol.resizingMask = []

        let shortCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("short"))
        shortCol.title = "Short Press"
        shortCol.minWidth = 140
        shortCol.resizingMask = .autoresizingMask

        let longCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("long"))
        longCol.title = "Long Press"
        longCol.minWidth = 140
        longCol.resizingMask = .autoresizingMask

        tableView.addTableColumn(buttonCol)
        tableView.addTableColumn(shortCol)
        tableView.addTableColumn(longCol)
    }

    private func makeHeaderView() -> NSTableHeaderView {
        let hv = NSTableHeaderView()
        hv.frame = NSRect(x: 0, y: 0, width: 400, height: 22)
        return hv
    }

    // MARK: - Update

    func updateMappings(shortMappings: [RemoteButton: ButtonMapping], longMappings: [RemoteButton: ButtonMapping]) {
        self.shortMappings = shortMappings
        self.longMappings = longMappings
        tableView.reloadData()
    }

    func selectRow(for button: RemoteButton) {
        guard let rowIdx = rows.firstIndex(where: { if case .button(let b) = $0, b == button { return true } else { return false } }) else { return }
        selectedButton = button
        tableView.selectRowIndexes(IndexSet(integer: rowIdx), byExtendingSelection: false)
        tableView.scrollRowToVisible(rowIdx)
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .sectionHeader = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .button = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .sectionHeader: return 24
        case .button:
            let tableRow = row
            let shortExpanded = expandedShortRows.contains(tableRow)
            let longExpanded = expandedLongRows.contains(tableRow)
            if shortExpanded || longExpanded { return 72 }
            return 38
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .sectionHeader(let title):
            guard tableColumn?.identifier.rawValue == "button" else {
                return NSTableCellView()
            }
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell

        case .button(let button):
            guard let colId = tableColumn?.identifier.rawValue else { return nil }
            switch colId {
            case "button":
                return makeButtonLabelCell(button: button)
            case "short":
                return makeMappingCell(button: button, pressType: .shortPress, tableRow: row)
            case "long":
                return makeMappingCell(button: button, pressType: .longPress, tableRow: row)
            default:
                return nil
            }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count, case .button(let button) = rows[row] else { return }
        selectedButton = button
        onButtonSelected?(button)
    }

    // MARK: - Cell Builders

    private func makeButtonLabelCell(button: RemoteButton) -> NSView {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: displayName(for: button))
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func makeMappingCell(button: RemoteButton, pressType: ButtonPressType, tableRow: Int) -> NSView {
        let mapping = pressType == .shortPress
            ? (shortMappings[button] ?? .none)
            : (longMappings[button] ?? .none)

        let isExpanded = pressType == .shortPress
            ? expandedShortRows.contains(tableRow)
            : expandedLongRows.contains(tableRow)

        let cell = MappingCellView(button: button, pressType: pressType, tableRow: tableRow, mapping: mapping, isExpanded: isExpanded)
        cell.onActionSelected = { [weak self] kind in
            guard let self else { return }
            if kind == .keyboardShortcut {
                if pressType == .shortPress {
                    self.expandedShortRows.insert(tableRow)
                    self.expandedLongRows.remove(tableRow)
                } else {
                    self.expandedLongRows.insert(tableRow)
                    self.expandedShortRows.remove(tableRow)
                }
                self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: tableRow))
            } else {
                if pressType == .shortPress {
                    self.expandedShortRows.remove(tableRow)
                } else {
                    self.expandedLongRows.remove(tableRow)
                }
                self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: tableRow))
                self.onSaveButtonMapping?(button, pressType, kind, "")
            }
        }
        cell.onShortcutCaptured = { [weak self] shortcut in
            guard let self else { return }
            if pressType == .shortPress {
                self.expandedShortRows.remove(tableRow)
            } else {
                self.expandedLongRows.remove(tableRow)
            }
            self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: tableRow))
            self.onSaveButtonMapping?(button, pressType, .keyboardShortcut, shortcut.editingString)
        }
        return cell
    }
}

// MARK: - MappingCellView

@MainActor
private final class MappingCellView: NSTableCellView {
    var onActionSelected: ((ButtonActionKind) -> Void)?
    var onShortcutCaptured: ((KeyboardShortcut) -> Void)?

    private let button: RemoteButton
    private let pressType: ButtonPressType
    private let tableRow: Int
    private let popup = NSPopUpButton()
    private var recorderField: ShortcutRecorderField?

    init(button: RemoteButton, pressType: ButtonPressType, tableRow: Int, mapping: ButtonMapping, isExpanded: Bool) {
        self.button = button
        self.pressType = pressType
        self.tableRow = tableRow
        super.init(frame: .zero)
        setupPopup(selectedMapping: mapping)
        if isExpanded { addShortcutRecorder(existing: mapping.shortcut) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupPopup(selectedMapping: ButtonMapping) {
        popup.removeAllItems()
        popup.autoenablesItems = false

        // None item at top (no header)
        let noneItem = NSMenuItem(title: "None", action: nil, keyEquivalent: "")
        noneItem.representedObject = ButtonActionKind.none
        popup.menu?.addItem(noneItem)
        popup.menu?.addItem(.separator())

        let groups: [(String, [ButtonActionKind])] = [
            ("MOUSE", [.leftClick, .rightClick, .scrollUp, .scrollDown]),
            ("MEDIA", [.playPause, .nextTrack, .previousTrack, .volumeUp, .volumeDown]),
            ("SYSTEM", [.missionControl, .dictation, .space, .escape, .returnKey]),
            ("ARROWS", [.arrowUp, .arrowDown, .arrowLeft, .arrowRight]),
            ("KEYBOARD", [.keyboardShortcut]),
        ]

        for (header, actions) in groups {
            let headerItem = NSMenuItem(title: header, action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            headerItem.attributedTitle = NSAttributedString(
                string: header,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            )
            popup.menu?.addItem(headerItem)
            for action in actions {
                let displayTitle = action == .keyboardShortcut ? "  Custom Shortcut..." : "  " + action.title
                let item = NSMenuItem(title: displayTitle, action: nil, keyEquivalent: "")
                item.representedObject = action
                popup.menu?.addItem(item)
            }
        }

        // Select current mapping
        if selectedMapping.kind == .keyboardShortcut {
            let shortcutDisplay = selectedMapping.shortcut?.displayString
            if let item = popup.itemArray.first(where: { ($0.representedObject as? ButtonActionKind) == .keyboardShortcut }) {
                item.title = "  " + (shortcutDisplay ?? "Custom Shortcut...")
                popup.select(item)
            }
        } else {
            if let item = popup.itemArray.first(where: { ($0.representedObject as? ButtonActionKind) == selectedMapping.kind }) {
                popup.select(item)
            }
        }

        popup.target = self
        popup.action = #selector(popupChanged(_:))
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 12)
        popup.translatesAutoresizingMaskIntoConstraints = false

        addSubview(popup)
        NSLayoutConstraint.activate([
            popup.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            popup.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            popup.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        ])
    }

    private func addShortcutRecorder(existing: KeyboardShortcut?) {
        let field = ShortcutRecorderField(button: button, pressType: pressType)
        field.setShortcut(existing)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.onShortcutChanged = { [weak self] shortcut in
            guard let self, let shortcut else { return }
            self.onShortcutCaptured?(shortcut)
        }
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            field.topAnchor.constraint(equalTo: popup.bottomAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            field.heightAnchor.constraint(equalToConstant: 22)
        ])
        recorderField = field
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        guard let kind = sender.selectedItem?.representedObject as? ButtonActionKind else { return }
        // The table only resizes the row, so the cell adds or removes its own recorder.
        if kind == .keyboardShortcut {
            if recorderField == nil { addShortcutRecorder(existing: nil) }
            window?.makeFirstResponder(recorderField)
        } else {
            recorderField?.removeFromSuperview()
            recorderField = nil
        }
        onActionSelected?(kind)
    }
}
