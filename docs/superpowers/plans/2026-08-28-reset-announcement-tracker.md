# Reset Announcement Tracker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add automatic, cached Codex and Claude global reset-announcement tracking to CodexBar's provider menus.

**Architecture:** Two feed adapters in `CodexBarCore` normalize provider-specific JSON into one Codable snapshot model. `UsageStore` refreshes and caches those snapshots independently from personal quota refreshes, while pure presentation models feed a separate hosted menu row and detail submenu.

**Tech Stack:** Swift 6, Foundation networking, Observation, SwiftUI/AppKit hosted menu views, Swift Testing, existing `ProviderHTTPTransport` and localization helpers.

**Spec:** `docs/superpowers/specs/2026-08-28-reset-announcement-tracker-design.md`

## Global Constraints

- macOS 14 or newer and Swift 6 strict concurrency.
- Codex source is exactly `https://codex-resets.com/api/v1/status`; Claude source is exactly `https://claude-resets.com/api/resets`.
- No cookies, browser state, provider credentials, direct X scraping, or live-network tests.
- Announcement data never mutates usage snapshots, quota reset dates, warning state, celebrations, or banked-credit balances.
- Community source links must be validated HTTPS X/Twitter status URLs for `thsottiaux` or `ClaudeDevs` before CodexBar can open them.
- Responses over 512 KiB fail before JSON decoding; requests time out after 10 seconds.
- Provider failures remain independent and preserve last-known-good data.
- System notifications, widgets, and menu-bar icon changes are outside this version.

---

### Task 1: Normalized Models and Feed Adapters

**Files:**
- Create: `Sources/CodexBarCore/ResetAnnouncements/ResetAnnouncementModels.swift`
- Create: `Sources/CodexBarCore/ResetAnnouncements/ResetAnnouncementFetcher.swift`
- Create: `Tests/CodexBarTests/ResetAnnouncementFetcherTests.swift`

**Interfaces:**
- Produces: `ResetAnnouncementKind`, `ResetAnnouncementVerification`, `ResetAnnouncement`, and `ResetAnnouncementSnapshot` exactly as specified in the design.
- Produces: `public protocol ResetAnnouncementFetching: Sendable { func fetch(provider: UsageProvider, now: Date) async throws -> ResetAnnouncementSnapshot }`.
- Produces: `public struct ResetAnnouncementFetcher: ResetAnnouncementFetching` with `init(transport: any ProviderHTTPTransport = ProviderHTTPClient.shared)`.
- Produces: `ResetAnnouncementFetchError` cases for unsupported provider, bad response, payload too large, invalid schema, and no valid events.
- Consumes: existing `ProviderHTTPTransport` and `UsageProvider` from `CodexBarCore`.

- [x] **Step 1: Write failing parser tests with literal feed contracts**

Create a serialized Swift Testing suite. The first two tests use complete hand-authored payloads and the real parser/fetcher; only the external HTTP boundary is stubbed:

