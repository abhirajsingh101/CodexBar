import CodexBarCore
import Foundation

struct ResetAnnouncementPresentation: Equatable {
    let eventID: String
    let kind: ResetAnnouncementKind
    let provider: UsageProvider
    let title: String
    let timingText: String
    let summary: String
    let scope: String?
    let sourceLabel: String
    let freshnessText: String
    let symbolName: String
    let sourceURL: URL?
    let trackerURL: URL

    static func make(snapshot: ResetAnnouncementSnapshot, now: Date) -> Self? {
        guard snapshot.provider == .codex || snapshot.provider == .claude else { return nil }
        guard let event = displayEvent(from: snapshot, now: now),
              event.provider == snapshot.provider
        else {
            return nil
        }

        let title: String
        let symbolName: String
        if snapshot.provider == .claude, event.verification == .provisional {
            title = L("Possible reset")
            symbolName = "clock.badge.exclamationmark"
        } else {
            switch event.kind {
            case .regularReset:
                title = L("Global reset")
                symbolName = "arrow.clockwise.circle"
            case .bankedReset:
                title = L("Banked reset")
                symbolName = "creditcard"
            case .activeWatch:
                title = L("Reset watch")
                symbolName = "clock.badge.exclamationmark"
            case .policyChange:
                title = L("Limit change")
                symbolName = "arrow.up.right.circle"
            }
        }

        let timingText: String = if event.kind == .activeWatch,
                                    let forecast = Self.nonEmpty(event.scope)
        {
            forecast
        } else {
            Self.relativeDescription(event.announcedAt, now: now)
        }
        let freshnessText = if snapshot.fetchedAt.timeIntervalSince(snapshot.sourceUpdatedAt) > 24 * 60 * 60 {
            L("Feed may be stale")
        } else {
            String(
                format: L("Updated %@"),
                Self.relativeDescription(snapshot.sourceUpdatedAt, now: now))
        }

        return Self(
            eventID: event.id,
            kind: event.kind,
            provider: snapshot.provider,
            title: title,
            timingText: timingText,
            summary: event.summary,
            scope: Self.nonEmpty(event.scope),
            sourceLabel: L("Community tracker"),
            freshnessText: freshnessText,
            symbolName: symbolName,
            sourceURL: Self.validatedSourceURL(event.sourceURL, provider: snapshot.provider),
            trackerURL: Self.trackerURL(for: snapshot.provider))
    }

    private static func displayEvent(
        from snapshot: ResetAnnouncementSnapshot,
        now: Date) -> ResetAnnouncement?
    {
        let featured = snapshot.featured
        guard featured.kind == .activeWatch else { return featured }
        guard let expiresAt = featured.expiresAt, expiresAt > now else {
            return snapshot.latestReset ?? snapshot.latestPolicyChange
        }
        return featured
    }

    private static func validatedSourceURL(_ sourceURL: URL?, provider: UsageProvider) -> URL? {
        guard let sourceURL,
              sourceURL.scheme?.lowercased() == "https",
              let host = sourceURL.host?.lowercased(),
              host == "x.com" || host == "twitter.com"
        else {
            return nil
        }
        let components = sourceURL.pathComponents.filter { $0 != "/" }
        let expectedAccount = provider == .codex ? "thsottiaux" : "ClaudeDevs"
        guard components.count == 3,
              components[0].caseInsensitiveCompare(expectedAccount) == .orderedSame,
              components[1] == "status",
              !components[2].isEmpty,
              components[2].allSatisfy(\.isNumber)
        else {
            return nil
        }
        return sourceURL
    }

    private static func trackerURL(for provider: UsageProvider) -> URL {
        switch provider {
        case .claude:
            URL(string: "https://claude-resets.com/")!
        default:
            URL(string: "https://codex-resets.com/")!
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    private static func relativeDescription(_ date: Date, now: Date) -> String {
        guard abs(now.timeIntervalSince(date)) >= 15 else { return L("just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = codexBarLocalizedLocale()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
