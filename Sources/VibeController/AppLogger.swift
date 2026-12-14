// Keep diagnostic call sites inert. Autoclosures also skip metadata collection.
final class AppLogger: Sendable {
    static let shared = AppLogger()
    private init() {}

    func log(_ category: String, _ message: @autoclosure () -> String,
             metadata: @autoclosure () -> [String: String] = [:]) {}
}