```swift
import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct ResetAnnouncementFetcherTests {
    private let now = Date(timeIntervalSince1970: 1_787_913_000) // 2026-08-28T10:30:00Z

    @Test
    func `Codex active watch outranks the latest completed reset`() async throws {
        let json = #"""
        {
          "data": {
            "latest_reset": {
              "id": "2093014447833116908",
              "reset_type": "regular",
              "announced_at": "2026-08-27T16:35:05.000Z",
              "text": " Brand new usage\nfor all users. ",
              "source": {
                "type": "x_post",
                "author": "thsottiaux",
                "url": "https://x.com/thsottiaux/status/2093014447833116908"
              }
            },
            "active_watch": {
              "level": "strong",
              "reset_chance_percent": 80,
              "forecast_window": "in the next hour",
              "observed_at": "2026-08-28T10:00:00Z",
              "expires_at": "2026-08-28T12:00:00Z",
              "text": " Reset incoming. ",
              "source": {
                "type": "x_post",
                "author": "thsottiaux",
                "url": "https://x.com/thsottiaux/status/2093333333333333333"
              }
            },
            "stats": {"total": 47, "last_reset_at": "2026-08-27T16:35:05Z", "days_since_last": 0.7, "avg_interval_days": 7.5}
          },
          "meta": {"api_version": "v1", "generated_at": "2026-08-28T10:01:00Z"}
        }
        """#
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.kind == .activeWatch)
        #expect(snapshot.featured.verification == .upstream)
        #expect(snapshot.featured.summary == "Reset incoming.")
        #expect(snapshot.latestReset?.summary == "Brand new usage for all users.")
    }

    @Test
    func `Claude provisional ids are not presented as curated resets`() async throws {
        let json = #"""
        {
          "providers": {
            "claude": {
              "name": "Claude",
              "product": "Claude Code",
              "account": "ClaudeDevs",
              "accountUrl": "https://x.com/ClaudeDevs",
              "events": [
                {"id":"200","date":"2026-08-27T09:00:00Z","kind":"reset","scope":"all","note":"Limits may be resetting.","url":"https://x.com/ClaudeDevs/status/200","verification":"upstream"},
                {"id":"100","date":"2026-08-20T09:00:00Z","kind":"policy","scope":"paid plans","note":"Weekly limits increased.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"}
              ]
            }
          },
          "meta": {
            "asOf":"2026-08-28T10:00:00Z",
            "detector":{"status":"fresh","asOf":"2026-08-28T10:00:00Z","lastCheckedAt":"2026-08-28T09:59:00Z","lastSuccessfulCheckAt":"2026-08-28T09:59:00Z","lastDetectedAt":"2026-08-27T09:00:00Z","source":"api.fxtwitter.com","pollIntervalSeconds":180},
            "provisionalEventIds":["200"],
            "provisionalPolicyIds":[]
          }
        }
        """#
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .claude, now: self.now)

        #expect(snapshot.featured.id == "200")
        #expect(snapshot.featured.verification == .provisional)
        #expect(snapshot.latestPolicyChange?.id == "100")
    }
}
```

Add literal tests named:

```swift
@Test func `Codex banked resets preserve their kind`() async throws
@Test func `Codex expired watch falls back to completed reset`() async throws
@Test func `Codex rejects a non v1 response`() async
@Test func `fetcher rejects a payload larger than 512 KiB before decoding`() async
@Test func `source URL for the wrong account is removed`() async throws
@Test func `malformed Codex dates reject the response`() async
@Test func `Claude events sort by decoded date instead of payload order`() async throws
@Test func `Claude policy changes remain distinct from resets`() async throws
@Test func `Claude rejects a provider account other than ClaudeDevs`() async
@Test func `Claude skips one malformed event and retains valid siblings`() async throws
@Test func `Claude rejects a response with no valid display event`() async
@Test func `summaries normalize whitespace and stop at 2000 characters`() async throws
@Test func `requests use the exact endpoint and a ten second timeout`() async throws
```

The transport helper returns an `HTTPURLResponse` with status 200 and records the request through the existing `ProviderHTTPTransportStub`.

- [x] **Step 2: Run the tests and verify RED**

Run:

```bash
swift test --filter ResetAnnouncementFetcherTests
```

Expected: compilation fails because `ResetAnnouncementFetcher` and normalized models do not exist.

- [x] **Step 3: Implement the normalized model and strict adapters**

Use public Codable/Sendable value types. Implement a concrete fetcher with these constants and dispatch:

```swift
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
        case .codex: try await self.fetchCodex(now: now)
        case .claude: try await self.fetchClaude(now: now)
        default: throw ResetAnnouncementFetchError.unsupportedProvider(provider)
        }
    }
}
```

Build a GET request with `timeoutInterval = 10`, require status 200...299, check `data.count` before decoding, and use a shared ISO-8601 parser that accepts fractional and plain internet timestamps. Decode Claude event dates as strings inside a lossy element wrapper so one malformed object cannot discard valid siblings.

Normalize text with Unicode scalar control filtering, whitespace splitting/joining, and `String(prefix(2000))`. Validate source URLs by exact scheme/host, case-insensitive expected account, literal `status` path component, and an all-numeric status ID.

