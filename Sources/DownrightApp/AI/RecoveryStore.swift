import Foundation

/// A dirty document's journaled text, found when the file is opened again.
struct RecoveryRecord: Equatable {
    let path: String
    let text: String
    let updatedAt: Date
}

/// Crash-safe storage for unsaved buffers.
///
/// A document writes its current text here while it is dirty, not only on
/// close: SIGKILL cannot run any cleanup, so the only recoverable state is
/// state already on disk. The journal never replaces the user's source file;
/// reopening adopts it as an unsaved buffer and clears it only when the
/// document is saved, discarded, or closed cleanly.
final class RecoveryStore {
    static let shared = RecoveryStore()

    private static let magic = Data("DOWNRIGHT-RECOVERY-1\n".utf8)

    private struct Header: Codable {
        let path: String
        let updatedAt: Date
        let byteCount: Int
    }

    private let directory: URL
    private let fm = FileManager.default

    /// `directory` is injectable so tests use a disposable folder.
    init(directory: URL = AppPaths.recoveryDirectory) {
        self.directory = directory.standardizedFileURL
        try? fm.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    private func canonical(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func fileURL(for url: URL) -> URL {
        directory.appendingPathComponent(
            SnapshotStore.documentKey(for: canonical(url)) + ".recovery",
            isDirectory: false
        )
    }

    /// Writes the dirty text atomically. A crash leaves either the previous
    /// complete journal or the new complete journal, never a half-written one.
    @discardableResult
    func save(_ text: String, for url: URL, updatedAt: Date = Date()) -> Bool {
        let path = canonical(url).path
        let body = Data(text.utf8)
        guard let headerData = try? JSONEncoder.snapshotEncoder.encode(Header(
            path: path,
            updatedAt: updatedAt,
            byteCount: body.count
        )) else { return false }
        var data = RecoveryStore.magic
        data.append(headerData)
        data.append(0x0A)
        data.append(body)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: url), options: .atomic)
            return true
        } catch {
            AppLog.write(.error, "recovery", "journal write failed: \(error.localizedDescription)")
            return false
        }
    }

    func load(for url: URL) -> RecoveryRecord? {
        let target = fileURL(for: url)
        guard let data = try? Data(contentsOf: target),
              data.starts(with: RecoveryStore.magic)
        else { return nil }
        let headerStart = RecoveryStore.magic.count
        guard let newline = data[headerStart...].firstIndex(of: 0x0A) else { return nil }
        let headerData = data[headerStart..<newline]
        let body = data[data.index(after: newline)...]
        guard let header = try? JSONDecoder.snapshotDecoder.decode(
            Header.self, from: Data(headerData)
        ),
            header.path == canonical(url).path,
            header.byteCount == body.count,
            let text = String(data: Data(body), encoding: .utf8)
        else {
            AppLog.write(.error, "recovery", "journal unreadable path=\(target.lastPathComponent)")
            return nil
        }
        return RecoveryRecord(path: header.path, text: text, updatedAt: header.updatedAt)
    }

    func hasRecord(for url: URL) -> Bool {
        fm.fileExists(atPath: fileURL(for: url).path)
    }

    func remove(for url: URL) {
        try? fm.removeItem(at: fileURL(for: url))
    }
}
