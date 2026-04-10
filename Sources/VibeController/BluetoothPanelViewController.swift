import AppKit

@MainActor
final class BluetoothPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var onScanRequested: (() -> Void)?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let scanButton = NSButton(title: "Scan for Devices", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let emptyLabel = NSTextField(labelWithString: "No Siri Remote devices found")

    private var devices: [BluetoothRemoteDevice] = []
    private var isScanning = false

    override func loadView() {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        setupTableView()
        setupControls()

        let controlRow = NSStackView(views: [scanButton, spinner])
        controlRow.orientation = .horizontal
        controlRow.alignment = .centerY
        controlRow.spacing = 10
        controlRow.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(scrollView)
        container.addSubview(emptyLabel)
        container.addSubview(controlRow)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            controlRow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            controlRow.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),

            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            scrollView.topAnchor.constraint(equalTo: controlRow.bottomAnchor, constant: 16),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])

        view = container
    }

    private func setupTableView() {
        tableView.style = .inset
        tableView.headerView = makeHeaderView()
        tableView.backgroundColor = .controlBackgroundColor
        tableView.rowHeight = 32
        tableView.delegate = self
        tableView.dataSource = self
        tableView.focusRingType = .none
        tableView.selectionHighlightStyle = .none

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = "Device"
        nameCol.minWidth = 160
        nameCol.resizingMask = .autoresizingMask

        let addressCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("address"))
        addressCol.title = "Address"
        addressCol.minWidth = 120
        addressCol.width = 130
        addressCol.resizingMask = .autoresizingMask

        let statusCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("status"))
        statusCol.title = "Status"
        statusCol.minWidth = 80
        statusCol.width = 90
        statusCol.resizingMask = .autoresizingMask

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(addressCol)
        tableView.addTableColumn(statusCol)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = false

        // Use system-appropriate scroll view background
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .controlBackgroundColor
    }

    private func makeHeaderView() -> NSTableHeaderView {
        let hv = NSTableHeaderView()
        hv.frame = NSRect(x: 0, y: 0, width: 400, height: 22)
        return hv
    }

    private func setupControls() {
        scanButton.target = self
        scanButton.action = #selector(scanTapped)
        scanButton.bezelStyle = .rounded
        scanButton.controlSize = .regular
        scanButton.isEnabled = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
    }

    // MARK: - Update

    func updateDevices(_ devices: [BluetoothRemoteDevice], scanning: Bool) {
        self.devices = devices
        self.isScanning = scanning
        tableView.reloadData()
        emptyLabel.isHidden = !devices.isEmpty
        scanButton.isEnabled = !scanning
        if scanning {
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
    }

    // MARK: - Actions

    @objc private func scanTapped() {
        onScanRequested?()
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { devices.count }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let device = devices[row]
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])

        switch tableColumn?.identifier.rawValue {
        case "name":
            label.stringValue = device.name
            label.textColor = .labelColor
        case "address":
            label.stringValue = device.address
            label.textColor = .secondaryLabelColor
            label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        case "status":
            if device.isConnected {
                label.stringValue = "Connected"
                label.textColor = .systemGreen
            } else if device.isPaired {
                label.stringValue = "Paired"
                label.textColor = .secondaryLabelColor
            } else {
                label.stringValue = "Discovered"
                label.textColor = .tertiaryLabelColor
            }
        default:
            break
        }

        return cell
    }
}