Map Codex source type `x_post` to `.upstream` and `observed` to `.curated`; map Claude IDs listed in either provisional array to `.provisional`, otherwise preserve `curated`/`upstream` with unknown values falling back to `.curated`.

- [x] **Step 4: Run focused tests and verify GREEN**

Run:

```bash
swift test --filter ResetAnnouncementFetcherTests
```

Expected: all reset announcement fetcher tests pass with no live network access.

- [x] **Step 5: Commit the feed layer**

```bash
git add Sources/CodexBarCore/ResetAnnouncements Tests/CodexBarTests/ResetAnnouncementFetcherTests.swift
git commit -m "feat: add reset announcement feed adapters"
```

---

### Task 2: Versioned Last-Known-Good Cache

**Files:**
- Create: `Sources/CodexBarCore/ResetAnnouncements/ResetAnnouncementCacheStore.swift`
- Create: `Tests/CodexBarTests/ResetAnnouncementCacheStoreTests.swift`

**Interfaces:**
- Consumes: `[UsageProvider: ResetAnnouncementSnapshot]` from Task 1.
- Produces: `public struct ResetAnnouncementCacheStore: Sendable`.
- Produces: `init(fileURL: URL? = nil, fileManager: FileManager = .default)`.
- Produces: `func load(now: Date) -> [UsageProvider: ResetAnnouncementSnapshot]` and `func save(_ snapshots: [UsageProvider: ResetAnnouncementSnapshot]) throws`.

- [x] **Step 1: Write failing behavioral cache tests**

Use a unique temporary directory per test and a literal snapshot whose `fetchedAt` is hand-derived. Add:

```swift
@Test func `cache round trips both providers`() throws
@Test func `saving a combined envelope preserves the other provider`() throws
@Test func `corrupt cache fails open with no snapshots`() throws
@Test func `unsupported envelope version fails open`() throws
@Test func `entries fetched more than seven days ago are hidden`() throws
```

The round-trip assertion compares decoded snapshot values, not encoded bytes. The provider-preservation test loads, changes only `.codex`, saves the combined dictionary, and proves the Claude value remains equal to its original literal snapshot.

- [x] **Step 2: Run the cache tests and verify RED**

Run:

```bash
swift test --filter ResetAnnouncementCacheStoreTests
```

Expected: compilation fails because `ResetAnnouncementCacheStore` does not exist.

- [x] **Step 3: Implement the atomic versioned store**

Use an internal envelope:

```swift
private struct Envelope: Codable {
    let version: Int
    let snapshots: [String: ResetAnnouncementSnapshot]
}
```

The default URL is `Application Support/CodexBar/reset-announcements-v1.json`. `save` creates the `CodexBar` directory and writes encoded JSON with `.atomic`; `load` returns `[:]` for missing, corrupt, unknown-version, provider-mismatched, or older-than-seven-days entries. Validate that each dictionary key equals `snapshot.provider.rawValue`.

- [x] **Step 4: Run focused cache and feed tests**

Run:

```bash
swift test --filter 'ResetAnnouncement(CacheStore|Fetcher)Tests'
```

Expected: both suites pass.

- [x] **Step 5: Commit the cache**

```bash
git add Sources/CodexBarCore/ResetAnnouncements/ResetAnnouncementCacheStore.swift Tests/CodexBarTests/ResetAnnouncementCacheStoreTests.swift
git commit -m "feat: cache reset announcements"
```

---

### Task 3: Tracking Preference and Sync Compatibility

**Files:**
- Modify: `Sources/CodexBar/SettingsStoreState.swift`
- Modify: `Sources/CodexBar/SettingsStore.swift`
- Modify: `Sources/CodexBar/SettingsStore+Defaults.swift`
- Modify: `Sources/CodexBar/SettingsStore+MenuObservation.swift`
- Modify: `Sources/CodexBar/SettingsStore+Sync.swift`
- Modify: `Sources/CodexBarCore/Sync/SyncModels.swift`
- Modify: `Sources/CodexBar/PreferencesGeneralPane.swift`
- Modify: `Tests/CodexBarTests/SettingsStoreRefreshDefaultTests.swift`
- Modify: `Tests/CodexBarTests/CloudSyncSettingsTests.swift`

