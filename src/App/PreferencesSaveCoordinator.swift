import Foundation

@MainActor
final class PreferencesSaveCoordinator {
    enum MutationKind: Equatable {
        case settings
        case contentStyle
        case displayStyle
        case reset
    }

    enum Resolution: Equatable {
        case acknowledged(MutationKind)
        case failed(MutationKind)
    }

    var submitWithReceipt: ((RuntimeCommand, UUID) -> Void)?

    private struct PendingMutation {
        var candidate: DisplayPreferences
        var kind: MutationKind
        var receiptID: UUID
        var operation: PreferenceMutationOperation
    }

    private(set) var latestCommitted = DisplayPreferences.default
    private(set) var isWritable = false
    private(set) var storageClassification: StorageClassification?
    private var pending: PendingMutation?
    private var hasSnapshot = false
    private var isResetAcknowledgementShape = false

    var pendingCandidate: DisplayPreferences? { pending?.candidate }
    var pendingKind: MutationKind? { pending?.kind }

    var canRequestSettings: Bool { canRequest(.settings, requiresWritable: true) }
    var canRequestContentStyle: Bool { canRequest(.contentStyle, requiresWritable: true) }
    var canRequestDisplayStyle: Bool { canRequest(.displayStyle, requiresWritable: true) }
    var canRequestReset: Bool { canRequest(.reset, requiresWritable: false) }

    var canMutatePreferences: Bool {
        canRequestSettings && canRequestContentStyle && canRequestDisplayStyle
    }

    @discardableResult
    func apply(_ snapshot: RuntimeSnapshot) -> Resolution? {
        isWritable = snapshot.isPersistenceWritable
        storageClassification = snapshot.storageClassification
        isResetAcknowledgementShape = Self.isResetAcknowledgement(snapshot)
        guard hasSnapshot else {
            hasSnapshot = true
            latestCommitted = snapshot.preferences
            return nil
        }

        guard let pending else {
            latestCommitted = snapshot.preferences
            return nil
        }

        guard let receipt = snapshot.preferenceMutationReceipt,
              receipt.id == pending.receiptID,
              receipt.operation == pending.operation else {
            return nil
        }

        if receipt.outcome == .failed {
            latestCommitted = snapshot.preferences
            self.pending = nil
            return .failed(pending.kind)
        }

        guard snapshot.preferences == pending.candidate else {
            latestCommitted = snapshot.preferences
            self.pending = nil
            return .failed(pending.kind)
        }
        if pending.kind == .reset,
           (!snapshot.showsFirstRunDisclosure || !snapshot.shouldPresentSettingsOnLaunch) {
            latestCommitted = snapshot.preferences
            self.pending = nil
            return .failed(pending.kind)
        }
        latestCommitted = snapshot.preferences
        self.pending = nil
        return .acknowledged(pending.kind)
    }

    @discardableResult
    func requestSettingsPath(_ path: String?) -> Bool {
        guard canRequestSettings else { return false }
        var candidate = latestCommitted
        candidate.customCodexPath = path
        guard let candidate = try? candidate.validated() else { return false }
        return begin(candidate: candidate, kind: .settings, command: .savePreferences(candidate))
    }

    @discardableResult
    func requestContentStyle(_ preferences: DisplayPreferences) -> DisplayPreferences? {
        guard canRequestContentStyle else { return nil }
        var candidate = preferences
        candidate.customCodexPath = latestCommitted.customCodexPath
        guard let candidate = try? candidate.validated() else { return nil }
        return begin(candidate: candidate, kind: .contentStyle, command: .savePreferences(candidate))
            ? candidate
            : nil
    }

    @discardableResult
    func requestDisplayStyle(_ style: DisplayStyle) -> Bool {
        guard canRequestDisplayStyle else { return false }
        guard latestCommitted.displayStyle != style else { return false }
        var candidate = latestCommitted
        candidate.displayStyle = style
        return begin(candidate: candidate, kind: .displayStyle, command: .setDisplayStyle(style))
    }

    @discardableResult
    func requestReset() -> Bool {
        guard canRequestReset else { return false }
        return begin(candidate: .default, kind: .reset, command: .resetUsageInkData)
    }

    private func canRequest(_ kind: MutationKind, requiresWritable: Bool) -> Bool {
        guard hasSnapshot, !requiresWritable || isWritable else { return false }
        guard pending == nil else { return false }
        if kind == .reset, isResetAcknowledgementShape { return false }
        return true
    }

    private func begin(
        candidate: DisplayPreferences,
        kind: MutationKind,
        command: RuntimeCommand
    ) -> Bool {
        guard let submitWithReceipt else { return false }
        let receiptID = UUID()
        pending = PendingMutation(
            candidate: candidate,
            kind: kind,
            receiptID: receiptID,
            operation: Self.operation(for: kind)
        )
        submitWithReceipt(command, receiptID)
        return true
    }

    private static func operation(for kind: MutationKind) -> PreferenceMutationOperation {
        switch kind {
        case .settings, .contentStyle: return .savePreferences
        case .displayStyle: return .setDisplayStyle
        case .reset: return .reset
        }
    }

    private static func isResetAcknowledgement(_ snapshot: RuntimeSnapshot) -> Bool {
        snapshot.preferences == .default
            && snapshot.showsFirstRunDisclosure
            && snapshot.shouldPresentSettingsOnLaunch
    }
}
