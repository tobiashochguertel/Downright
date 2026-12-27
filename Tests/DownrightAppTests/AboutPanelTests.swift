import AppKit
import Foundation
import Testing
import drdownright
@testable import DownrightApp

@Suite(.serialized)
@MainActor
struct AboutPanelTests {
    private let fullCommit = "5c4a170" + String(repeating: "a", count: 33)

    private func buildInfo(dirty: Bool = false) -> BuildInfo {
        BuildInfo(
            version: "2.10.0",
            build: "877",
            gitCommit: fullCommit,
            gitBranch: "main",
            gitDate: "2026-12-27T15:02:25+01:00",
            gitDirty: dirty
        )
    }

    @Test func creditsShowCommitBranchAndDate() throws {
        let info = buildInfo()
        #expect(AboutPanel.gitSummary(for: info) == "5c4a170 · main · 2026-12-27")
        let credits = try #require(AboutPanel.credits(for: info))
        #expect(credits.string == "Git: 5c4a170 · main · 2026-12-27")
    }

    @Test func creditsMarkDirtyBuilds() throws {
        let info = buildInfo(dirty: true)
        #expect(AboutPanel.gitSummary(for: info) == "5c4a170 · main · 2026-12-27 · Modified")
        #expect(AboutPanel.credits(for: info)?.string == "Git: 5c4a170 · main · 2026-12-27 · Modified")
    }

    @Test func creditsOmitMissingGitMetadata() {
        let info = BuildInfo(version: "2.9.0", build: "700")
        #expect(AboutPanel.gitSummary(for: info) == nil)
        #expect(AboutPanel.credits(for: info) == nil)
    }

    @Test func creditsUseActiveLocalization() throws {
        let credits = L10n.withLanguage("zh-Hans") {
            AboutPanel.credits(for: buildInfo())
        }
        #expect(try #require(credits).string == "Git：5c4a170 · main · 2026-12-27")
        #expect(L10n.withLanguage("zh-Hans") { AboutPanel.gitSummary(for: buildInfo(dirty: true)) }
            == "5c4a170 · main · 2026-12-27 · 修改")
    }

    @Test func aboutMenuTargetsTheAboutPanelAction() throws {
        _ = NSApplication.shared
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.action == #selector(AppDelegate.showAboutPanel(_:)) { return item }
                if let submenu = item.submenu, let match = find(submenu) { return match }
            }
            return nil
        }
        let item = try #require(find(MainMenu.build()))
        #expect(item.title == L10n.tr("About Downright"))
        #expect(item.action == #selector(AppDelegate.showAboutPanel(_:)))
    }
}
