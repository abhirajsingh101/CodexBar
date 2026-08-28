import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct ResetAnnouncementPresentationTests {
    private let now = Date(timeIntervalSince1970: 1_788_000_000)

    @Test
    func `regular reset says Global reset and formats relative time`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(kind: .regularReset, announcedAt: self.now.addingTimeInterval(-3600)),
            now: self.now))

        #expect(presentation.title == "Global reset")
        #expect(!presentation.timingText.isEmpty)
        #expect(presentation.symbolName == "arrow.clockwise.circle")
    }

    @Test
    func `banked reset says Banked reset`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(kind: .bankedReset),
            now: self.now))

        #expect(presentation.title == "Banked reset")
        #expect(presentation.symbolName == "creditcard")
    }

    @Test
    func `active watch uses forecast text instead of completed wording`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(
                kind: .activeWatch,
                expiresAt: self.now.addingTimeInterval(3600),
                scope: "in the next hour"),
            now: self.now))

        #expect(presentation.title == "Reset watch")
        #expect(presentation.timingText == "in the next hour")
        #expect(presentation.symbolName == "clock.badge.exclamationmark")
    }

    @Test
    func `provisional Claude reset says Possible reset`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(
                provider: .claude,
                kind: .regularReset,
                verification: .provisional),
            now: self.now))

        #expect(presentation.title == "Possible reset")
        #expect(presentation.symbolName == "clock.badge.exclamationmark")
    }

    @Test
    func `policy event says Limit change`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(provider: .claude, kind: .policyChange),
            now: self.now))

        #expect(presentation.title == "Limit change")
        #expect(presentation.symbolName == "arrow.up.right.circle")
    }

    @Test
    func `source more than 24 hours behind fetch says Feed may be stale`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(sourceLag: 24 * 60 * 60 + 1),
            now: self.now))

        #expect(presentation.freshnessText == "Feed may be stale")
    }

    @Test
    func `fresh source reports an Updated relative label`() throws {
        let presentation = try #require(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(sourceLag: 60),
            now: self.now))

        #expect(presentation.freshnessText.hasPrefix("Updated "))
        #expect(presentation.sourceLabel == "Community tracker")
    }

    @Test
    func `providers other than Codex and Claude produce no presentation`() {
        #expect(ResetAnnouncementPresentation.make(
            snapshot: self.snapshot(provider: .synthetic),
            now: self.now) == nil)
    }

    @Test
    func `model factory carries announcement independently of quota metrics`() throws {
        let snapshot = self.snapshot(kind: .regularReset)
        let input = UsageMenuCardView.Model.Input(
            provider: .codex,
            metadata: ProviderDescriptorRegistry.descriptor(for: .codex).metadata,
            snapshot: nil,
            resetAnnouncementSnapshot: snapshot,
            credits: nil,
            creditsError: nil,
            dashboard: nil,
            dashboardError: nil,
            tokenSnapshot: nil,
            tokenError: nil,
            account: AccountInfo(email: nil, plan: nil),
            isRefreshing: false,
            lastError: nil,
            usageBarsShowUsed: true,
            resetTimeDisplayStyle: .countdown,
            tokenCostUsageEnabled: false,
            showOptionalCreditsAndExtraUsage: true,
            hidePersonalInfo: false,
            now: self.now)

        let model = UsageMenuCardView.Model.make(input)

        #expect(model.metrics.isEmpty)
        #expect(model.resetAnnouncement?.title == "Global reset")
    }

    private func snapshot(
        provider: UsageProvider = .codex,
        kind: ResetAnnouncementKind = .regularReset,
        verification: ResetAnnouncementVerification = .curated,
        announcedAt: Date? = nil,
        expiresAt: Date? = nil,
        scope: String? = nil,
        sourceLag: TimeInterval = 60) -> ResetAnnouncementSnapshot
    {
        let trackerURL = provider == .claude
            ? URL(string: "https://claude-resets.com/")!
            : URL(string: "https://codex-resets.com/")!
        let account = provider == .claude ? "ClaudeDevs" : "thsottiaux"
        let event = ResetAnnouncement(
            id: "1234567890",
            provider: provider,
            kind: kind,
            verification: verification,
            announcedAt: announcedAt ?? self.now.addingTimeInterval(-3600),
            expiresAt: expiresAt,
            scope: scope,
            summary: "Community reset signal",
            sourceURL: URL(string: "https://x.com/\(account)/status/1234567890"),
            trackerURL: trackerURL)
        return ResetAnnouncementSnapshot(
            provider: provider,
            featured: event,
            latestReset: kind == .policyChange ? nil : event,
            latestPolicyChange: kind == .policyChange ? event : nil,
            sourceUpdatedAt: self.now.addingTimeInterval(-sourceLag),
            fetchedAt: self.now)
    }
}
