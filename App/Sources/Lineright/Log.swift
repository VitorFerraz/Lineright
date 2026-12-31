import Foundation
import os

/// Logs to the unified log (subsystem io.github.vitorferraz.lineright) and to ~/Library/Logs/Lineright.log.
/// Never logs field text, only lengths and rule ids.
enum Log {
    private static let logger = Logger(subsystem: "io.github.vitorferraz.lineright", category: "app")
    private static let queue = DispatchQueue(label: "io.github.vitorferraz.lineright.log")
    /// Tests point it at a temporary file.
    static var fileURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Lineright.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func info(_ message: String) {
        logger.info("\(message, privacy: .private)")
        queue.async {
            let line = "\(stamp.string(from: Date())) \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: fileURL) {
                h.seekToEndOfFile(); h.write(data); try? h.close()
            } else {
                try? data.write(to: fileURL)
            }
        }
    }
}
