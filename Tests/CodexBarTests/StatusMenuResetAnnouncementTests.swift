import AppKit
import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

private actor StatusMenuResetAnnouncementFetcher: ResetAnnouncementFetching {
    private(set) var calls: [UsageProvider] = []
    private let results: [UsageProvider: ResetAnnouncementSnapshot]

    init(results: [UsageProvider: ResetAnnouncementSnapshot]) {
        self.results = results
    }

    func fetch(provider: UsageProvider, now _: Date) async throws -> ResetAnnouncementSnapshot {
        self.calls.append(provider)
        guard let snapshot = self.results[provider] else {
            throw ResetAnnouncementFetchError.noValidEvents
        }
        return snapshot
    }

    func callCount(for provider: UsageProvider) -> Int {
        self.calls.count { $0 == provider }
    }
}

extension StatusMenuTests {
    @Test
    func `Codex provider menu places announcement after usage and before credits`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.codex])
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.store.credits = CreditsSnapshot(remaining: 100, events: [], updatedAt: Date())

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        let ids = menu.items.compactMap { $0.representedObject as? String }
        let usageIndex = try #require(ids.firstIndex(of: "menuCardUsage"))
        let announcementIndex = try #require(ids.firstIndex(of: "menuCardResetAnnouncement"))

        #expect(usageIndex < announcementIndex)
        if let creditsIndex = ids.firstIndex(of: "menuCardCredits") {
            #expect(announcementIndex < creditsIndex)
        }
    }

    @Test
    func `Claude provider menu includes an announcement row`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.claude])
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = fixture.controller.makeMenu(for: .claude)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }

        #expect(menu.items.contains { ($0.representedObject as? String) == "menuCardResetAnnouncement" })
    }

    @Test
    func `untracked provider menu has no announcement row`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.synthetic])
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = fixture.controller.makeMenu(for: .synthetic)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }

        #expect(menu.items.contains { ($0.representedObject as? String) == "menuCardResetAnnouncement" } == false)
    }

    @Test
    func `disabled tracking hides a cached announcement row`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.codex], trackingEnabled: false)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }

        #expect(menu.items.contains { ($0.representedObject as? String) == "menuCardResetAnnouncement" } == false)
    }

    @Test
    func `merged overview row includes the provider announcement summary`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.codex, .claude], mergeIcons: true)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = fixture.controller.makeMenu()
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }

        #expect(menu.items.contains { ($0.representedObject as? String) == "overviewRow-codex" })
        #expect(fixture.controller.menuCardModel(for: .codex)?.resetAnnouncement?.summary == "Codex reset signal")
    }

    @Test
    func `announcement submenu exposes only validated original and tracker actions`() throws {
        let fixture = try self.makeResetAnnouncementFixture(enabled: [.codex])
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        let row = try #require(menu.items.first {
            ($0.representedObject as? String) == "menuCardResetAnnouncement"
        })
        let submenu = try #require(row.submenu)
        let urls = submenu.items.compactMap { $0.representedObject as? URL }

        #expect(urls.map(\.absoluteString) == [
            "https://x.com/thsottiaux/status/1234567890",
            "https://codex-resets.com/",
        ])
    }

    @Test
    func `opening a Codex menu refreshes announcement data older than five minutes`() async throws {
        let now = Date()
        let old = self.resetAnnouncementSnapshot(provider: .codex, id: "old", fetchedAt: now.addingTimeInterval(-600))
        let updated = self.resetAnnouncementSnapshot(provider: .codex, id: "new", fetchedAt: now)
        let fixture = try self.makeResetAnnouncementFixture(
            enabled: [.codex],
            snapshots: [.codex: old],
            results: [.codex: updated],
            menuRefreshEnabled: true,
            refreshFrequency: .oneMinute)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.store.resetAnnouncementLastAttempts[.codex] = now.addingTimeInterval(-301)
        StatusItemController.setMenuOpenRefreshDelayForTesting(.zero)
        defer { StatusItemController.resetMenuOpenRefreshDelayForTesting() }

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        await self.waitForResetAnnouncement(id: "new", provider: .codex, store: fixture.store)

        #expect(await fixture.fetcher.callCount(for: .codex) == 1)
        #expect(fixture.store.resetAnnouncementSnapshots[.codex]?.featured.id == "new")
    }

    @Test
    func `opening a fresh Codex menu does not duplicate the announcement request`() async throws {
        let now = Date()
        let fresh = self.resetAnnouncementSnapshot(provider: .codex, id: "fresh", fetchedAt: now)
        let fixture = try self.makeResetAnnouncementFixture(
            enabled: [.codex],
            snapshots: [.codex: fresh],
            results: [.codex: fresh],
            menuRefreshEnabled: true)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        StatusItemController.setMenuOpenRefreshDelayForTesting(.zero)
        defer { StatusItemController.resetMenuOpenRefreshDelayForTesting() }

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        try? await Task.sleep(for: .milliseconds(120))

        #expect(await fixture.fetcher.callCount(for: .codex) == 0)
    }

    @Test
    func `opening an overview refreshes stale Codex and Claude announcements independently`() async throws {
        let now = Date()
        let oldCodex = self.resetAnnouncementSnapshot(
            provider: .codex,
            id: "codex-old",
            fetchedAt: now.addingTimeInterval(-600))
        let oldClaude = self.resetAnnouncementSnapshot(
            provider: .claude,
            id: "claude-old",
            fetchedAt: now.addingTimeInterval(-600))
        let newCodex = self.resetAnnouncementSnapshot(provider: .codex, id: "codex-new", fetchedAt: now)
        let newClaude = self.resetAnnouncementSnapshot(provider: .claude, id: "claude-new", fetchedAt: now)
        let fixture = try self.makeResetAnnouncementFixture(
            enabled: [.codex, .claude],
            mergeIcons: true,
            snapshots: [.codex: oldCodex, .claude: oldClaude],
            results: [.codex: newCodex, .claude: newClaude],
            menuRefreshEnabled: true)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.store.resetAnnouncementLastAttempts = [
            .codex: now.addingTimeInterval(-301),
            .claude: now.addingTimeInterval(-301),
        ]
        StatusItemController.setMenuOpenRefreshDelayForTesting(.zero)
        defer { StatusItemController.resetMenuOpenRefreshDelayForTesting() }

        let menu = fixture.controller.makeMenu()
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        await self.waitForResetAnnouncement(id: "codex-new", provider: .codex, store: fixture.store)
        await self.waitForResetAnnouncement(id: "claude-new", provider: .claude, store: fixture.store)

        #expect(await fixture.fetcher.callCount(for: .codex) == 1)
        #expect(await fixture.fetcher.callCount(for: .claude) == 1)
    }

    @Test
    func `manual refresh mode still permits a user initiated menu open freshness check`() async throws {
        let now = Date()
        let old = self.resetAnnouncementSnapshot(
            provider: .codex,
            id: "manual-old",
            fetchedAt: now.addingTimeInterval(-600))
        let updated = self.resetAnnouncementSnapshot(provider: .codex, id: "manual-new", fetchedAt: now)
        let fixture = try self.makeResetAnnouncementFixture(
            enabled: [.codex],
            snapshots: [.codex: old],
            results: [.codex: updated],
            menuRefreshEnabled: true,
            refreshFrequency: .manual)
        defer { fixture.controller.releaseStatusItemsForTesting() }
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.store.resetAnnouncementLastAttempts[.codex] = now.addingTimeInterval(-301)
        StatusItemController.setMenuOpenRefreshDelayForTesting(.zero)
        defer { StatusItemController.resetMenuOpenRefreshDelayForTesting() }

        let menu = fixture.controller.makeMenu(for: .codex)
        fixture.controller.menuWillOpen(menu)
        defer { fixture.controller.menuDidClose(menu) }
        await self.waitForResetAnnouncement(id: "manual-new", provider: .codex, store: fixture.store)

        #expect(await fixture.fetcher.callCount(for: .codex) == 1)
    }

    private func makeResetAnnouncementFixture(
        enabled: Set<UsageProvider>,
        trackingEnabled: Bool = true,
        mergeIcons: Bool = false,
        snapshots: [UsageProvider: ResetAnnouncementSnapshot]? = nil,
        results: [UsageProvider: ResetAnnouncementSnapshot]? = nil,
        menuRefreshEnabled: Bool = false,
        refreshFrequency: RefreshFrequency = .manual) throws -> (
        controller: StatusItemController,
        store: UsageStore,
        fetcher: StatusMenuResetAnnouncementFetcher,
        directory: URL)
    {
        let settings = self.makeSettings()
        settings.statusChecksEnabled = false
        settings.refreshFrequency = refreshFrequency
        settings.refreshAllProvidersOnMenuOpen = false
        settings.mergeIcons = mergeIcons
        settings.resetAnnouncementTrackingEnabled = trackingEnabled
        settings.mergedMenuLastSelectedWasOverview = mergeIcons
        settings.mergedOverviewSelectedProviders = Array(enabled).sorted { $0.rawValue < $1.rawValue }
        let registry = ProviderRegistry.shared
        for provider in UsageProvider.allCases {
            guard let metadata = registry.metadata[provider] else { continue }
            settings.setProviderEnabled(
                provider: provider,
                metadata: metadata,
                enabled: enabled.contains(provider))
        }

        let now = Date()
        let defaultSnapshots: [UsageProvider: ResetAnnouncementSnapshot] = Dictionary(
            uniqueKeysWithValues: enabled.compactMap { provider -> (UsageProvider, ResetAnnouncementSnapshot)? in
                guard provider == .codex || provider == .claude else { return nil }
                return (provider, self.resetAnnouncementSnapshot(provider: provider, fetchedAt: now))
            })
        let seed = snapshots ?? defaultSnapshots
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexBar-reset-menu-\(UUID().uuidString)", isDirectory: true)
        let cache = ResetAnnouncementCacheStore(
            fileURL: directory.appendingPathComponent("reset-announcements-v1.json"))
        try cache.save(seed)
        let feed = StatusMenuResetAnnouncementFetcher(results: results ?? seed)
        let usageFetcher = UsageFetcher(environment: [:])
        let store = UsageStore(
            fetcher: usageFetcher,
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:],
            resetAnnouncementFetcher: feed,
            resetAnnouncementCacheStore: cache)
        for provider in enabled {
            store._setSnapshotForTesting(self.usageSnapshot(provider: provider, now: now), provider: provider)
        }
        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: usageFetcher.loadAccountInfo(),
            updater: DisabledUpdaterController(),
            preferencesSelection: PreferencesSelection(),
            statusBar: self.makeStatusBarForTesting(),
            menuCardRenderingEnabled: false,
            menuRefreshEnabled: menuRefreshEnabled)
        return (controller, store, feed, directory)
    }

    private func resetAnnouncementSnapshot(
        provider: UsageProvider,
        id: String? = nil,
        fetchedAt: Date) -> ResetAnnouncementSnapshot
    {
        let trackerURL = provider == .claude
            ? URL(string: "https://claude-resets.com/")!
            : URL(string: "https://codex-resets.com/")!
        let account = provider == .claude ? "ClaudeDevs" : "thsottiaux"
        let event = ResetAnnouncement(
            id: id ?? "\(provider.rawValue)-reset",
            provider: provider,
            kind: .regularReset,
            verification: .upstream,
            announcedAt: fetchedAt.addingTimeInterval(-60),
            scope: "all users",
            summary: "\(provider == .codex ? "Codex" : "Claude") reset signal",
            sourceURL: URL(string: "https://x.com/\(account)/status/1234567890"),
            trackerURL: trackerURL)
        return ResetAnnouncementSnapshot(
            provider: provider,
            featured: event,
            latestReset: event,
            latestPolicyChange: nil,
            sourceUpdatedAt: fetchedAt.addingTimeInterval(-30),
            fetchedAt: fetchedAt)
    }

    private func usageSnapshot(provider: UsageProvider, now: Date) -> UsageSnapshot {
        UsageSnapshot(
            primary: RateWindow(
                usedPercent: 25,
                windowMinutes: 300,
                resetsAt: now.addingTimeInterval(1800),
                resetDescription: nil),
            secondary: nil,
            tertiary: nil,
            updatedAt: now,
            identity: ProviderIdentitySnapshot(
                providerID: provider.instanceID,
                accountEmail: "\(provider.rawValue)@example.com",
                accountOrganization: nil,
                loginMethod: "Subscription"))
    }

    private func waitForResetAnnouncement(
        id: String,
        provider: UsageProvider,
        store: UsageStore) async
    {
        for _ in 0..<100 {
            if store.resetAnnouncementSnapshots[provider]?.featured.id == id { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
