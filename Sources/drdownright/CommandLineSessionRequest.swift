import Darwin
import Foundation

/// A request from `down session save|load|merge` to Downright. Uses the same
/// owner-only one-shot handoff as `CommandLineOpenRequest`: the delivered URL
/// carries only a random ID, never a path or name.
public struct CommandLineSessionRequest: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case save
        case load
        case merge
    }

    static let scheme = "downright-cli"
    private static let handoffLifetime: TimeInterval = 120
    private static let maximumPayloadBytes = 32 * 1024

    public let action: Action
    public let file: URL?
    public let name: String?

    public init(action: Action, file: URL?, name: String? = nil) {
        self.action = action
        self.file = file
        self.name = name
    }

    public static var handoffDirectory: URL {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard length > 0, length <= buffer.count else { return FileManager.default.temporaryDirectory }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
    }

    public static var callerContainer: String? {
        guard let id = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"],
              isValidContainerID(id) else { return nil }
        let path = handoffDirectory.standardizedFileURL.path
        return path.hasSuffix("/Library/Containers/\(id)/Data/tmp") ? id : nil
    }

    public func handoffURL(directory: URL = handoffDirectory, container: String? = callerContainer) throws -> URL {
        let payload = Array(payloadURL.absoluteString.utf8)
        guard payload.count <= Self.maximumPayloadBytes else {
            throw NamedSessionError(message: "session request exceeds \(Self.maximumPayloadBytes) bytes")
        }
        let id = UUID().uuidString
        let file = Self.handoffFile(id: id, in: directory)
        let descriptor = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(descriptor) }
        var written = 0
        while written < payload.count {
            let result = payload[written...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            guard result > 0 else {
                unlink(file.path)
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            written += result
        }
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "session"
        parts.queryItems = [URLQueryItem(name: "request", value: id)]
            + (container.map { [URLQueryItem(name: "container", value: $0)] } ?? [])
        return parts.url!
    }

    public static func discardHandoff(_ url: URL, directory: URL = handoffDirectory) {
        guard let handoff = handoff(in: url) else { return }
        unlink(handoffFile(id: handoff.id, in: directory).path)
    }

    /// Reads and consumes a session request. Anything not written by this CLI
    /// for this user, expired, or malformed is ignored (and consumed if it was
    /// a matching handoff file).
    public static func receive(
        _ url: URL, directory: URL = handoffDirectory, containers: URL = userContainersDirectory,
        now: Date = Date()
    ) -> CommandLineSessionRequest? {
        guard let handoff = handoff(in: url) else { return nil }
        let source = handoff.container.map {
            containers.appendingPathComponent($0, isDirectory: true)
                .appendingPathComponent("Data/tmp", isDirectory: true)
        } ?? directory
        let path = handoffFile(id: handoff.id, in: source).path
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        unlink(path)
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid(),
              status.st_mode & 0o077 == 0,
              status.st_size > 0, status.st_size <= maximumPayloadBytes
        else { return nil }
        let modified = Date(timeIntervalSince1970: TimeInterval(status.st_mtimespec.tv_sec))
        guard abs(now.timeIntervalSince(modified)) <= handoffLifetime else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(status.st_size))
        var filled = 0
        while filled < bytes.count {
            let result = bytes[filled...].withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if result < 0, errno == EINTR { continue }
            guard result > 0 else { return nil }
            filled += result
        }
        guard let string = String(bytes: bytes, encoding: .utf8),
              let payload = URL(string: string)
        else { return nil }
        return CommandLineSessionRequest(payloadURL: payload)
    }

    public static var userContainersDirectory: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) }
            ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Containers", isDirectory: true)
    }

    private static func isValidContainerID(_ id: String) -> Bool {
        guard (1...255).contains(id.utf8.count), !id.hasPrefix("."), !id.contains("..") else { return false }
        return id.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                || $0 == "." || $0 == "-" || $0 == "_"
        }
    }

    private static func handoff(in url: URL) -> (id: String, container: String?)? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == scheme, parts.host == "session", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let items = parts.queryItems, (1...2).contains(items.count)
        else { return nil }
        var id: String?
        var container: String?
        for item in items {
            guard let value = item.value else { return nil }
            switch item.name {
            case "request" where id == nil:
                guard let uuid = UUID(uuidString: value), uuid.uuidString == value else { return nil }
                id = value
            case "container" where container == nil:
                guard isValidContainerID(value) else { return nil }
                container = value
            default:
                return nil
            }
        }
        return id.map { ($0, container) }
    }

    private static func handoffFile(id: String, in directory: URL) -> URL {
        directory.appendingPathComponent("downright-cli-\(id).request", isDirectory: false)
    }

    // MARK: Payload

    var payloadURL: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "session"
        var items = [URLQueryItem(name: "action", value: action.rawValue)]
        if let file { items.append(URLQueryItem(name: "file", value: file.standardizedFileURL.path)) }
        if let name { items.append(URLQueryItem(name: "name", value: name)) }
        parts.queryItems = items
        return parts.url!
    }

    init?(payloadURL url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == Self.scheme, parts.host == "session", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let items = parts.queryItems
        else { return nil }
        var action: Action?
        var file: URL?
        var name: String?
        for item in items {
            guard let value = item.value else { return nil }
            switch item.name {
            case "action" where action == nil:
                guard let parsed = Action(rawValue: value) else { return nil }
                action = parsed
            case "file" where file == nil:
                guard value.hasPrefix("/"), !value.contains("\0") else { return nil }
                file = URL(fileURLWithPath: value).standardizedFileURL
            case "name" where name == nil:
                guard !value.isEmpty, !value.contains("\0") else { return nil }
                name = value
            default:
                return nil
            }
        }
        guard let action else { return nil }
        if (action == .load || action == .merge), file == nil { return nil }
        self.action = action
        self.file = file
        self.name = name
    }
}
