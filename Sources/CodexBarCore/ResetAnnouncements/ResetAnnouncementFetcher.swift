import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ResetAnnouncementFetcher: ResetAnnouncementFetching {
    public static let codexURL = URL(string: "https://codex-resets.com/api/v1/status")!
    public static let claudeURL = URL(string: "https://claude-resets.com/api/resets")!
    public static let maximumPayloadBytes = 512 * 1024

    private let transport: any ProviderHTTPTransport

    public init(transport: any ProviderHTTPTransport = ProviderHTTPClient.shared) {
        self.transport = transport
    }

    public func fetch(provider: UsageProvider, now: Date) async throws -> ResetAnnouncementSnapshot {
        switch provider {
        case .codex:
            return try await self.fetchCodex(now: now)
        case .claude:
            return try await self.fetchClaude(now: now)
        default:
            throw ResetAnnouncementFetchError.unsupportedProvider(provider)
        }
    }

    private func fetchCodex(now: Date) async throws -> ResetAnnouncementSnapshot {
        let data = try await self.fetchData(from: Self.codexURL)
        let envelope: CodexEnvelope
        do {
            envelope = try JSONDecoder().decode(CodexEnvelope.self, from: data)
        } catch {
            throw ResetAnnouncementFetchError.invalidSchema
        }

        guard envelope.meta.apiVersion == "v1",
              let sourceUpdatedAt = Self.parseDate(envelope.meta.generatedAt)
        else {
            throw ResetAnnouncementFetchError.invalidSchema
        }

        let latestReset = Self.mapCodexReset(envelope.data.latestReset)
        let activeWatch = Self.mapCodexWatch(envelope.data.activeWatch, now: now)
        guard let featured = activeWatch ?? latestReset else {
            throw ResetAnnouncementFetchError.noValidEvents
        }

        return ResetAnnouncementSnapshot(
            provider: .codex,
            featured: featured,
            latestReset: latestReset,
            latestPolicyChange: nil,
            sourceUpdatedAt: sourceUpdatedAt,
            fetchedAt: now)
    }

    private func fetchClaude(now: Date) async throws -> ResetAnnouncementSnapshot {
        let data = try await self.fetchData(from: Self.claudeURL)
        let envelope: ClaudeEnvelope
        do {
            envelope = try JSONDecoder().decode(ClaudeEnvelope.self, from: data)
        } catch {
            throw ResetAnnouncementFetchError.invalidSchema
        }

        guard let provider = envelope.providers["claude"],
              provider.account == "ClaudeDevs",
              let sourceUpdatedAt = Self.parseDate(envelope.meta.asOf)
        else {
            throw ResetAnnouncementFetchError.invalidSchema
        }

        let provisionalIDs = Set(
            (envelope.meta.provisionalEventIds ?? []) + (envelope.meta.provisionalPolicyIds ?? []))
        let events = provider.events
            .compactMap(\.value)
            .compactMap { Self.mapClaudeEvent($0, provisionalIDs: provisionalIDs) }
            .sorted { $0.announcedAt > $1.announcedAt }

        guard !events.isEmpty else {
            throw ResetAnnouncementFetchError.noValidEvents
        }

        let latestReset = events.first { $0.kind == .regularReset || $0.kind == .bankedReset }
        let latestPolicyChange = events.first { $0.kind == .policyChange }
        let featured = events.first(where: {
            $0.kind == .regularReset && $0.verification == .provisional
        }) ?? events[0]

        return ResetAnnouncementSnapshot(
            provider: .claude,
            featured: featured,
            latestReset: latestReset,
            latestPolicyChange: latestPolicyChange,
            sourceUpdatedAt: sourceUpdatedAt,
            fetchedAt: now)
    }

    private func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "GET"
        let (data, response) = try await self.transport.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode)
        else {
            throw ResetAnnouncementFetchError.badResponse
        }
        guard data.count <= Self.maximumPayloadBytes else {
            throw ResetAnnouncementFetchError.payloadTooLarge
        }
        return data
    }

    private static func mapCodexReset(_ raw: CodexReset?) -> ResetAnnouncement? {
        guard let raw,
              !raw.id.isEmpty,
              let announcedAt = self.parseDate(raw.announcedAt),
              let summary = self.normalizedText(raw.text)
        else {
            return nil
        }

        let kind: ResetAnnouncementKind
        switch raw.resetType {
        case "regular": kind = .regularReset
        case "banked": kind = .bankedReset
        default: return nil
        }

        return ResetAnnouncement(
            id: raw.id,
            provider: .codex,
            kind: kind,
            verification: self.codexVerification(raw.source),
            announcedAt: announcedAt,
            summary: summary,
            sourceURL: self.validatedSourceURL(raw.source?.url, expectedAccount: "thsottiaux"),
            trackerURL: URL(string: "https://codex-resets.com/")!)
    }

    private static func mapCodexWatch(_ raw: CodexWatch?, now: Date) -> ResetAnnouncement? {
        guard let raw,
              let announcedAt = self.parseDate(raw.observedAt),
              let expiresAt = self.parseDate(raw.expiresAt),
              expiresAt > now,
              let summary = self.normalizedText(raw.text)
        else {
            return nil
        }

        let sourceURL = self.validatedSourceURL(raw.source?.url, expectedAccount: "thsottiaux")
        let id = sourceURL?.path.split(separator: "/").last.map(String.init)
            ?? "codex-watch-\(raw.observedAt)"
        return ResetAnnouncement(
            id: id,
            provider: .codex,
            kind: .activeWatch,
            verification: self.codexVerification(raw.source),
            announcedAt: announcedAt,
            expiresAt: expiresAt,
            scope: self.normalizedOptionalText(raw.forecastWindow),
            summary: summary,
            sourceURL: sourceURL,
            trackerURL: URL(string: "https://codex-resets.com/")!)
    }

    private static func mapClaudeEvent(
        _ raw: ClaudeEvent,
        provisionalIDs: Set<String>) -> ResetAnnouncement?
    {
        guard !raw.id.isEmpty,
              let announcedAt = self.parseDate(raw.date),
              let summary = self.normalizedText(raw.note)
        else {
            return nil
        }

        let kind: ResetAnnouncementKind
        switch raw.kind {
        case "reset": kind = .regularReset
        case "policy": kind = .policyChange
        default: return nil
        }

        let verification: ResetAnnouncementVerification
        if provisionalIDs.contains(raw.id) {
            verification = .provisional
        } else if raw.verification == "upstream" {
            verification = .upstream
        } else {
            verification = .curated
        }

        return ResetAnnouncement(
            id: raw.id,
            provider: .claude,
            kind: kind,
            verification: verification,
            announcedAt: announcedAt,
            scope: self.normalizedOptionalText(raw.scope),
            summary: summary,
            sourceURL: self.validatedSourceURL(raw.url, expectedAccount: "ClaudeDevs"),
            trackerURL: URL(string: "https://claude-resets.com/")!)
    }

    private static func codexVerification(_ source: CodexSource?) -> ResetAnnouncementVerification {
        source?.type == "x_post" ? .upstream : .curated
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        return ISO8601DateFormatter().date(from: value)
    }

    private static func normalizedText(_ raw: String) -> String? {
        let controlsReplaced = raw.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }.joined()
        let collapsed = controlsReplaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(2000))
    }

    private static func normalizedOptionalText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        return self.normalizedText(raw)
    }

    private static func validatedSourceURL(_ raw: String?, expectedAccount: String) -> URL? {
        guard let raw,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "x.com" || host == "twitter.com"
        else {
            return nil
        }

        let components = url.path.split(separator: "/")
        guard components.count >= 3,
              components[0].caseInsensitiveCompare(expectedAccount) == .orderedSame,
              components[1] == "status",
              !components[2].isEmpty,
              components[2].allSatisfy(\.isNumber)
        else {
            return nil
        }
        return url
    }
}

