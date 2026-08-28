import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct ResetAnnouncementCacheStoreTests {
    private let now = Date(timeIntervalSince1970: 1_787_913_000)

    @Test
    func `cache round trips both providers`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let snapshots: [UsageProvider: ResetAnnouncementSnapshot] = [
            .codex: self.snapshot(provider: .codex, fetchedAt: self.now.addingTimeInterval(-60)),
            .claude: self.snapshot(provider: .claude, fetchedAt: self.now.addingTimeInterval(-120)),
        ]

        try fixture.store.save(snapshots)

        #expect(fixture.store.load(now: self.now) == snapshots)
    }

    @Test
    func `saving a combined envelope preserves the other provider`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let originalClaude = self.snapshot(provider: .claude, fetchedAt: self.now.addingTimeInterval(-120))
        try fixture.store.save([
            .codex: self.snapshot(provider: .codex, fetchedAt: self.now.addingTimeInterval(-60)),
            .claude: originalClaude,
        ])
        var combined = fixture.store.load(now: self.now)
        let updatedCodex = self.snapshot(
            provider: .codex,
            fetchedAt: self.now,
            summary: "New Codex reset")
        combined[.codex] = updatedCodex

        try fixture.store.save(combined)

        let reloaded = fixture.store.load(now: self.now)
        #expect(reloaded[.codex] == updatedCodex)
        #expect(reloaded[.claude] == originalClaude)
    }

    @Test
    func `corrupt cache fails open with no snapshots`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fixture.fileURL)

        #expect(fixture.store.load(now: self.now).isEmpty)
    }

    @Test
    func `unsupported envelope version fails open`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try fixture.store.save([.codex: self.snapshot(provider: .codex, fetchedAt: self.now)])
        try self.rewriteJSON(at: fixture.fileURL) { object in
            object["version"] = 2
        }

        #expect(fixture.store.load(now: self.now).isEmpty)
    }

    @Test
    func `provider mismatched entries fail open`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try fixture.store.save([.codex: self.snapshot(provider: .codex, fetchedAt: self.now)])
        try self.rewriteJSON(at: fixture.fileURL) { object in
            guard var snapshots = object["snapshots"] as? [String: Any],
                  let codex = snapshots.removeValue(forKey: "codex")
            else {
                return
            }
            snapshots["claude"] = codex
            object["snapshots"] = snapshots
        }

        #expect(fixture.store.load(now: self.now).isEmpty)
    }

    @Test
    func `entries fetched more than seven days ago are hidden`() throws {
        let fixture = self.makeStore()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let stale = self.snapshot(
            provider: .codex,
            fetchedAt: self.now.addingTimeInterval(-(7 * 24 * 60 * 60 + 1)))
        let fresh = self.snapshot(provider: .claude, fetchedAt: self.now.addingTimeInterval(-60))
        try fixture.store.save([.codex: stale, .claude: fresh])

        let loaded = fixture.store.load(now: self.now)

        #expect(loaded[.codex] == nil)
        #expect(loaded[.claude] == fresh)
    }

    private func makeStore() -> (store: ResetAnnouncementCacheStore, directory: URL, fileURL: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexBar-reset-cache-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("reset-announcements-v1.json")
        return (ResetAnnouncementCacheStore(fileURL: fileURL), directory, fileURL)
    }

    private func snapshot(
        provider: UsageProvider,
        fetchedAt: Date,
        summary: String = "Reset completed") -> ResetAnnouncementSnapshot
    {
        let trackerURL = provider == .codex
            ? URL(string: "https://codex-resets.com/")!
            : URL(string: "https://claude-resets.com/")!
        let sourceAccount = provider == .codex ? "thsottiaux" : "ClaudeDevs"
        let announcement = ResetAnnouncement(
            id: provider.rawValue,
            provider: provider,
            kind: .regularReset,
            verification: .curated,
            announcedAt: fetchedAt.addingTimeInterval(-60),
            scope: "all users",
            summary: summary,
            sourceURL: URL(string: "https://x.com/\(sourceAccount)/status/123"),
            trackerURL: trackerURL)
        return ResetAnnouncementSnapshot(
            provider: provider,
            featured: announcement,
            latestReset: announcement,
            latestPolicyChange: nil,
            sourceUpdatedAt: fetchedAt.addingTimeInterval(-30),
            fetchedAt: fetchedAt)
    }

    private func rewriteJSON(at url: URL, mutation: (inout [String: Any]) -> Void) throws {
        let data = try Data(contentsOf: url)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        mutation(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: url, options: .atomic)
    }
}
