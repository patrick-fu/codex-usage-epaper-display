import Foundation
import os

enum DiagnosticsCategory: String, Sendable {
    case persistence
    case activity
    case unbind
    case rebuild
    case reset
}

enum DiagnosticsCanonicalState: String, Sendable {
    case quarantined
    case readOnly
    case cleared
    case idle
    case failed
    case unbound
    case rebuilt
    case rebuildDerived
}

enum DiagnosticsSchemaVersion: String, Sendable {
    case v1 = "1"
    case unsupported
}

enum DiagnosticsRPCMethod: String, Sendable {
    case initialize
    case initialized
    case accountRead = "account/read"
    case accountRateLimitsRead = "account/rateLimits/read"
}

enum DiagnosticsDurationBucket: String, Sendable {
    case underOneSecond = "under1s"
    case oneToFiveSeconds = "1sTo5s"
    case fiveToTenSeconds = "5sTo10s"
    case tenToThirtySeconds = "10sTo30s"
    case overThirtySeconds = "over30s"
}

struct DiagnosticsEvent: Sendable, Equatable {
    var category: DiagnosticsCategory
    var failureClassification: StorageClassification?
    var canonicalState: DiagnosticsCanonicalState?
    var schemaVersion: DiagnosticsSchemaVersion?
    var fieldPresent: Bool?
    var retryIndex: UInt8?
    var firmwareVersion: UInt8?
    var jsonrpcCode: Int32?
    var rpcMethod: DiagnosticsRPCMethod?
    var durationBucket: DiagnosticsDurationBucket?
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

    static func emit(
        _ category: DiagnosticsCategory,
        failureClassification: StorageClassification? = nil,
        canonicalState: DiagnosticsCanonicalState? = nil,
        schemaVersion: DiagnosticsSchemaVersion? = nil,
        fieldPresent: Bool? = nil,
        retryIndex: UInt8? = nil,
        firmwareVersion: UInt8? = nil,
        jsonrpcCode: Int32? = nil,
        rpcMethod: DiagnosticsRPCMethod? = nil,
        durationBucket: DiagnosticsDurationBucket? = nil
    ) {
        let event = DiagnosticsEvent(
            category: category,
            failureClassification: failureClassification,
            canonicalState: canonicalState,
            schemaVersion: schemaVersion,
            fieldPresent: fieldPresent,
            retryIndex: retryIndex,
            firmwareVersion: firmwareVersion,
            jsonrpcCode: jsonrpcCode,
            rpcMethod: rpcMethod,
            durationBucket: durationBucket
        )
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            lock.lock()
            recordedStorage.append(event)
            lock.unlock()
        }
        for line in publicLines(for: event) {
            logger.log("\(line, privacy: .public)")
        }
    }

    static func publicLines(for event: DiagnosticsEvent) -> [String] {
        var lines = [event.category.rawValue]
        if let value = event.failureClassification {
            lines.append("failureClassification=\(value.rawValue)")
        }
        if let value = event.canonicalState {
            lines.append("canonicalState=\(value.rawValue)")
        }
        if let value = event.schemaVersion {
            lines.append("schemaVersion=\(value.rawValue)")
        }
        if let value = event.fieldPresent {
            lines.append(value ? "fieldPresent=true" : "fieldPresent=false")
        }
        if let value = event.retryIndex {
            lines.append("retryIndex=\(value)")
        }
        if let value = event.firmwareVersion {
            lines.append("firmwareVersion=\(value)")
        }
        if let value = event.jsonrpcCode {
            lines.append("jsonrpcCode=\(value)")
        }
        if let value = event.rpcMethod {
            lines.append("rpcMethod=\(value.rawValue)")
        }
        if let value = event.durationBucket {
            lines.append("durationBucket=\(value.rawValue)")
        }
        return lines
    }
}