**Interfaces:**
- Produces: `SettingsStore.resetAnnouncementTrackingEnabled: Bool` persisted under the same key.
- Produces: optional `SyncedPreferences.resetAnnouncementTrackingEnabled: Bool?` for older-client compatibility.
- Consumes: existing background-work revision and settings sync machinery.

- [x] **Step 1: Write failing preference behavior tests**

Add these assertions using isolated `UserDefaults` suites:

```swift
@Test func `reset announcement tracking defaults on and persists explicit opt out`() throws {
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let store = SettingsStore(userDefaults: defaults, startConfigWatcher: false)
    #expect(store.resetAnnouncementTrackingEnabled)
    store.resetAnnouncementTrackingEnabled = false
    #expect(defaults.object(forKey: "resetAnnouncementTrackingEnabled") as? Bool == false)
}
```

Extend sync tests so a remote `false` applies locally, while a JSON payload with the field removed decodes `nil` and leaves the local value unchanged.

- [x] **Step 2: Run settings tests and verify RED**

Run:

```bash
swift test --filter 'SettingsStoreRefreshDefaultTests|CloudSyncSettingsTests'
```

Expected: compilation fails on the missing preference.

- [x] **Step 3: Implement state, persistence, observation, sync, and UI**

Add `resetAnnouncementTrackingEnabled` beside `statusChecksEnabled` in `SettingsDefaultsState`. Load it with:

```swift
userDefaults.object(forKey: "resetAnnouncementTrackingEnabled") as? Bool ?? true
```

Its setter must guard duplicate values, persist the Boolean, and call `noteBackgroundWorkSettingsChanged()`. Observe it in both menu and background-work settings paths. Add it to `SyncedPreferences` as optional with a defaulted initializer parameter so older source call sites and payloads remain compatible; apply only when non-nil.

Add this General → Refreshing toggle after provider status checks:

```swift
Toggle(isOn: self.$settings.resetAnnouncementTrackingEnabled) {
    SettingsRowLabel(
        L("Track reset announcements"),
        subtitle: L("Check community trackers for global Codex and Claude usage-limit announcements."))
}
```

- [x] **Step 4: Run settings tests and verify GREEN**

Run:

```bash
swift test --filter 'SettingsStoreRefreshDefaultTests|CloudSyncSettingsTests'
```

Expected: both suites pass, including legacy payload decode.

- [x] **Step 5: Commit the setting**

```bash
git add Sources/CodexBar/SettingsStoreState.swift Sources/CodexBar/SettingsStore.swift Sources/CodexBar/SettingsStore+Defaults.swift Sources/CodexBar/SettingsStore+MenuObservation.swift Sources/CodexBar/SettingsStore+Sync.swift Sources/CodexBarCore/Sync/SyncModels.swift Sources/CodexBar/PreferencesGeneralPane.swift Tests/CodexBarTests/SettingsStoreRefreshDefaultTests.swift Tests/CodexBarTests/CloudSyncSettingsTests.swift
git commit -m "feat: add reset announcement preference"
```

---

### Task 4: UsageStore Refresh, Coalescing, and Cache Publication

**Files:**
- Create: `Sources/CodexBar/UsageStore+ResetAnnouncements.swift`
- Modify: `Sources/CodexBar/UsageStore.swift`
- Modify: `Sources/CodexBar/UsageStore+Accessors.swift`
- Modify: `Sources/CodexBarCore/Logging/LogCategories.swift`
- Modify: `Tests/CodexBarTests/TestStores.swift`
- Create: `Tests/CodexBarTests/UsageStoreResetAnnouncementTests.swift`

**Interfaces:**
- Consumes: `ResetAnnouncementFetching`, `ResetAnnouncementCacheStore`, and the preference from Tasks 1–3.
- Produces: observable `resetAnnouncementSnapshots: [UsageProvider: ResetAnnouncementSnapshot]`.
- Produces: `func resetAnnouncementSnapshot(for provider: UsageProvider, now: Date = Date()) -> ResetAnnouncementSnapshot?`.
- Produces: `func refreshResetAnnouncement(_ provider: UsageProvider, force: Bool = false, now: Date = Date()) async`.
- Produces: `func cancelResetAnnouncementRefreshes()`.

