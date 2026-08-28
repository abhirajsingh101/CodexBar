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
            "stats": {
              "total": 47,
              "last_reset_at": "2026-08-27T16:35:05Z",
              "days_since_last": 0.7,
              "avg_interval_days": 7.5
            }
          },
          "meta": {"api_version": "v1", "generated_at": "2026-08-28T10:01:00Z"}
        }
        """#
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.kind == .activeWatch)
        #expect(snapshot.featured.verification == .upstream)
        #expect(snapshot.featured.summary == "Reset incoming.")
        #expect(snapshot.featured.scope == "in the next hour")
        #expect(snapshot.latestReset?.summary == "Brand new usage for all users.")
    }

    @Test
    func `Claude provisional ids are not presented as curated resets`() async throws {
        // swiftlint:disable line_length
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
        // swiftlint:enable line_length
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .claude, now: self.now)

        #expect(snapshot.featured.id == "200")
        #expect(snapshot.featured.verification == .provisional)
        #expect(snapshot.latestPolicyChange?.id == "100")
        #expect(snapshot.latestReset?.id == "200")
    }

    @Test
    func `Codex banked resets preserve their kind`() async throws {
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(self.codexJSON(resetType: "banked")))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.kind == .bankedReset)
        #expect(snapshot.latestReset?.kind == .bankedReset)
    }

    @Test
    func `Codex expired watch falls back to completed reset`() async throws {
        let json = self.codexJSON(activeWatch: #"""
        {
          "level":"strong",
          "reset_chance_percent":90,
          "forecast_window":"soon",
          "observed_at":"2026-08-27T09:00:00Z",
          "expires_at":"2026-08-27T10:00:00Z",
          "text":"Reset incoming",
          "source":{"type":"x_post","author":"thsottiaux","url":"https://x.com/thsottiaux/status/2093333333333333333"}
        }
        """#)
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.kind == .regularReset)
        #expect(snapshot.featured.id == "2093014447833116908")
    }

    @Test
    func `Codex rejects a non v1 response`() async {
        let json = self.codexJSON().replacingOccurrences(of: #""api_version":"v1""#, with: #""api_version":"v2""#)
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        await #expect(throws: ResetAnnouncementFetchError.self) {
            _ = try await fetcher.fetch(provider: .codex, now: self.now)
        }
    }

    @Test
    func `fetcher rejects a payload larger than 512 KiB before decoding`() async {
        let oversized = String(repeating: "x", count: 512 * 1024 + 1)
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(oversized))

        let error = await #expect(throws: ResetAnnouncementFetchError.self) {
            _ = try await fetcher.fetch(provider: .codex, now: self.now)
        }
        #expect(error == .payloadTooLarge)
    }

    @Test
    func `source URL for the wrong account is removed`() async throws {
        let json = self.codexJSON().replacingOccurrences(
            of: "https://x.com/thsottiaux/status/2093014447833116908",
            with: "https://x.com/not-openai/status/2093014447833116908")
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.sourceURL == nil)
        #expect(snapshot.featured.summary == "Reset completed.")
    }

    @Test
    func `malformed Codex dates reject the response`() async {
        let json = self.codexJSON().replacingOccurrences(
            of: "2026-08-27T16:35:05.000Z",
            with: "Thursday afternoon")
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        await #expect(throws: ResetAnnouncementFetchError.self) {
            _ = try await fetcher.fetch(provider: .codex, now: self.now)
        }
    }

    @Test
    func `Claude events sort by decoded date instead of payload order`() async throws {
        // swiftlint:disable line_length
        let json = self.claudeJSON(events: #"""
        [
          {"id":"300","date":"2026-08-26T09:00:00Z","kind":"reset","scope":"all","note":"Newest reset.","url":"https://x.com/ClaudeDevs/status/300","verification":"curated"},
          {"id":"100","date":"2026-08-28T09:00:00Z","kind":"policy","scope":"paid","note":"Newest event.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"},
          {"id":"200","date":"2026-08-20T09:00:00Z","kind":"reset","scope":"all","note":"Old reset.","url":"https://x.com/ClaudeDevs/status/200","verification":"curated"}
        ]
        """#)
        // swiftlint:enable line_length
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .claude, now: self.now)

        #expect(snapshot.featured.id == "100")
        #expect(snapshot.latestReset?.id == "300")
        #expect(snapshot.latestPolicyChange?.id == "100")
    }

    @Test
    func `Claude policy changes remain distinct from resets`() async throws {
        // swiftlint:disable line_length
        let json = self.claudeJSON(events: #"""
        [{"id":"100","date":"2026-08-28T09:00:00Z","kind":"policy","scope":"paid plans","note":"Weekly limits increased.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"}]
        """#)
        // swiftlint:enable line_length
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .claude, now: self.now)

        #expect(snapshot.featured.kind == .policyChange)
        #expect(snapshot.latestReset == nil)
        #expect(snapshot.latestPolicyChange?.id == "100")
    }

    @Test
    func `Claude rejects a provider account other than ClaudeDevs`() async {
        // swiftlint:disable:next line_length
        let json = self.claudeJSON().replacingOccurrences(of: #""account":"ClaudeDevs""#, with: #""account":"Impostor""#)
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        await #expect(throws: ResetAnnouncementFetchError.self) {
            _ = try await fetcher.fetch(provider: .claude, now: self.now)
        }
    }

    @Test
    func `Claude skips one malformed event and retains valid siblings`() async throws {
        // swiftlint:disable line_length
        let json = self.claudeJSON(events: #"""
        [
          {"id":"broken","date":5,"kind":"reset","scope":"all","note":"Broken.","url":"https://x.com/ClaudeDevs/status/999","verification":"curated"},
          {"id":"100","date":"2026-08-28T09:00:00Z","kind":"reset","scope":"all","note":"Valid reset.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"}
        ]
        """#)
        // swiftlint:enable line_length
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let snapshot = try await fetcher.fetch(provider: .claude, now: self.now)

        #expect(snapshot.featured.id == "100")
        #expect(snapshot.featured.summary == "Valid reset.")
    }

    @Test
    func `Claude rejects a response with no valid display event`() async {
        // swiftlint:disable line_length
        let json = self.claudeJSON(events: #"""
        [{"id":"100","date":"not-a-date","kind":"other","scope":"all","note":"Unknown.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"}]
        """#)
        // swiftlint:enable line_length
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(json))

        let error = await #expect(throws: ResetAnnouncementFetchError.self) {
            _ = try await fetcher.fetch(provider: .claude, now: self.now)
        }
        #expect(error == .noValidEvents)
    }

    @Test
    func `summaries normalize whitespace and stop at 2000 characters`() async throws {
        let longText = "  alpha\n\t" + String(repeating: "z", count: 2100) + "  "
        let jsonObject: [String: Any] = [
            "data": [
                "latest_reset": [
                    "id": "2093014447833116908",
                    "reset_type": "regular",
                    "announced_at": "2026-08-27T16:35:05Z",
                    "text": longText,
                    "source": [
                        "type": "x_post",
                        "author": "thsottiaux",
                        "url": "https://x.com/thsottiaux/status/2093014447833116908",
                    ],
                ],
                "active_watch": NSNull(),
                "stats": ["total": 47],
            ],
            "meta": ["api_version": "v1", "generated_at": "2026-08-28T10:01:00Z"],
        ]
        let data = try JSONSerialization.data(withJSONObject: jsonObject)
        let fetcher = ResetAnnouncementFetcher(transport: self.transport(data))

        let snapshot = try await fetcher.fetch(provider: .codex, now: self.now)

        #expect(snapshot.featured.summary.hasPrefix("alpha "))
        #expect(snapshot.featured.summary.count == 2000)
        #expect(!snapshot.featured.summary.contains("\n"))
        #expect(!snapshot.featured.summary.contains("\t"))
    }

    @Test
    func `requests use exact endpoints and ten second timeouts`() async throws {
        let codexTransport = self.transport(self.codexJSON())
        let claudeTransport = self.transport(self.claudeJSON())

        _ = try await ResetAnnouncementFetcher(transport: codexTransport).fetch(provider: .codex, now: self.now)
        _ = try await ResetAnnouncementFetcher(transport: claudeTransport).fetch(provider: .claude, now: self.now)

        let codexRequest = try #require(await codexTransport.requests().only)
        let claudeRequest = try #require(await claudeTransport.requests().only)
        #expect(codexRequest.url?.absoluteString == "https://codex-resets.com/api/v1/status")
        #expect(claudeRequest.url?.absoluteString == "https://claude-resets.com/api/resets")
        #expect(codexRequest.timeoutInterval == 10)
        #expect(claudeRequest.timeoutInterval == 10)
        #expect(codexRequest.httpMethod == "GET")
        #expect(claudeRequest.httpMethod == "GET")
    }

    private func transport(_ json: String, statusCode: Int = 200) -> ProviderHTTPTransportStub {
        self.transport(Data(json.utf8), statusCode: statusCode)
    }

    private func transport(_ data: Data, statusCode: Int = 200) -> ProviderHTTPTransportStub {
        ProviderHTTPTransportStub { request in
            guard let url = request.url else { throw URLError(.badURL) }
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/2",
                headerFields: ["Content-Type": "application/json"])
            else {
                throw URLError(.badServerResponse)
            }
            return (data, response)
        }
    }

    private func codexJSON(
        resetType: String = "regular",
        activeWatch: String = "null") -> String
    {
        #"""
        {
          "data": {
            "latest_reset": {
              "id":"2093014447833116908",
              "reset_type":"\#(resetType)",
              "announced_at":"2026-08-27T16:35:05.000Z",
              "text":"Reset completed.",
              "source":{"type":"x_post","author":"thsottiaux","url":"https://x.com/thsottiaux/status/2093014447833116908"}
            },
            "active_watch": \#(activeWatch),
            "stats":{"total":47,"last_reset_at":"2026-08-27T16:35:05Z","days_since_last":0.7,"avg_interval_days":7.5}
          },
          "meta":{"api_version":"v1","generated_at":"2026-08-28T10:01:00Z"}
        }
        """#
    }

    private func claudeJSON(events: String? = nil) -> String {
        // swiftlint:disable line_length
        let resolvedEvents = events ?? #"""
        [{"id":"100","date":"2026-08-28T09:00:00Z","kind":"reset","scope":"all","note":"Reset completed.","url":"https://x.com/ClaudeDevs/status/100","verification":"curated"}]
        """#
        return #"""
        {
          "providers": {
            "claude": {
              "name":"Claude",
              "product":"Claude Code",
              "account":"ClaudeDevs",
              "accountUrl":"https://x.com/ClaudeDevs",
              "events":\#(resolvedEvents)
            }
          },
          "meta": {
            "asOf":"2026-08-28T10:00:00Z",
            "detector":{"status":"fresh","asOf":"2026-08-28T10:00:00Z","lastCheckedAt":"2026-08-28T09:59:00Z","lastSuccessfulCheckAt":"2026-08-28T09:59:00Z","lastDetectedAt":null,"source":"api.fxtwitter.com","pollIntervalSeconds":180},
            "provisionalEventIds":[],
            "provisionalPolicyIds":[]
          }
        }
        """#
        // swiftlint:enable line_length
    }
}

private extension Collection {
    var only: Element? {
        self.count == 1 ? self.first : nil
    }
}
