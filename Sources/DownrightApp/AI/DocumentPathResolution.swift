import Foundation
import MarkdownCore

/// Owns path-token resolution for one document and keeps asynchronous warm
/// completions scoped to the interface that requested them.
///
/// Path resolution belongs to the document model: the resolver and its cache
/// survive an inactive document releasing its view hierarchy. Only the
/// notification that fresh resolutions are ready belongs to a surface, so a
/// `warm` started before release or before a rebuild is dropped once that
/// surface generation has moved on.
@MainActor
final class DocumentPathResolution {
    enum SurfaceUpdate {
        case resolutionsWarmed
    }

    private(set) var resolver: PathResolver?
    private(set) var resolvesPathTokens: Bool
    private(set) var isClearingDisabledState = false
    private var surfaceGeneration: UInt = 0
    private var onSurfaceUpdate: ((SurfaceUpdate) -> Void)?

    init(enabled: Bool) {
        resolvesPathTokens = enabled
    }

    // MARK: - Document identity and queries

    func attachDocument(at url: URL) {
        resolver = PathResolver(documentURL: url)
    }

    func documentRenamed(to url: URL) {
        resolver = PathResolver(documentURL: url)
    }

    func invalidateCache() {
        resolver?.invalidate()
    }

    func resolve(_ token: PathToken) -> PathResolver.Resolution? {
        resolver?.resolve(token)
    }

    func cachedResolution(for token: PathToken) -> PathResolver.Resolution? {
        resolver?.cachedResolution(for: token)
    }

    // MARK: - Preference state

    /// Updates the enabled flag and returns whether it changed.
    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        guard enabled != resolvesPathTokens else { return false }
        resolvesPathTokens = enabled
        return true
    }

    func beginClearingDisabledState() {
        isClearingDisabledState = true
    }

    func cancelClearingDisabledState() {
        isClearingDisabledState = false
    }

    // MARK: - Interface binding

    /// Binds the currently built interface to receive resolution updates.
    /// Each bind starts a new surface generation; completions from an older
    /// surface are ignored.
    func bindSurface(_ onUpdate: @escaping (SurfaceUpdate) -> Void) {
        surfaceGeneration &+= 1
        onSurfaceUpdate = onUpdate
    }

    func unbindSurface() {
        surfaceGeneration &+= 1
        onSurfaceUpdate = nil
    }

    // MARK: - Background warming

    func warm(_ tokens: [PathToken]) {
        guard resolvesPathTokens, let resolver, let onSurfaceUpdate else { return }
        let generation = surfaceGeneration
        resolver.warm(tokens) { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.surfaceGeneration == generation,
                      self.resolvesPathTokens
                else { return }
                onSurfaceUpdate(.resolutionsWarmed)
            }
        }
    }
}
