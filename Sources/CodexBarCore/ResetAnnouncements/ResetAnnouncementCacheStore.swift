import Foundation

public struct ResetAnnouncementCacheStore: @unchecked Sendable {
    public static let maximumAge: TimeInterval = 7 * 24 * 60 * 60

    private let fileURL: URL
    private let fileManager: FileManager

    public init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let applicationSupport = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask).first!
            self.fileURL = applicationSupport
                .appendingPathComponent("CodexBar", isDirectory: true)
                .appendingPathComponent("reset-announcements-v1.json")
        }
    }

    public func load(now: Date) -> [UsageProvider: ResetAnnouncementSnapshot] {
        guard let data = try? Data(contentsOf: self.fileURL),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version == 1
        else {
            return [:]
        }

        var result: [UsageProvider: ResetAnnouncementSnapshot] = [:]
        for (key, snapshot) in envelope.snapshots {
            guard let provider = UsageProvider(rawValue: key), provider == snapshot.provider else {
                return [:]
            }
            guard now.timeIntervalSince(snapshot.fetchedAt) <= Self.maximumAge else {
                continue
            }
            result[provider] = snapshot
        }
        return result
    }

    public func save(_ snapshots: [UsageProvider: ResetAnnouncementSnapshot]) throws {
        var encodedSnapshots: [String: ResetAnnouncementSnapshot] = [:]
        for (provider, snapshot) in snapshots {
            guard provider == snapshot.provider else {
                throw CacheError.providerMismatch
            }
            encodedSnapshots[provider.rawValue] = snapshot
        }

        try self.fileManager.createDirectory(
            at: self.fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Envelope(version: 1, snapshots: encodedSnapshots))
        try data.write(to: self.fileURL, options: .atomic)
    }
}

private extension ResetAnnouncementCacheStore {
    struct Envelope: Codable {
        let version: Int
        let snapshots: [String: ResetAnnouncementSnapshot]
    }

    enum CacheError: Error {
        case providerMismatch
    }
}