private struct CodexEnvelope: Decodable {
    let data: CodexPayload
    let meta: CodexMeta
}

private struct CodexPayload: Decodable {
    let latestReset: CodexReset?
    let activeWatch: CodexWatch?

    enum CodingKeys: String, CodingKey {
        case latestReset = "latest_reset"
        case activeWatch = "active_watch"
    }
}

private struct CodexMeta: Decodable {
    let apiVersion: String
    let generatedAt: String

    enum CodingKeys: String, CodingKey {
        case apiVersion = "api_version"
        case generatedAt = "generated_at"
    }
}

private struct CodexReset: Decodable {
    let id: String
    let resetType: String
    let announcedAt: String
    let text: String
    let source: CodexSource?

    enum CodingKeys: String, CodingKey {
        case id
        case resetType = "reset_type"
        case announcedAt = "announced_at"
        case text
        case source
    }
}

private struct CodexWatch: Decodable {
    let forecastWindow: String?
    let observedAt: String
    let expiresAt: String
    let text: String
    let source: CodexSource?

    enum CodingKeys: String, CodingKey {
        case forecastWindow = "forecast_window"
        case observedAt = "observed_at"
        case expiresAt = "expires_at"
        case text
        case source
    }
}

private struct CodexSource: Decodable {
    let type: String?
    let author: String?
    let url: String?
}

private struct ClaudeEnvelope: Decodable {
    let providers: [String: ClaudeProvider]
    let meta: ClaudeMeta
}

private struct ClaudeProvider: Decodable {
    let account: String
    let events: [LossyDecodable<ClaudeEvent>]
}

private struct ClaudeMeta: Decodable {
    let asOf: String
    let provisionalEventIds: [String]?
    let provisionalPolicyIds: [String]?
}

private struct ClaudeEvent: Decodable {
    let id: String
    let date: String
    let kind: String
    let scope: String?
    let note: String
    let url: String?
    let verification: String?
}

private struct LossyDecodable<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        self.value = try? Value(from: decoder)
    }
}
