import CodexBarCore
import Foundation

struct ResetAnnouncementRefreshEntry {
    let token: UUID
    let task: Task<ResetAnnouncementSnapshot, any Error>
}

extension UsageStore {
    static func resolveResetAnnouncementDependencies(
        fetcher: (any ResetAnnouncementFetching)?,
        cacheStore: ResetAnnouncementCacheStore?,
        startupBehavior: StartupBehavior) -> (
        fetcher: any ResetAnnouncementFetching,
        cacheStore: ResetAnnouncementCacheStore)
    {
        let resolvedFetcher: any ResetAnnouncementFetching
        let resolvedCacheStore: ResetAnnouncementCacheStore

        if let fetcher {
            resolvedFetcher = fetcher
        } else {
            switch startupBehavior {
            case .testing:
                resolvedFetcher = TestingDisabledResetAnnouncementFetcher()
            case .automatic, .full:
                resolvedFetcher = ResetAnnouncementFetcher()
            }
        }

        if let cacheStore {
            resolvedCacheStore = cacheStore
        } else {
            switch startupBehavior {
            case .testing:
                let isolatedURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CodexBar-reset-announcements-disabled-\(UUID().uuidString).json")
                resolvedCacheStore = ResetAnnouncementCacheStore(fileURL: isolatedURL)
            case .automatic, .full:
                resolvedCacheStore = ResetAnnouncementCacheStore()
            }
        }

        return (resolvedFetcher, resolvedCacheStore)
    }

    nonisolated static func resetAnnouncementRefreshIsDue(lastAttempt: Date?, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= 5 * 60 || now < lastAttempt
    }

    func refreshResetAnnouncement(
        _ provider: UsageProvider,
        force: Bool = false,
        now: Date = Date()) async
    {
        guard self.settings.resetAnnouncementTrackingEnabled,
              provider == .codex || provider == .claude
        else {
            return
        }

        if let refresh = self.resetAnnouncementRefreshes[provider] {
            _ = try? await refresh.task.value
            return
        }

        guard force || Self.resetAnnouncementRefreshIsDue(
            lastAttempt: self.resetAnnouncementLastAttempts[provider],
            now: now)
        else {
            return
        }

        self.resetAnnouncementLastAttempts[provider] = now
        let token = UUID()
        let fetcher = self.resetAnnouncementFetcher
        let task = Task {
            try await fetcher.fetch(provider: provider, now: now)
        }
        self.resetAnnouncementRefreshes[provider] = ResetAnnouncementRefreshEntry(token: token, task: task)
        defer {
            if self.resetAnnouncementRefreshes[provider]?.token == token {
                self.resetAnnouncementRefreshes[provider] = nil
            }
        }

        do {
            let snapshot = try await task.value
            guard self.resetAnnouncementRefreshes[provider]?.token == token,
                  snapshot.provider == provider
            else {
                return
            }
            self.resetAnnouncementSnapshots[provider] = snapshot
            do {
                try self.resetAnnouncementCacheStore.save(self.resetAnnouncementSnapshots)
            } catch {
                self.logResetAnnouncementFailure(provider: provider, operation: "cache-save", error: error)
            }
        } catch {
            if !(error is CancellationError) {
                self.logResetAnnouncementFailure(provider: provider, operation: "fetch", error: error)
            }
        }
    }

    func cancelResetAnnouncementRefreshes() {
        let refreshes = self.resetAnnouncementRefreshes.values
        self.resetAnnouncementRefreshes = [:]
        for refresh in refreshes {
            refresh.task.cancel()
        }
    }

    private func logResetAnnouncementFailure(
        provider: UsageProvider,
        operation: String,
        error: any Error)
    {
        self.resetAnnouncementLogger.warning(
            "Reset announcement operation failed",
            metadata: [
                "provider": "\(provider.rawValue)",
                "operation": "\(operation)",
                "errorType": "\(String(reflecting: type(of: error)))",
            ])
    }
}

private struct TestingDisabledResetAnnouncementFetcher: ResetAnnouncementFetching {
    func fetch(provider _: UsageProvider, now _: Date) async throws -> ResetAnnouncementSnapshot {
        throw CancellationError()
    }
}
