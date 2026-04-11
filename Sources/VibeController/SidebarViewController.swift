import AppKit

enum SettingsSection: CaseIterable {
    case buttons, trackpad, radialOverlay, permissions, bluetooth, developer

    var title: String {
        switch self {
        case .buttons: return "Buttons"
        case .trackpad: return "Trackpad"
        case .radialOverlay: return "Radial Overlay"
        case .permissions: return "Permissions"
        case .bluetooth: return "Bluetooth"
        case .developer: return "Developer"
        }
    }

    var sectionDescription: String {
        switch self {
        case .buttons: return "Assign actions to each remote button"
        case .trackpad: return "Configure cursor, scroll, and ring behavior"
        case .radialOverlay: return "Configure the radial command overlay labels and appearance"
        case .permissions: return "Manage accessibility and system permissions"
        case .bluetooth: return "View and manage paired Bluetooth devices"
        case .developer: return "Debug utilities and automated verification harness"
        }
    }

    var groupHeader: String {
        switch self {
        case .buttons, .trackpad, .radialOverlay, .permissions: return "CONFIGURATION"
        case .bluetooth: return "DEVICE"
        case .developer: return "DEVELOPER"
        }
    }
}

@MainActor
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var onSectionSelected: ((SettingsSection) -> Void)?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let statusPillView = StatusPillView()

    private enum Row {
        case header(String)
        case section(SettingsSection)
    }

    private let rows: [Row] = [
        .header("CONFIGURATION"),
        .section(.buttons),
        .section(.trackpad),
        .section(.radialOverlay),
        .section(.permissions),
        .header("DEVICE"),
        .section(.bluetooth),
        .header("DEVELOPER"),
        .section(.developer)
    ]

    private var selectedSection: SettingsSection = .buttons

    override func loadView() {
        let effectView = NSVisualEffectView()
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        view = effectView

        setupTableView()
        setupStatusPill()
        setupConstraints()

        // Select first section row
        let firstSectionRow = rows.firstIndex { if case .section = $0 { return true } else { return false } } ?? 1
        tableView.selectRowIndexes(IndexSet(integer: firstSectionRow), byExtendingSelection: false)
    }

    private func setupTableView() {
        tableView.style = .sourceList
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.focusRingType = .none

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.isEditable = false
        tableView.addTableColumn(column)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
    }

    private func setupStatusPill() {
        statusPillView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusPillView)
        statusPillView.setConnected(false)
    }

    private func setupConstraints() {
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: statusPillView.topAnchor, constant: -8),

            statusPillView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusPillView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            statusPillView.heightAnchor.constraint(equalToConstant: 26),
            statusPillView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -20)
        ])
    }

    func updateConnectionStatus(connected: Bool) {
        statusPillView.setConnected(connected)
    }

    func selectSection(_ section: SettingsSection) {
        guard let idx = rows.firstIndex(where: { if case .section(let s) = $0, s == section { return true } else { return false } }) else { return }
        tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        selectedSection = section
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .section = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return 22
        case .section: return 34
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell

        case .section(let section):
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: section.title)
            label.font = .systemFont(ofSize: 13)
            label.textColor = .labelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count, case .section(let section) = rows[row] else { return }
        selectedSection = section
        onSectionSelected?(section)
    }
}

// MARK: - StatusPillView

@MainActor
private final class StatusPillView: NSView {

    private let label = NSTextField(labelWithString: "")
    private var isConnected = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func setConnected(_ connected: Bool) {
        isConnected = connected
        label.stringValue = connected ? "● Remote Connected" : "● Disconnected"
        label.textColor = connected ? .systemGreen : .secondaryLabelColor
        needsDisplay = true
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let textSize = label.intrinsicContentSize
        return NSSize(width: textSize.width + 24, height: 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let pillRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)

        if isConnected {
            NSColor.systemGreen.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.systemGreen.withAlphaComponent(0.45).setStroke()
        } else {
            NSColor.separatorColor.withAlphaComponent(0.10).setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        }
        path.lineWidth = 1
        path.stroke()
    }
}
