import Foundation

/// Lifetime of one built document interface.
///
/// A document's model (storage, parser, file watcher) outlives its view
/// hierarchy so an inactive document can release its surfaces and rebuild later.
/// Every callback and delayed completion created while an interface is built
/// belongs to the session that built it. `invalidate()` ends that lifetime on
/// release or close, turning any late callback into a no-op instead of letting
/// it reach surfaces that have been torn down.
@MainActor
final class DocumentInterfaceSession {
    private(set) var isActive = true

    func invalidate() {
        isActive = false
    }

    /// Binds a zero-argument model callback to this session and owner.
    func callback<Owner: AnyObject>(
        owner: Owner,
        _ body: @escaping @MainActor (Owner) -> Void
    ) -> @MainActor () -> Void {
        { [weak self, weak owner] in
            guard let self, let owner, self.isActive else { return }
            body(owner)
        }
    }

    /// Binds a one-argument model callback to this session and owner.
    func callback<Owner: AnyObject, A>(
        owner: Owner,
        _ body: @escaping @MainActor (Owner, A) -> Void
    ) -> @MainActor (A) -> Void {
        { [weak self, weak owner] value in
            guard let self, let owner, self.isActive else { return }
            body(owner, value)
        }
    }

    /// Binds a two-argument model callback to this session and owner.
    func callback<Owner: AnyObject, A, B>(
        owner: Owner,
        _ body: @escaping @MainActor (Owner, A, B) -> Void
    ) -> @MainActor (A, B) -> Void {
        { [weak self, weak owner] first, second in
            guard let self, let owner, self.isActive else { return }
            body(owner, first, second)
        }
    }

    /// Binds a three-argument model callback to this session and owner.
    func callback<Owner: AnyObject, A, B, C>(
        owner: Owner,
        _ body: @escaping @MainActor (Owner, A, B, C) -> Void
    ) -> @MainActor (A, B, C) -> Void {
        { [weak self, weak owner] first, second, third in
            guard let self, let owner, self.isActive else { return }
            body(owner, first, second, third)
        }
    }
}

extension MarkdownDocument {
    /// Removes every callback a document interface installed. The model keeps
    /// its storage, watcher and parse state; a rebuilt interface wires fresh
    /// callbacks through a new `DocumentInterfaceSession`.
    func disconnectInterfaceCallbacks() {
        onWillApplyEdits = nil
        onReparse = nil
        onParseActivity = nil
        onExternalEvent = nil
        onSourceEdit = nil
        onDirtyChanged = nil
        onPresentationStateChanged = nil
        onWillApplyUndoRedo = nil
        onSaveFailure = nil
        currentTopOffsetProvider = nil
        prepareForExternalReplacement = nil
        onExternalWriteActivity = nil
        onFileRenamed = nil
        changes.onChange = nil
    }
}
