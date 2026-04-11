import Foundation

/// Watches `~/.vibecontroller/radial_labels.json` for a dynamic override of the
/// radial overlay labels. When the file is present and decodable, the override
/// takes precedence over the user's stored manual config at overlay-show time.
///
/// The Claude Code Stop hook writes this file via an atomic rename, so we
/// watch the parent directory (not the file itself) to avoid the watcher
/// detaching when the inode is replaced.
@MainActor
final class RadialLabelsOverrideProvider {

    struct Override {
        let labels: RadialLabels
        let updatedAt: Date
        let source: String
        let sessionId: String?
        let cwd: String?
        /// Whether the JSON explicitly specified pressReturnAfterPaste. When
        /// nil, the provider inherited the value from the stored default.
        let pressReturnExplicit: Bool?
    }

    /// Fires on the main actor when the override file is created, updated,
    /// or deleted. Callers should re-read `currentOverride` inside the
    /// callback — this provider does not hand out cached state.
    var onOverrideChanged: (() -> Void)?

    /// Absolute path to the JSON file.
    let filePath: String

    /// Directory containing the JSON file. Also watched for creation events
    /// so the provider reacts the first time the hook writes the file.
    let directoryPath: String

    private var directoryHandle: FileHandle?
    private var directorySource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private let debounceInterval: TimeInterval = 0.15

    init(directoryPath: String = NSHomeDirectory() + "/.vibecontroller",
         fileName: String = "radial_labels.json") {
        self.directoryPath = directoryPath
        self.filePath = directoryPath + "/" + fileName
        ensureDirectoryExists()
        startWatching()
    }

    deinit {
        directorySource?.cancel()
        try? directoryHandle?.close()
    }

    // MARK: - Public API

    /// Decodes the JSON file into an `Override` if present and valid. Returns
    /// nil if the file is missing, malformed, or has an unsupported version.
    ///
    /// `inheritedPressReturn` is applied when the JSON does not explicitly
    /// specify `pressReturnAfterPaste`, so the effective labels always have
    /// a concrete value.
    func currentOverride(inheritedPressReturn: Bool) -> Override? {
        let url = URL(fileURLWithPath: filePath)
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        guard let raw = try? JSONDecoder().decode(OverrideDTO.self, from: data) else {
            AppLogger.shared.log(
                "override",
                "radial labels override file present but failed to decode",
                metadata: ["path": filePath]
            )
            return nil
        }
        guard raw.version == 1 else {
            AppLogger.shared.log(
                "override",
                "radial labels override rejected: unsupported version",
                metadata: ["path": filePath, "version": String(raw.version)]
            )
            return nil
        }
        guard let up = raw.options["up"],
              let down = raw.options["down"],
              let left = raw.options["left"],
              let right = raw.options["right"] else {
            AppLogger.shared.log(
                "override",
                "radial labels override rejected: missing direction",
                metadata: ["path": filePath, "keys": raw.options.keys.sorted().joined(separator: ",")]
            )
            return nil
        }

        let pressReturn = raw.pressReturnAfterPaste ?? inheritedPressReturn
        let labels = RadialLabels(
            up: RadialEntry(shortLabel: up.shortLabel, content: up.content),
            down: RadialEntry(shortLabel: down.shortLabel, content: down.content),
            left: RadialEntry(shortLabel: left.shortLabel, content: left.content),
            right: RadialEntry(shortLabel: right.shortLabel, content: right.content),
            pressReturnAfterPaste: pressReturn
        )

        let updatedAt: Date
        if let raw = raw.updatedAt,
           let parsed = RadialLabelsOverrideProvider.isoFormatter.date(from: raw) {
            updatedAt = parsed
        } else {
            // Fall back to file mtime if the JSON didn't carry a timestamp.
            let attrs = try? FileManager.default.attributesOfItem(atPath: filePath)
            updatedAt = (attrs?[.modificationDate] as? Date) ?? Date()
        }

        return Override(
            labels: labels,
            updatedAt: updatedAt,
            source: raw.source ?? "unknown",
            sessionId: raw.sessionId,
            cwd: raw.cwd,
            pressReturnExplicit: raw.pressReturnAfterPaste
        )
    }

    /// Deletes the override file so the next overlay show falls back to the
    /// user's manual config. Safe to call when the file does not exist.
    @discardableResult
    func clearOverride() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: filePath) else {
            return false
        }
        do {
            try fm.removeItem(atPath: filePath)
            AppLogger.shared.log("override", "radial labels override cleared", metadata: ["path": filePath])
            return true
        } catch {
            AppLogger.shared.log(
                "override",
                "failed to clear radial labels override",
                metadata: ["path": filePath, "error": error.localizedDescription]
            )
            return false
        }
    }

    /// Writes an override atomically (via `.tmp` + `os.replace`-equivalent).
    /// Used by the debug harness so the automated loop can prime the override
    /// without shelling out to a script.
    @discardableResult
    func writeOverride(_ override: Override) -> Bool {
        ensureDirectoryExists()
        let dto = OverrideDTO(
            version: 1,
            updatedAt: RadialLabelsOverrideProvider.isoFormatter.string(from: override.updatedAt),
            source: override.source,
            sessionId: override.sessionId,
            cwd: override.cwd,
            pressReturnAfterPaste: override.pressReturnExplicit,
            options: [
                "up":    EntryDTO(shortLabel: override.labels.up.shortLabel,    content: override.labels.up.content),
                "down":  EntryDTO(shortLabel: override.labels.down.shortLabel,  content: override.labels.down.content),
                "left":  EntryDTO(shortLabel: override.labels.left.shortLabel,  content: override.labels.left.content),
                "right": EntryDTO(shortLabel: override.labels.right.shortLabel, content: override.labels.right.content)
            ]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(dto) else {
            return false
        }
        let tmpPath = filePath + ".tmp"
        let tmpURL = URL(fileURLWithPath: tmpPath)
        do {
            try data.write(to: tmpURL, options: .atomic)
            // Atomically replace the target with the tmp file.
            let destURL = URL(fileURLWithPath: filePath)
            _ = try FileManager.default.replaceItemAt(destURL, withItemAt: tmpURL)
            AppLogger.shared.log("override", "radial labels override written", metadata: ["path": filePath])
            return true
        } catch {
            // If replaceItemAt failed but tmp exists, clean it up.
            try? FileManager.default.removeItem(atPath: tmpPath)
            AppLogger.shared.log(
                "override",
                "failed to write radial labels override",
                metadata: ["path": filePath, "error": error.localizedDescription]
            )
            return false
        }
    }

    // MARK: - Directory watch

    private func ensureDirectoryExists() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryPath) {
            try? fm.createDirectory(atPath: directoryPath, withIntermediateDirectories: true)
        }
    }

    private func startWatching() {
        // Open the parent directory as a file descriptor. DispatchSource file
        // watches survive atomic replace of files *inside* the directory.
        let fd = open(directoryPath, O_EVTONLY)
        guard fd >= 0 else {
            AppLogger.shared.log(
                "override",
                "failed to open override directory for watching",
                metadata: ["path": directoryPath]
            )
            return
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedChange()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()

        self.directoryHandle = handle
        self.directorySource = source
    }

    private func scheduleDebouncedChange() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.onOverrideChanged?()
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }

    // MARK: - Wire format

    private struct OverrideDTO: Codable {
        var version: Int
        var updatedAt: String?
        var source: String?
        var sessionId: String?
        var cwd: String?
        var pressReturnAfterPaste: Bool?
        var options: [String: EntryDTO]
    }

    private struct EntryDTO: Codable {
        var shortLabel: String
        var content: String
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
