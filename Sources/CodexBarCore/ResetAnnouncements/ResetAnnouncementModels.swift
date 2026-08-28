import Foundation

public enum ResetAnnouncementKind: String, Codable, Sendable {
    case regularReset
    case bankedReset
    case activeWatch
    case policyChange
}

public enum ResetAnnouncementVerification: String, Codable, Sendable {
    case curated
    case upstream
    case provisional
}

public struct ResetAnnouncement: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let provider: UsageProvider
    public let kind: ResetAnnouncementKind
    public let verification: ResetAnnouncementVerification
    public let announcedAt: Date
    public let expiresAt: Date?
    public let scope: String?
    public let summary: String
    public let sourceURL: URL?
    public let trackerURL: URL

    public init(
        id: String,
        provider: UsageProvider,
        kind: ResetAnnouncementKind,
        verification: ResetAnnouncementVerification,
        announcedAt: Date,
        expiresAt: Date? = nil,
        scope: String? = nil,
        summary: String,
        sourceURL: URL? = nil,
        trackerURL: URL)
    {
        self.id = id
        self.provider = provider
        self.kind = kind
        self.verification = verification
        self.announcedAt = announcedAt
        self.expiresAt = expiresAt
        self.scope = scope
        self.summary = summary
        self.sourceURL = sourceURL
        self.trackerURL = trackerURL
    }
}

public struct ResetAnnouncementSnapshot: Codable, Equatable, Sendable {
    public let provider: UsageProvider
    public let featured: ResetAnnouncement
    public let latestReset: ResetAnnouncement?
    public let latestPolicyChange: ResetAnnouncement?
    public let sourceUpdatedAt: Date
    public let fetchedAt: Date

    public init(
        provider: UsageProvider,
        featured: ResetAnnouncement,
        latestReset: ResetAnnouncement?,
        latestPolicyChange: ResetAnnouncement?,
        sourceUpdatedAt: Date,
        fetchedAt: Date)
    {
        self.provider = provider
        self.featured = featured
        self.latestReset = latestReset
        self.latestPolicyChange = latestPolicyChange
        self.sourceUpdatedAt = sourceUpdatedAt
        self.fetchedAt = fetchedAt
    }
}

public protocol ResetAnnouncementFetching: Sendable {
    func fetch(provider: UsageProvider, now: Date) async throws -> ResetAnnouncementSnapshot
}

public enum ResetAnnouncementFetchError: Error, Equatable, Sendable {
    case unsupportedProvider(UsageProvider)
    case badResponse
    case payloadTooLarge
    case invalidSchema
    case noValidEvents
}