- [ ] **Step 1: Write failing store policy tests against a real UsageStore**

Create an actor fake at the external feed boundary:

```swift
actor ResetAnnouncementFetcherFake: ResetAnnouncementFetching {
    private(set) var calls: [UsageProvider] = []
    var results: [UsageProvider: Result<ResetAnnouncementSnapshot, Error>]

    init(results: [UsageProvider: Result<ResetAnnouncementSnapshot, Error>]) {
        self.results = results
    }

    func fetch(provider: UsageProvider, now: Date) async throws -> ResetAnnouncementSnapshot {
        self.calls.append(provider)
        return try self.results[provider]!.get()
    }
}
```

Add tests with literal dates and temporary cache URLs:

```swift
@Test func `refresh publishes and persists one provider without replacing the other`() async throws
@Test func `five minute freshness gate suppresses a duplicate request`() async throws
@Test func `forced refresh bypasses the five minute gate`() async throws
@Test func `concurrent callers coalesce into one feed request`() async throws
@Test func `one provider failure preserves both last known snapshots`() async throws
@Test func `disabled tracking performs no request and hides cached presentation`() async throws
@Test func `cache hydrates synchronously during store initialization`() throws
@Test func `snapshot accessor hides a cache older than seven days`() throws
```

Assertions observe store snapshots, cache reload results, and fake call counts. They do not assert internal task dictionaries.

- [ ] **Step 2: Run the store tests and verify RED**

Run:

```bash
swift test --filter UsageStoreResetAnnouncementTests
```

Expected: compilation fails because UsageStore has no announcement dependencies or state.

- [ ] **Step 3: Add injected dependencies and cache hydration**

Extend `UsageStore.init` with defaulted trailing parameters:

```swift
resetAnnouncementFetcher: any ResetAnnouncementFetching = ResetAnnouncementFetcher(),
resetAnnouncementCacheStore: ResetAnnouncementCacheStore = ResetAnnouncementCacheStore()
```

Store them in `@ObservationIgnored` properties. Add observable snapshots to `menuObservationToken`. Hydrate the cache before `bindSettings()`.

Track last attempts and in-flight entries by provider. Use a UUID publication token with each `Task<ResetAnnouncementSnapshot, Error>` so actor reentrancy and cancellation cannot publish an obsolete result. A second caller awaits the existing task. Only the owner publishes, saves the combined snapshot dictionary, and clears its matching token.

The static freshness predicate is exactly:

```swift
static func resetAnnouncementRefreshIsDue(lastAttempt: Date?, now: Date) -> Bool {
    guard let lastAttempt else { return true }
    return now.timeIntervalSince(lastAttempt) >= 5 * 60 || now < lastAttempt
}
```

On errors, log provider and error type under `LogCategories.resetAnnouncements`, preserve state, and never copy the error into usage errors.

- [ ] **Step 4: Wire periodic and forced refresh paths**

In `runRefresh`, derive tracked providers from `displayEnabledProviders` independently of CLI availability. Add Codex/Claude announcement refresh tasks to the existing task group. Pass `force: enrichmentMode != .automatic`; the task must not be awaited by or coupled to each provider's usage publication beyond sharing the outer task group.

When settings disable tracking, cancel current announcement tasks and leave cache intact. When enabled, the existing settings-change refresh schedules a normal attempt.

- [ ] **Step 5: Run store, parser, and cache tests**

Run:

```bash
swift test --filter 'UsageStoreResetAnnouncementTests|ResetAnnouncement(CacheStore|Fetcher)Tests'
```

Expected: all announcement state tests pass.

- [ ] **Step 6: Commit store integration**

