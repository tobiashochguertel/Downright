import Foundation
import Testing
@testable import drdownright

@Suite("Named session YAML")
struct NamedSessionFormatTests {
    private let example = """
    version: 1
    name: "Agent review"
    savedAt: "2026-12-19T12:34:56Z"
    unknownTopLevel: ignored
    workspaces:
      - frame: "{{100, 100}, {900, 620}}"
        fullScreen: false
        activeIndex: 1
        tabGroup: 1
        unknownWorkspaceField: 42
        documents:
          - path: "/Users/example/project/README.md"
            mode: "live"
            ignored: yes
          - path: "/Users/example/project/docs/plan.md"
            mode: "source"
      - frame: "{{220, 140}, {1020, 728}}"
        fullScreen: true
        activeIndex: null
        documents: []
    """

    @Test func parsesTheDocumentedExampleAndIgnoresUnknownFields() throws {
        let session = try NamedSession.parse(example)
        #expect(session.version == 1)
        #expect(session.name == "Agent review")
        #expect(session.workspaces.count == 2)
        #expect(session.workspaces[0].frame == "{{100, 100}, {900, 620}}")
        #expect(session.workspaces[0].fullScreen == false)
        #expect(session.workspaces[0].activeIndex == 1)
        #expect(session.workspaces[0].tabGroup == 1)
        #expect(session.workspaces[0].documents.map(\.path) == [
            "/Users/example/project/README.md", "/Users/example/project/docs/plan.md",
        ])
        #expect(session.workspaces[0].documents.map(\.mode) == ["live", "source"])
        #expect(session.workspaces[1].fullScreen == true)
        #expect(session.workspaces[1].activeIndex == nil)
        #expect(session.workspaces[1].documents.isEmpty)
    }

    @Test func writerRoundTripsEscapedStringsAndDefaults() throws {
        let original = NamedSession(
            name: "Work \"draft\"\n— review",
            savedAt: Date(timeIntervalSince1970: 1_800_000_000),
            workspaces: [
                NamedSessionWorkspace(
                    frame: "{{0, 0}, {900, 600}}",
                    documents: [
                        NamedSessionDocument(path: "/tmp/a path/ü.md", mode: "read"),
                    ]
                ),
            ]
        )
        let yaml = original.yaml()
        let decoded = try NamedSession.parse(yaml)
        #expect(decoded.name == original.name)
        #expect(decoded.workspaces == original.workspaces)
        #expect(decoded.savedAt.timeIntervalSince1970 == original.savedAt.timeIntervalSince1970)
        #expect(yaml.contains("mode: \"read\""))
    }

    @Test func rejectsMalformedWrongVersionAndRelativePaths() {
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(of: "version: 1", with: "version: 2"))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(of: "workspaces:", with: "workspaces: []\noldWorkspaces:"))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(of: "savedAt: \"2026-12-19T12:34:56Z\"", with: "savedAt: not-a-date"))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(
                of: "/Users/example/project/README.md", with: "relative/README.md"
            ))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(of: "mode: \"source\"", with: "mode: \"bogus\""))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse(example.replacingOccurrences(of: "documents: []", with: "documents: []\n      duplicate: x"))
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse("version: 1\nname: \"Empty\"\nsavedAt: \"2026-12-19T12:34:56Z\"\nworkspaces: []\n")
        }
        #expect(throws: NamedSessionError.self) {
            try NamedSession.parse("version: 1\nname: [flow]\nsavedAt: \"2026-12-19T12:34:56Z\"\nworkspaces: []\n")
        }
    }

    @Test func cliParsesSessionSaveAndLoadForms() throws {
        let save = try MarkdownCLI.parse(["session", "save", "--name", "Work", "-o", "/tmp/work.yaml"])
        guard case .session(let saveOptions) = save else {
            Issue.record("expected session save")
            return
        }
        #expect(saveOptions.mode == .save)
        #expect(saveOptions.name == "Work")
        #expect(saveOptions.file == "/tmp/work.yaml")

        let defaultSave = try MarkdownCLI.parse(["session", "save"])
        guard case .session(let defaults) = defaultSave else {
            Issue.record("expected default session save")
            return
        }
        #expect(defaults.mode == .save)
        #expect(defaults.file == nil)
        #expect(defaults.name == nil)

        let load = try MarkdownCLI.parse(["session", "load", "/tmp/work.yaml"])
        guard case .session(let loadOptions) = load else {
            Issue.record("expected session load")
            return
        }
        #expect(loadOptions.mode == .load)
        #expect(loadOptions.file == "/tmp/work.yaml")
        let merge = try MarkdownCLI.parse(["session", "merge", "/tmp/work.yaml"])
        guard case .session(let mergeOptions) = merge else {
            Issue.record("expected session merge")
            return
        }
        #expect(mergeOptions.mode == .merge)
        #expect(mergeOptions.file == "/tmp/work.yaml")
        #expect(throws: MarkdownCLI.ParseError.self) {
            try MarkdownCLI.parse(["session", "load"])
        }
        #expect(throws: MarkdownCLI.ParseError.self) {
            try MarkdownCLI.parse(["session", "merge"])
        }
        #expect(throws: MarkdownCLI.ParseError.self) {
            try MarkdownCLI.parse(["session", "wat"])
        }
    }

    @Test func sessionHandoffCarriesOnlyAnOwnerOnlyIdAndIsOneShot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-handoff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let request = CommandLineSessionRequest(
            action: .save,
            file: URL(fileURLWithPath: "/tmp/My Sessions/work.yaml"),
            name: "Work"
        )
        let delivered = try request.handoffURL(directory: directory)
        #expect(!delivered.absoluteString.contains("work.yaml"))
        let decoded = try #require(CommandLineSessionRequest.receive(delivered, directory: directory))
        #expect(decoded.action == .save)
        #expect(decoded.file?.path == "/tmp/My Sessions/work.yaml")
        #expect(decoded.name == "Work")
        #expect(CommandLineSessionRequest.receive(delivered, directory: directory) == nil, "one shot")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)

        let merge = CommandLineSessionRequest(
            action: .merge,
            file: URL(fileURLWithPath: "/tmp/Other.yaml"),
            name: nil
        )
        let mergeDelivered = try merge.handoffURL(directory: directory)
        #expect(!mergeDelivered.absoluteString.contains("Other.yaml"))
        let decodedMerge = try #require(CommandLineSessionRequest.receive(mergeDelivered, directory: directory))
        #expect(decodedMerge.action == .merge)
        #expect(decodedMerge.file?.path == "/tmp/Other.yaml")

        for forged in [
            "downright-cli://session?action=load&file=/etc/hosts&request=\(UUID().uuidString)",
            "downright-cli://session?action=merge&request=\(UUID().uuidString)",
            "downright-cli://session?action=save&request=../../etc/hosts",
            "downright-cli://session?action=unknown&request=\(UUID().uuidString)",
        ] {
            #expect(CommandLineSessionRequest.receive(try #require(URL(string: forged)), directory: directory) == nil)
        }
    }
}
