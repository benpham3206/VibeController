import Foundation

final class AppLogger: @unchecked Sendable {
    static let shared = AppLogger()

    private let logFileURL: URL
    private let queue = DispatchQueue(label: "VibeController.AppLogger")

    private init() {
        let fileManager = FileManager.default
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = appSupport.appendingPathComponent("VibeController", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        logFileURL = directory.appendingPathComponent("app.log")
        if !fileManager.fileExists(atPath: logFileURL.path) {
            fileManager.createFile(atPath: logFileURL.path, contents: nil)
        }
    }

    func log(_ category: String, _ message: String, metadata: [String: String] = [:]) {
        queue.async { [logFileURL] in
            let formatter = ISO8601DateFormatter()
            let timestamp = formatter.string(from: Date())
            let metadataString: String
            if metadata.isEmpty {
                metadataString = ""
            } else {
                metadataString = " " + metadata
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: " ")
            }
            let line = "\(timestamp) [\(category)] \(message)\(metadataString)\n"
            if let data = line.data(using: .utf8),
               let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
            fputs(line, stderr)
        }
    }

    func logFilePath() -> String {
        logFileURL.path
    }
}