```bash
git add Sources/CodexBar/UsageStore.swift Sources/CodexBar/UsageStore+Accessors.swift Sources/CodexBar/UsageStore+ResetAnnouncements.swift Sources/CodexBarCore/Logging/LogCategories.swift Tests/CodexBarTests/TestStores.swift Tests/CodexBarTests/UsageStoreResetAnnouncementTests.swift
git commit -m "feat: refresh reset announcements in usage store"
```

---

### Task 5: Pure Announcement Presentation Model

**Files:**
- Create: `Sources/CodexBar/ResetAnnouncementPresentation.swift`
- Modify: `Sources/CodexBar/MenuCardView.swift`
- Modify: `Sources/CodexBar/MenuCardView+ModelInput.swift`
- Modify: `Sources/CodexBar/MenuCardView+ModelHelpers.swift`
- Modify: `Sources/CodexBar/StatusItemController+MenuCardModel.swift`
- Create: `Tests/CodexBarTests/ResetAnnouncementPresentationTests.swift`

**Interfaces:**
- Consumes: `ResetAnnouncementSnapshot` from Task 1 and store accessor from Task 4.
- Produces: `ResetAnnouncementPresentation: Equatable` with provider, title, timing text, summary, source label, freshness text, symbol name, validated source URL, and tracker URL.
- Produces: optional `resetAnnouncement` on `UsageMenuCardView.Model` and optional snapshot input on `UsageMenuCardView.Model.Input`.

- [ ] **Step 1: Write failing pure presentation tests**

Build snapshots directly with literal dates and assert user-visible outcomes:

```swift
@Test func `regular reset says Global reset and formats relative time`() throws
@Test func `banked reset says Banked reset`() throws
@Test func `active watch uses forecast text instead of completed wording`() throws
@Test func `provisional Claude reset says Possible reset`() throws
@Test func `policy event says Limit change`() throws
@Test func `source more than 24 hours behind fetch says Feed may be stale`() throws
@Test func `fresh source reports an Updated relative label`() throws
@Test func `providers other than Codex and Claude produce no presentation`() throws
@Test func `model factory carries announcement independently of quota metrics`() throws
```

For example, with `announcedAt = now - 3_600`, expect a non-empty localized one-hour relative string and title exactly `L("Global reset")`; do not derive expected labels by calling the presentation builder.

- [ ] **Step 2: Run presentation tests and verify RED**

Run:

```bash
swift test --filter ResetAnnouncementPresentationTests
```

Expected: compilation fails because the presentation model does not exist.

- [ ] **Step 3: Implement deterministic presentation**

Implement:

```swift
struct ResetAnnouncementPresentation: Equatable {
    let provider: UsageProvider
    let title: String
    let timingText: String
    let summary: String
    let sourceLabel: String
    let freshnessText: String
    let symbolName: String
    let sourceURL: URL?
    let trackerURL: URL

    static func make(snapshot: ResetAnnouncementSnapshot, now: Date) -> Self?
}
```

Use `RelativeDateTimeFormatter` for event and update labels. Active watches use their scope/forecast text while unexpired. Use symbols `arrow.clockwise.circle`, `creditcard`, `clock.badge.exclamationmark`, and `arrow.up.right.circle` for regular, banked, watch/provisional, and policy events respectively.

Add a default-nil announcement input and model property. `StatusItemController.menuCardModel` supplies the store snapshot for Codex and Claude cards on every surface when tracking is enabled; account override cards also receive it because the announcement is provider-wide rather than account-owned. Include announcement identity/kind in compatible-layout and height fingerprint logic so a changed event rebuilds the row.

- [ ] **Step 4: Run presentation and existing menu model tests**

Run:

```bash
swift test --filter 'ResetAnnouncementPresentationTests|UsageMenuCardLayoutTests|StatusItemControllerMenuTests'
```

Expected: all selected suites pass.

- [ ] **Step 5: Commit presentation plumbing**

```bash
git add Sources/CodexBar/ResetAnnouncementPresentation.swift Sources/CodexBar/MenuCardView.swift Sources/CodexBar/MenuCardView+ModelInput.swift Sources/CodexBar/MenuCardView+ModelHelpers.swift Sources/CodexBar/StatusItemController+MenuCardModel.swift Tests/CodexBarTests/ResetAnnouncementPresentationTests.swift
git commit -m "feat: model reset announcement menu content"
```

