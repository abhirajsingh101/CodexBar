import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

private actor ResetAnnouncementFetcherFake: ResetAnnouncementFetching {
    private(set) var calls: [UsageProvider] = []
    private let results: [UsageProvider: Result<ResetAnnouncementSnapshot, any Error>]
    private let delay: Duration?

    init(
        results: [UsageProvider: Result<ResetAnnouncementSnapshot, any Error>],
        delay: Duration? = nil)
    {
        self.results = results
        self.delay = delay
    }

    func fetch(provider: UsageProvider, now _: Date) async throws -> ResetAnnouncementSnapshot {
        self.calls.append(provider)
        if let delay {
            try await Task.sleep(for: delay)
        }
        return try self.results[provider]!.get()
    }

    func callCount(for provider: UsageProvider) -> Int {
        self.calls.count { $0 == provider }
    }
}

@Suite(.serialized)
@MainActor
struct UsageStoreResetAnnouncementTests {
    private let now = Date(timeIntervalSince1970: 1_788_000_000)

    @Test
    func `refresh publishes and persists one provider without replacing the other`() async throws {
        let fixture = try self.makeFixture(
            seed: [.claude: self.snapshot(provider: .claude, fetchedAt: self.now.addingTimeInterval(-60))],
            results: [.codex: .success(self.snapshot(provider: .codex, fetchedAt: self.now))])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.refreshResetAnnouncement(.codex, now: self.now)

        #expect(fixture.store.resetAnnouncementSnapshots[.codex]?.featured.id == "codex-reset")
        #expect(fixture.store.resetAnnouncementSnapshots[.claude]?.featured.id == "claude-reset")
        let persisted = fixture.cache.load(now: self.now)
        #expect(persisted[.codex] == fixture.store.resetAnnouncementSnapshots[.codex])
        #expect(persisted[.claude] == fixture.store.resetAnnouncementSnapshots[.claude])
    }

    @Test
    func `five minute freshness gate suppresses a duplicate request`() async throws {
        let fixture = try self.makeFixture(
            results: [.codex: .success(self.snapshot(provider: .codex, fetchedAt: self.now))])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.refreshResetAnnouncement(.codex, now: self.now)
        await fixture.store.refreshResetAnnouncement(.codex, now: self.now.addingTimeInterval(299))

        #expect(await fixture.fetcher.callCount(for: .codex) == 1)
    }

    @Test
    func `forced refresh bypasses the five minute gate`() async throws {
        let fixture = try self.makeFixture(
            results: [.codex: .success(self.snapshot(provider: .codex, fetchedAt: self.now))])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.refreshResetAnnouncement(.codex, now: self.now)
        await fixture.store.refreshResetAnnouncement(
            .codex,
            force: true,
            now: self.now.addingTimeInterval(1))

        #expect(await fixture.fetcher.callCount(for: .codex) == 2)
    }

    @Test
    func `concurrent callers coalesce into one feed request`() async throws {
        let fixture = try self.makeFixture(
            results: [.codex: .success(self.snapshot(provider: .codex, fetchedAt: self.now))],
            delay: .milliseconds(50))
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        async let first: Void = fixture.store.refreshResetAnnouncement(.codex, now: self.now)
        async let second: Void = fixture.store.refreshResetAnnouncement(.codex, now: self.now)
        _ = await (first, second)

        #expect(await fixture.fetcher.callCount(for: .codex) == 1)
    }

    @Test
    func `one provider failure preserves both last known snapshots`() async throws {
        let codex = self.snapshot(provider: .codex, fetchedAt: self.now.addingTimeInterval(-60))
        let claude = self.snapshot(provider: .claude, fetchedAt: self.now.addingTimeInterval(-60))
        let fixture = try self.makeFixture(
            seed: [.codex: codex, .claude: claude],
            results: [.codex: .failure(ResetAnnouncementFetchError.badResponse)])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.refreshResetAnnouncement(.codex, force: true, now: self.now)

        #expect(fixture.store.resetAnnouncementSnapshots == [.codex: codex, .claude: claude])
        #expect(fixture.cache.load(now: self.now) == [.codex: codex, .claude: claude])
    }

    @Test
    func `disabled tracking performs no request and hides cached presentation`() async throws {
        let codex = self.snapshot(provider: .codex, fetchedAt: self.now.addingTimeInterval(-60))
        let fixture = try self.makeFixture(
            trackingEnabled: false,
            seed: [.codex: codex],
            results: [.codex: .success(self.snapshot(provider: .codex, fetchedAt: self.now))])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.refreshResetAnnouncement(.codex, now: self.now)

        #expect(await fixture.fetcher.callCount(for: .codex) == 0)
        #expect(fixture.store.resetAnnouncementSnapshots[.codex] == codex)
        #expect(fixture.store.resetAnnouncementSnapshot(for: .codex, now: self.now) == nil)
    }

    @Test
    func `cache hydrates synchronously during store initialization`() throws {
        let codex = self.snapshot(provider: .codex, fetchedAt: self.now.addingTimeInterval(-60))
        let fixture = try self.makeFixture(seed: [.codex: codex], results: [:])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        #expect(fixture.store.resetAnnouncementSnapshots[.codex] == codex)
    }

    @Test
    func `snapshot accessor hides a cache older than seven days`() throws {
        let fixture = try self.makeFixture(results: [:])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.store.resetAnnouncementSnapshots[.codex] = self.snapshot(
            provider: .codex,
            fetchedAt: self.now.addingTimeInterval(-(7 * 24 * 60 * 60 + 1)))

        #expect(fixture.store.resetAnnouncementSnapshot(for: .codex, now: self.now) == nil)
    }

    private func makeFixture(
        trackingEnabled: Bool = true,
        seed: [UsageProvider: ResetAnnouncementSnapshot] = [:],
        results: [UsageProvider: Result<ResetAnnouncementSnapshot, any Error>],
        delay: Duration? = nil) throws -> (
            store: UsageStore,
            fetcher: ResetAnnouncementFetcherFake,
            cache: ResetAnnouncementCacheStore,
            directory: URL)
    {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexBar-reset-store-\(UUID().uuidString)", isDirectory: true)
        let cache = ResetAnnouncementCacheStore(
            fileURL: directory.appendingPathComponent("reset-announcements-v1.json"))
        try cache.save(seed)
        let settings = testSettingsStore(suiteName: "UsageStoreResetAnnouncementTests")
        settings.resetAnnouncementTrackingEnabled = trackingEnabled
        let fetcher = ResetAnnouncementFetcherFake(results: results, delay: delay)
        let store = UsageStore(
            fetcher: UsageFetcher(environment: [:]),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:],
            resetAnnouncementFetcher: fetcher,
            resetAnnouncementCacheStore: cache)
        return (store, fetcher, cache, directory)
    }

    private func snapshot(provider: UsageProvider, fetchedAt: Date) -> ResetAnnouncementSnapshot {
        let trackerURL = provider == .codex
            ? URL(string: "https://codex-resets.com/")!
            : URL(string: "https://claude-resets.com/")!
        let announcement = ResetAnnouncement(
            id: "\(provider.rawValue)-reset",
            provider: provider,
            kind: .regularReset,
            verification: .curated,
            announcedAt: fetchedAt.addingTimeInterval(-60),
            scope: "all users",
            summary: "Reset completed",
            trackerURL: trackerURL)
        return ResetAnnouncementSnapshot(
            provider: provider,
            featured: announcement,
            latestReset: announcement,
            latestPolicyChange: nil,
            sourceUpdatedAt: fetchedAt.addingTimeInterval(-30),
            fetchedAt: fetchedAt)
    }
}
