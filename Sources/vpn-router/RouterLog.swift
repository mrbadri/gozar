import Darwin
import Foundation
import GozarCore
import OSLog

final class RouterLog {
    static let logger = Logger(subsystem: "ir.mrbadri.gozar", category: "router")
    private let path: URL
    private var descriptor: Int32 = -1
    private var currentSize: Int64 = 0
    private var lastSecond: Int = -1
    private var lastTimeString = "00:00:00"

    init(path: URL) {
        self.path = path
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
    }

    func started(at date: Date) {
        write("--- \(date.formatted(.iso8601)) router started")
    }

    func connection(_ stat: ConnStat) {
        let time = formatTime(stat.endedAt ?? stat.startedAt)
        let host = "\(stat.host):\(stat.port)"
        if let error = stat.error {
            let singleLine = error.components(separatedBy: .newlines).joined(separator: " ")
            write("\(time) ✗ \(host) [\(stat.route.rawValue)] \(singleLine)", failed: true)
        } else {
            write("\(time) → \(host) [\(stat.route.rawValue)]")
        }
    }

    private func formatTime(_ date: Date) -> String {
        let sec = Int(date.timeIntervalSince1970)
        if sec == lastSecond { return lastTimeString }
        var t = time_t(sec)
        var tmValue = tm()
        localtime_r(&t, &tmValue)
        let h = Int(tmValue.tm_hour)
        let m = Int(tmValue.tm_min)
        let s = Int(tmValue.tm_sec)
        let formatted = "\(twoDigits(h)):\(twoDigits(m)):\(twoDigits(s))"
        lastSecond = sec
        lastTimeString = formatted
        return formatted
    }

    private func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private func write(_ line: String, failed: Bool = false) {
        if failed { Self.logger.error("\(line, privacy: .private)") }
        else { Self.logger.debug("\(line, privacy: .private)") }
        if descriptor < 0 {
            descriptor = open(path.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
            if descriptor >= 0 {
                var metadata = stat()
                if fstat(descriptor, &metadata) == 0 { currentSize = Int64(metadata.st_size) }
            }
        }
        guard descriptor >= 0 else {
            Self.logger.error("Could not open router.log")
            return
        }
        if currentSize >= 20 * 1024 * 1024 {
            if ftruncate(descriptor, 0) != 0 {
                Self.logger.error("Could not rotate router.log")
            } else {
                currentSize = 0
            }
        }
        let output = line + "\n"
        output.utf8.withContiguousStorageIfAvailable { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else {
                    Self.logger.error("Could not write router.log")
                    return
                }
                offset += written
            }
            currentSize += Int64(offset)
        } ?? {
            let bytes = Array(output.utf8)
            bytes.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                    if written < 0, errno == EINTR { continue }
                    guard written > 0 else {
                        Self.logger.error("Could not write router.log")
                        return
                    }
                    offset += written
                }
                currentSize += Int64(offset)
            }
        }()
    }
}