---

### Task 6: Provider Menu Row, Detail Submenu, and Overview

**Files:**
- Create: `Sources/CodexBar/ResetAnnouncementMenuViews.swift`
- Create: `Sources/CodexBar/StatusItemController+ResetAnnouncements.swift`
- Modify: `Sources/CodexBar/StatusItemController+Menu.swift`
- Modify: `Sources/CodexBar/StatusItemController+MenuTypes.swift`
- Modify: `Sources/CodexBar/StatusItemController+Actions.swift`
- Create: `Tests/CodexBarTests/StatusMenuResetAnnouncementTests.swift`

**Interfaces:**
- Consumes: `UsageMenuCardView.Model.resetAnnouncement` from Task 5.
- Produces: `ResetAnnouncementMenuRowView` and `ResetAnnouncementDetailView`.
- Produces: `makeResetAnnouncementSubmenu(presentation:width:)` and URL-opening action.
- Produces: menu item identifier `menuCardResetAnnouncement`.

- [ ] **Step 1: Write failing menu-placement tests through existing controller seams**

Use the repository's status-menu test store/controller helpers and injected snapshots. Add:

```swift
@Test func `Codex provider menu places announcement after usage and before credits`() throws
@Test func `Claude provider menu includes an announcement row`() throws
@Test func `untracked provider menu has no announcement row`() throws
@Test func `disabled tracking hides a cached announcement row`() throws
@Test func `merged overview row includes the provider announcement summary`() throws
@Test func `announcement submenu exposes only validated original and tracker actions`() throws
```

Assert stable represented-object identifiers and menu order. Do not inspect private SwiftUI hierarchy text; assert the real menu model, item identifiers, submenu actions, and represented URLs.

- [ ] **Step 2: Run menu tests and verify RED**

Run:

```bash
swift test --filter StatusMenuResetAnnouncementTests
```

Expected: tests fail because no announcement menu item is built.

- [ ] **Step 3: Implement the compact row and detail view**

The row uses the existing menu highlight environment and layout constants:

```swift
struct ResetAnnouncementMenuRowView: View {
    let presentation: ResetAnnouncementPresentation
    let width: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: self.presentation.symbolName)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(self.presentation.title).font(.footnote.weight(.semibold))
                    Spacer()
                    Text(self.presentation.timingText).font(.caption)
                }
                Text(self.presentation.summary).font(.caption).lineLimit(1)
                Text(L("Community tracker")).font(.caption2)
            }
        }
        .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
        .padding(.vertical, 6)
        .frame(width: self.width, alignment: .leading)
    }
}
```

The detail view wraps the complete summary and metadata at the same menu width. Build a normal `NSMenu` containing the hosted detail view, then standard “View original post” and provider tracker items. Represent actions with `URL` objects and open them through `NSWorkspace.shared.open` after a final HTTPS/host check.

- [ ] **Step 4: Place the row on provider and overview surfaces**

In `addMenuCardSections`, add a separator and `menuCardResetAnnouncement` immediately after the usage/header item and before storage/credits/cost. Attach the detail submenu.

In `OverviewMenuCardRowView`, render the compact announcement content below the usage/storage block without adding a second provider header. Keep the existing row submenu behavior unchanged.

Add equivalent announcement content to the monolithic `UsageMenuCardView.body` path so non-sectioned provider cards do not silently lose the feature.

- [ ] **Step 5: Run menu and presentation tests**

Run:

```bash
swift test --filter 'StatusMenuResetAnnouncementTests|ResetAnnouncementPresentationTests|StatusMenuNativeSectionSpacingTests'
```

Expected: all selected tests pass and native section spacing remains unchanged outside the new row.

- [ ] **Step 6: Commit menu UI**

```bash
git add Sources/CodexBar/ResetAnnouncementMenuViews.swift Sources/CodexBar/StatusItemController+ResetAnnouncements.swift Sources/CodexBar/StatusItemController+Menu.swift Sources/CodexBar/StatusItemController+MenuTypes.swift Sources/CodexBar/StatusItemController+Actions.swift Tests/CodexBarTests/StatusMenuResetAnnouncementTests.swift
git commit -m "feat: show reset announcements in provider menus"
```

