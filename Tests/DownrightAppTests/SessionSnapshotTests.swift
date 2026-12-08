import Foundation
import Testing

@testable import DownrightApp

/// Session records describe one window and the documents it showed. The old
/// file described one window per document; upgrading must keep the documents.
@Suite("Session snapshot")
struct SessionSnapshotTests {
    @Test func aWorkspaceAndItsDocumentsRoundTrip() throws {
        let saved = [
            SessionWorkspace(
                frame: NSStringFromRect(NSRect(x: 10, y: 20, width: 900, height: 700)),
                fullScreen: false,
                activeIndex: 1,
                documents: [
                    SessionDocument(path: "/tmp/one.md", mode: "live"),
                    SessionDocument(path: "/tmp/two.md", mode: "source"),
                ]
            )
        ]

        let decoded = try JSONDecoder().decode(
            [SessionWorkspace].self,
            from: JSONEncoder().encode(saved)
        )

        #expect(decoded == saved)
    }

    @Test func aLegacySessionBecomesOneWorkspacePerTabGroup() {
        let legacy = [
            LegacySessionWindow(
                path: "/tmp/alone.md", frame: "{{0, 0}, {900, 700}}", mode: "live",
                tabGroup: nil, tabOrder: nil, selectedTab: true, fullScreen: false
            ),
            LegacySessionWindow(
                path: "/tmp/first.md", frame: "{{0, 0}, {900, 700}}", mode: "live",
                tabGroup: 1, tabOrder: 0, selectedTab: false, fullScreen: false
            ),
            LegacySessionWindow(
                path: "/tmp/second.md", frame: "{{0, 0}, {900, 700}}", mode: "source",
                tabGroup: 1, tabOrder: 1, selectedTab: true, fullScreen: false
            ),
        ]

        let migrated = SessionWorkspace.migrated(from: legacy)

        #expect(migrated.count == 2)
        #expect(migrated[0].documents.map(\.path) == ["/tmp/alone.md"])
        #expect(migrated[0].activeIndex == 0)
        #expect(migrated[1].documents.map(\.path) == ["/tmp/first.md", "/tmp/second.md"])
        #expect(migrated[1].documents.last?.mode == "source")
        #expect(migrated[1].activeIndex == 1, "the selected tab heads the workspace")
    }
}
