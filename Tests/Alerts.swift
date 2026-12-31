import Foundation
import UserNotifications

@main struct AlertTests {
    @MainActor static func main() throws {
        let data = Data(
            #"""
            {
                "updated_at": "2026-12-31T06:29:48.934Z",
                "last_reset_at": "2026-12-30T01:37:03.000Z",
                "probabilities": {"rounded_24h": 35, "rounded_48h": 55}
            }
            """#.utf8)
        let issuance = try Date(
            "2026-12-31T06:29:48.934Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let now = issuance + 1
        let http = HTTPURLResponse(
            url: PublishedForecast.endpoint, statusCode: 200, httpVersion: nil,
            headerFields: ["X-Published-Expires-At": "2026-12-31T06:32:40.000Z"])!
        let live = try PublishedForecast.parse(data, http: http, at: now)
        var state = ForecastAlerts()
        var count = 0
        func check(_ result: Bool, _ label: String) {
            guard result else { fatalError(label) }
            count += 1
        }
        func sample(_ elapsed: Double, _ amount: Double, _ bytes: Data = data, ttl: Double = 180) -> RadarNotice? {
            let date = now + elapsed
            let v = PublishedForecast(
                hours24: amount, hours48: max(amount, 85), updated: date, expires: date + ttl, received: date)
            return state.observe(v, data: bytes, now: max(date, now))
        }
        check(state.observe(live, data: data, now: now) == nil, "initial forecast")
        check(sample(10, 92, ttl: -1) == nil, "expired")
        check(sample(11, 69) == nil, "under")
        let warning = sample(12, 70)
        check(warning?.kind == .probability && warning?.body.contains("48h 85%") == true, "threshold")
        check(warning?.request.trigger == nil && warning?.request.content.sound == nil, "quiet")
        check(sample(13, 95) == nil, "sustained")
        state = try JSONDecoder().decode(ForecastAlerts.self, from: JSONEncoder().encode(state))
        check(sample(12, 80) == nil, "replay")
        check(sample(14, 68) == nil && sample(15, 72) == nil, "jitter")
        check(sample(16, 60) == nil && sample(17, 75) == nil, "cooldown")
        check(sample(22000, 60) == nil && sample(22100, 71)?.kind == .probability, "rearm")
        let reset = Data(#"{"last_reset_at":"2026-12-31T12:33:00Z"}"#.utf8)
        let future = Data(#"{"last_reset_at":"2027-12-31T12:33:00Z"}"#.utf8)
        check(sample(22110, 75, future) == nil, "future record")
        check(sample(22120, 30, reset)?.kind == .reset, "confirmed")
        check(sample(22121, 30, reset) == nil, "duplicate")
        check(sample(22122, 30) == nil && sample(22123, 30, reset) == nil, "rollback")
        check(sample(22124, 30, Data("{}".utf8)) == nil, "missing record")
        state = ForecastAlerts()
        check(sample(1, 80) == nil && sample(2, 90) == nil, "no initial high")
        check(sample(90000, 40, reset) == nil, "old event")
        var quotas = RecoveryDetector()
        func observe(_ t: Double, _ weekly: Double, _ short: Double, _ until: Double) -> RadarNotice? {
            let date = now + t
            let q = Quota(weekly: Allowance(weekly, resets: now + until), short: Allowance(short), checked: date)
            return quotas.observe(QuotaSet(codex: q, gemini: q, claude: q), now: date)
        }
        check(observe(0, 40, 0, 60) == nil, "initial quotas")
        check(quotas.observe(QuotaSet(), now: now + 10) == nil, "offline")
        check(observe(20, 43, 0, 60) == nil, "correction")
        check(observe(60, 100, 0, 60) == nil, "expired read")
        let restored = observe(61, 100, 100, 99999)
        check(
            restored?.kind == .quota && restored?.body == "Gemini、Claude、Codex 5h 100% · 周 100%", "one batched notice")
        check(observe(62, 100, 100, 99999) == nil, "same")
        check(observe(63, 100, 0, 99999) == nil && observe(64, 100, 100, 99999) == nil, "quota jitter")
        check(
            observe(2000, 100, 0, 99999) == nil && observe(2001, 100, 1, 99999)?.kind == .quota, "positive after zero")
        check(observe(2010, 100, 0, 99999) == nil && observe(50000, 100, 99, 99999) == nil, "long absence")
        let examples = SmartAlerts.examples(at: now)
        check(
            examples.map(\.identifier) == [
                "radar.demo.quota.short", "radar.demo.quota.weekly", "radar.demo.reset", "radar.demo.probability",
            ], "isolated identifiers")
        check(examples.allSatisfy { $0.content.title.hasPrefix("【DEMO】") }, "demo labels")
        check(examples[0].content.body == "Gemini、Claude 5h 100%", "short windows")
        check(examples[1].content.body == "Codex 周 100%", "weekly window")
        check(examples[2].content.body == "12/31 14:28 · 站点已确认", "brief reset")
        check(examples[3].content.body == "24h 75% · 48h 90%", "brief probabilities")
        check(examples.allSatisfy { $0.content.sound == nil && $0.trigger == nil }, "demo quiet")
        check(
            warning?.request.identifier == "radar.probability"
                && warning?.request.content.title.contains("DEMO") == false, "live format")
        for message in examples + [warning!.request] {
            let a = message.distinctDelivery()
            let b = message.distinctDelivery()
            check(
                a.identifier != b.identifier && a.identifier.hasPrefix(message.identifier + ".")
                    && a.content.title == message.content.title && a.content.body == message.content.body,
                "distinct delivery")
        }
        print("\(count) alert checks passed")
    }
}
