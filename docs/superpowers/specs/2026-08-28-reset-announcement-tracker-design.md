# Reset Announcement Tracker Design

**Date:** 2026-08-28

**Status:** Approved for implementation

## Goal

Show community-tracked global Codex and Claude Code usage-limit announcements inside CodexBar without conflating them with each account's personal rolling quota windows.

## Scope

The first release supports:

- Codex reset data from `https://codex-resets.com/api/v1/status`.
- Claude data from `https://claude-resets.com/api/resets`.
- Codex regular resets, banked reset credits, and unexpired active-watch signals.
- Claude completed resets, provisional reset signals, and usage-limit policy changes.
- A compact announcement row in Codex and Claude provider menus.
- A detail submenu with the announcement summary, freshness, original X post, and community tracker link.
- A General setting named “Track reset announcements,” enabled by default.
- Last-known-good local caching and independent failure handling per provider.

This release does not add macOS notifications, scrape X directly, predict resets locally, alter quota counters, or display announcements for providers other than Codex and Claude.

## Product Semantics

Global announcements and personal quota resets are different concepts:

- Personal quota windows are account-specific values fetched from Codex or Claude and continue to drive existing usage bars and “resets in” countdowns.
- Announcement events are provider-wide community observations. They never modify snapshots, quota percentages, reset dates, reset celebrations, warning state, or banked-credit balances.
- Every announcement surface says “Community tracker” and links to the original source when a validated source URL is available.
- A Codex active watch is displayed as an incoming signal only while its `expires_at` is in the future. It is never presented as a completed reset.
- A Claude event listed in `meta.provisionalEventIds` is labeled “Possible reset” until the feed promotes it; it is never presented as curated or confirmed.
- A Claude policy event is labeled as a limit change, not a reset.

## Data Sources and Trust Boundary

Each provider has its own adapter and exact HTTPS endpoint:

| Provider | Endpoint | Accepted origin account |
| --- | --- | --- |
| Codex | `https://codex-resets.com/api/v1/status` | `@thsottiaux` |
| Claude | `https://claude-resets.com/api/resets` | `@ClaudeDevs` |

Requests use `ProviderHTTPTransport`, a 10-second timeout, and no cookies, credentials, browser state, or provider tokens. Responses larger than 512 KiB are rejected before decoding.

Decoded source URLs must use HTTPS, have host `x.com` or `twitter.com`, and contain the expected account plus a numeric `/status/<id>` path. Invalid source URLs are discarded. An event may still be cached and shown as community data, but the app will not open an unvalidated URL.

Codex responses must report API version `v1`. Claude responses must contain the `claude` provider whose account is exactly `ClaudeDevs`. Unknown JSON fields are ignored so additive feed changes remain compatible.

Text is trimmed, control characters are normalized to spaces, repeated whitespace is collapsed, and stored summaries are capped at 2,000 characters. UI presentation applies its own line limits.

## Normalized Model

The app owns a feed-independent Codable model:

```swift
enum ResetAnnouncementKind: String, Codable, Sendable {
    case regularReset
    case bankedReset
    case activeWatch
    case policyChange
}

enum ResetAnnouncementVerification: String, Codable, Sendable {
    case curated
    case upstream
    case provisional
}

struct ResetAnnouncement: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let provider: UsageProvider
    let kind: ResetAnnouncementKind
    let verification: ResetAnnouncementVerification
    let announcedAt: Date
    let expiresAt: Date?
    let scope: String?
    let summary: String
    let sourceURL: URL?
    let trackerURL: URL
}

struct ResetAnnouncementSnapshot: Codable, Equatable, Sendable {
    let provider: UsageProvider
    let featured: ResetAnnouncement
    let latestReset: ResetAnnouncement?
    let latestPolicyChange: ResetAnnouncement?
    let fetchedAt: Date
    let sourceUpdatedAt: Date?
}
```

Selection rules are deterministic:

1. An unexpired Codex active watch is featured.
2. Otherwise a newest Claude provisional reset signal is featured and explicitly labeled unverified.
3. Otherwise the newest completed reset or policy event is featured.
4. Claude events are sorted by decoded date rather than trusting payload order.
5. Expired watches are ignored.
6. Malformed individual Claude events are skipped; the snapshot is accepted only when at least one valid display event remains.

## Refresh and State Flow

```text
Codex adapter ──┐
                ├─> normalized snapshot ─> last-known-good cache ─> UsageStore ─> menu model
Claude adapter ─┘
```

`UsageStore` owns observable snapshots keyed by `UsageProvider`, plus non-observable last-attempt timestamps and in-flight tasks.

Refresh behavior:

- Load the cache synchronously when `UsageStore` is initialized.
- Refresh enabled Codex and Claude providers during the normal provider refresh task group.
- Refresh a displayed provider when its menu opens and its successful snapshot or last attempt is older than five minutes.
- Manual refresh bypasses the five-minute freshness gate.
- Automatic refresh follows the existing refresh frequency and Low Power Mode policy. Manual refresh mode does not create a new background timer.
- Requests for the same provider coalesce so menu-open and timer refreshes cannot duplicate network work.
- Disabling tracking cancels in-flight announcement work and hides announcement rows. Cached data remains on disk so re-enabling is instant.

Provider failures are siloed. A Codex feed failure cannot suppress a Claude update, and neither can fail or delay usage publication. On failure, the store preserves the last-known-good snapshot and records a diagnostic log entry. It does not replace useful content with an error.

## Cache

`ResetAnnouncementCacheStore` persists a versioned Codable envelope in application support using an atomic write. The default path is:

```text
~/Library/Application Support/CodexBar/reset-announcements-v1.json
```

The store accepts an injected file URL for tests. Cache decoding is fail-open: corrupt, unknown-version, or invalid snapshots are ignored without deleting user data or preventing launch. A successful provider refresh updates only that provider's entry and writes the combined envelope atomically.

Cache entries older than seven days remain decodable but are not shown. A snapshot whose source timestamp is more than 24 hours behind `fetchedAt` is labeled “Feed may be stale.” Otherwise the detail submenu shows “Updated <relative time>.”

## UI

The existing provider usage card remains unchanged. A separate hosted row appears after the usage/header section and before credits, extra usage, and cost sections for Codex and Claude.

The compact row contains:

- A symbol reflecting the kind: reset, banked credit, incoming watch, or policy change.
- A short kind label such as “Global reset,” “Banked reset,” “Reset watch,” “Possible reset,” or “Limit change.”
- Relative time or active-watch forecast text.
- One truncated summary line.
- A subtle “Community tracker” source label.

The row has a submenu containing:

- The complete normalized summary as a disabled, wrapping hosted view.
- Scope and freshness metadata when present.
- “View original post” when the source URL passed validation.
- “Open Codex Reset Tracker” or “Open Claude Reset Tracker.”

The announcement row is included in provider-specific menus and compact merged-overview provider rows. It is not added to menu-bar icons or widgets.

All user-facing strings use the existing localization helper. The first implementation adds English source strings and relies on the repository's localization extraction workflow for catalogs.

## Setting

General → Refreshing gains:

```text
Track reset announcements
Check community trackers for global Codex and Claude usage-limit announcements.
```

The default is `true`. It participates in settings observation and shared preference sync using the existing settings model. Turning it off prevents new community-tracker requests and hides cached presentation without affecting provider status checks.

## Error Handling and Diagnostics

- HTTP, size, schema, date, and trust-validation failures are logged under a dedicated reset-announcements category.
- Logs include provider, endpoint host, and error class but never response bodies.
- A failed refresh preserves cached content.
- With no valid cache, the row stays hidden rather than adding permanent error noise to the main menu.
- Manual refresh failures remain visible in debug diagnostics; they do not replace the provider usage error subtitle.
- Cancellation is silent and does not update last-success timestamps.

## Testing

Tests use fixtures and `ProviderHTTPTransport` stubs only; they never probe live feeds.

Required coverage:

- Codex parser: regular reset, banked reset, active watch, expired watch, wrong API version, oversized payload, invalid source account, and malformed dates.
- Claude parser: completed reset, provisional reset, policy event, sorting, wrong account, invalid source URL, malformed individual event, and no valid events.
- Normalization: whitespace cleanup, summary bound, watch priority, and latest-event selection.
- Cache: round trip, provider-isolated update, corrupt envelope, unsupported version, and seven-day display expiry.
- Refresh policy: five-minute TTL, force bypass, coalescing, independent provider failures, cancellation, and last-known-good preservation.
- Presentation model: kind labels, relative metadata, stale-feed label, validated actions, Codex/Claude gating, and merged-overview inclusion.
- Settings: default enabled, persistence, observation revision, sync round trip, and disabled network gate.

Verification ends with focused tests, `swift build`, `make check`, and the repository's full `make test` using a fresh scratch/build database if the default SwiftPM database remains unhealthy.

## Rollout and Compatibility

No data migration is required. The cache is additive and versioned. Existing user defaults receive the enabled default when the new key is absent. Existing menu-card constructors receive default `nil` announcement presentation so provider fixtures and call sites remain source-compatible.

If either community API changes incompatibly, CodexBar continues showing a non-stale last-known-good snapshot and all provider usage functionality remains unaffected.