---

### Task 7: Menu-Open Freshness and End-to-End Verification

**Files:**
- Modify: `Sources/CodexBar/StatusItemController+Menu.swift`
- Modify: `Tests/CodexBarTests/StatusMenuOpenRefreshTests.swift`
- Modify: `docs/ui.md`
- Modify: `docs/refresh-loop.md`

**Interfaces:**
- Consumes: `refreshResetAnnouncement(_:force:now:)` from Task 4.
- Produces: stale-on-open community refresh without forcing quota refresh.

- [ ] **Step 1: Write failing menu-open refresh tests**

Add behavioral cases to the existing menu-open suite:

```swift
@Test func `opening a Codex menu refreshes announcement data older than five minutes`() async throws
@Test func `opening a fresh Codex menu does not duplicate the announcement request`() async throws
@Test func `opening an overview refreshes stale Codex and Claude announcements independently`() async throws
@Test func `manual refresh mode still permits a user initiated menu open freshness check`() async throws
```

Use the fake feed boundary and existing delayed-menu-refresh testing hook. Assert feed calls and resulting menu model snapshots, not the scheduling task itself.

- [ ] **Step 2: Run menu-open tests and verify RED**

Run:

```bash
swift test --filter StatusMenuOpenRefreshTests
```

Expected: the new tests fail because menu open does not request announcement freshness.

- [ ] **Step 3: Add non-blocking menu-open refresh**

Within the existing delayed menu-open task, derive displayed Codex/Claude providers and call their non-forced announcement refresh concurrently before the early return for an empty usage refresh plan. Do not add them to `MenuOpenRefreshPlan.providers`, because quota refresh and announcement refresh have different freshness rules.

After a new snapshot publishes, rely on UsageStore observation and the existing open-menu invalidation path; do not rebuild synchronously inside `menuWillOpen`.

- [ ] **Step 4: Document the final behavior**

In `docs/ui.md`, add a Reset announcements subsection describing the distinct community row, event kinds, detail links, and explicit separation from account reset countdowns. In `docs/refresh-loop.md`, document the five-minute attempt gate, menu-open behavior, last-known-good cache, independent failure handling, and Low Power Mode/manual-refresh semantics.

- [ ] **Step 5: Run focused regression suites**

Run:

```bash
swift test --filter 'ResetAnnouncement|StatusMenuOpenRefreshTests|CloudSyncSettingsTests|SettingsStoreRefreshDefaultTests'
```

Expected: all selected suites pass.

- [ ] **Step 6: Run formatting, lint, build, and full tests**

Run in order:

```bash
swift build
make check
make test
```

If the default `.build/build.db` repeats the previously observed disk I/O failure, move only that generated database aside, rerun with a new repository-local scratch path, and record both commands and outcomes. Do not treat a discovery/cache I/O error as a passing test run.

- [ ] **Step 7: Verify the packaged app build without provider probes**

Package the already-tested executable while explicitly skipping the packaged launch smoke test:

```bash
CODEXBAR_SKIP_LAUNCH_SMOKE=1 ./Scripts/package_app.sh debug
```

Expected: `CodexBar.app` is produced successfully. Do not launch it during verification, sign into browsers, import cookies, or run live provider probes; the focused menu tests already exercise regular/watch/banked/provisional/policy fixture states.

- [ ] **Step 8: Commit docs and menu-open integration**

```bash
git add Sources/CodexBar/StatusItemController+Menu.swift Tests/CodexBarTests/StatusMenuOpenRefreshTests.swift docs/ui.md docs/refresh-loop.md
git commit -m "feat: refresh announcements when menus open"
```

- [ ] **Step 9: Final review and branch state**

Run:

```bash
git diff --check origin/main...HEAD
git status --short --branch
git log --oneline origin/main..HEAD
```

Expected: no whitespace errors, a clean feature worktree, and atomic commits covering design, feeds, cache, settings, store, menu UI, and refresh integration.
