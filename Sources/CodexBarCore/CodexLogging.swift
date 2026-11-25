import Foundation
import OSLog

struct CodexLogger {
    private let logger: Logger

    init(category: String) {
        self.logger = Logger(subsystem: "com.steipete.codexbar", category: category)
    }

    func debug(_ message: String, metadata: [String: String] = [:]) {
        self.logger.debug("\(self.render(message, metadata: metadata), privacy: .public)")
    }

    func warning(_ message: String, metadata: [String: String] = [:]) {
        self.logger.warning("\(self.render(message, metadata: metadata), privacy: .public)")
    }

    private func render(_ message: String, metadata: [String: String]) -> String {
        guard !metadata.isEmpty else { return message }
        let detail = metadata.keys.sorted().map { "\($0)=\(metadata[$0] ?? "")" }.joined(separator: " ")
        return "\(message) \(detail)"
    }
}

enum CodexBarLog {
    static func logger(_ category: String) -> CodexLogger {
        CodexLogger(category: category)
    }
}

enum LogCategories {
    static let tokenScan = "token-scan"
}
