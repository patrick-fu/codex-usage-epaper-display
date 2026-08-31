import Foundation

struct ContentStyleDraftState {
    private(set) var committed: DisplayPreferences?
    private(set) var draft = DisplayPreferences.default
    private(set) var pending: DisplayPreferences?
    private(set) var pendingFailed = false
    private(set) var isWritable = true
    private(set) var storageClassification: StorageClassification?

    var isDirty: Bool {
        committed.map { draft != $0 } ?? false
    }

    var isAwaitingSaveAcknowledgement: Bool {
        pending != nil && !pendingFailed
    }

    var canEdit: Bool {
        isWritable && !isAwaitingSaveAcknowledgement
    }

    var canSave: Bool {
        canEdit && isDirty
    }

    mutating func apply(_ snapshot: RuntimeSnapshot, saveSucceeded: Bool? = nil) {
        isWritable = snapshot.isPersistenceWritable
        storageClassification = snapshot.storageClassification
        guard let previousCommitted = committed else {
            committed = snapshot.preferences
            draft = snapshot.preferences
            return
        }

        if pending != nil {
            if !pendingFailed {
                if saveSucceeded == false {
                    pendingFailed = true
                    return
                }

                if saveSucceeded == true {
                    assert(snapshot.preferences == pending)
                    committed = snapshot.preferences
                    draft = snapshot.preferences
                    self.pending = nil
                    pendingFailed = false
                    return
                }

                return
            }

            // A failed batch remains failed even when the runtime later clears its
            // classification. Refresh the committed baseline while preserving the
            // entire user draft until retry acknowledgement or discard.
            if isDirty {
                committed = snapshot.preferences
            }
            return
        }

        if isDirty {
            committed = snapshot.preferences
            draft.displayStyle = snapshot.preferences.displayStyle
            draft.customCodexPath = snapshot.preferences.customCodexPath
            return
        }

        if previousCommitted != snapshot.preferences {
            committed = snapshot.preferences
            draft = snapshot.preferences
        }
    }

    mutating func replaceDraft(_ preferences: DisplayPreferences) {
        draft = preferences
    }

    mutating func discard() {
        if let committed {
            draft = committed
        }
        pending = nil
        pendingFailed = false
    }

    mutating func beginSave(_ preferences: DisplayPreferences) {
        draft = preferences
        pending = preferences
        pendingFailed = false
    }

    func validatedForSave() throws -> DisplayPreferences {
        var candidate = draft
        candidate.customCodexPath = committed?.customCodexPath
        return try candidate.validated()
    }
}
