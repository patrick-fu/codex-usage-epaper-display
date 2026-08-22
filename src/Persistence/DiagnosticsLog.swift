import Foundation
import os

enum DiagnosticsField: String, Sendable, CaseIterable {
    case appVersion
    case osVersion
    case codexVersion
    case rpcMethod
    case durationBucket
    case jsonrpcCode
    case failureClassification
    case fieldPresent
    case canonicalState
    case retryIndex
    case schemaVersion
    case firmwareVersion
}

enum DiagnosticsCategory: String, Sendable {
    case persistence
    case activity
    case unbind
    case rebuild
    case reset
}

struct DiagnosticsEvent: Sendable, Equatable {
    var category: DiagnosticsCategory
    var fields: [DiagnosticsField: String]
}

enum DiagnosticsLog {
    static let subsystem = "com.patrickfu.UsageInk"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var recordedStorage: [DiagnosticsEvent] = []
    private static let logger = Logger(subsystem: subsystem, category: "diagnostics")

    static var recorded: [DiagnosticsEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recordedStorage
    }

    static func resetForTests() {
        lock.lock()
        recordedStorage = []
        lock.unlock()
    }

    static func emit(category: DiagnosticsCategory, fields: [DiagnosticsField: String]) {
        let event = DiagnosticsEvent(category: category, fields: fields)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            lock.lock()
            recordedStorage.append(event)
            lock.unlock()
        }
        let payload = fields.keys.sorted { $0.rawValue < $1.rawValue }
            .map { key in "\(key.rawValue)=\(fields[key] ?? "")" }
            .joined(separator: " ")
        logger.log("\(category.rawValue, privacy: .public) \(payload, privacy: .public)")
    }
}
