import CryptoKit
import SwiftUI

@main struct Check {
    @MainActor static func main() async throws {
        let iso = ISO8601DateFormatter()
        let now = iso.date(from: "2026-12-31T15:30:00Z")!
        let start = Beijing.next(now)
        var count = 0
        func check(_ ok: Bool, _ label: String) {
            guard ok else { fatalError(label) }
            count += 1
            print("PASS", label)
        }
        check(Beijing.day(start) == "2027-01-01" && start == now + 1800, "Beijing New Year")
        check(Beijing.day(Beijing.next(iso.date(from: "2028-02-28T10:00:00Z")!)) == "2028-02-29", "leap day")
        typealias JSON = [String: Any]
        var entry: JSON = [
            "date": "2027-01-01", "evaluated_at": iso.string(from: now - 200), "probability": 43,
            "window_start": iso.string(from: start), "window_end": iso.string(from: Beijing.next(start)),
        ]
        var context: JSON = ["reason_tomorrow": "current"]
        var daily: JSON = [
            "timezone": "Asia/Shanghai", "probability_basis": "independent_calendar_day",
            "tomorrow_date": "2027-01-01", "stale_after_seconds": 600, "available": true,
        ]
        func post(_ id: String, _ age: Double, reply: Bool = false) -> JSON {
            [
                "id": id, "published_at": iso.string(from: now - age), "text": "excerpt", "is_reply": reply,
                "url": "https://x.com/thsottiaux/status/" + id, "translations": ["zh-CN": "摘录"],
            ]
        }
        let posts = [
            post("2", 200), post("3", 20, reply: true), post("1", 20), post("1", 20), post("5", -3), post("x", 5),
        ]
        func sample() throws -> Snapshot {
            daily["signal_context"] = context
            daily["tomorrow"] = entry
            let response: JSON = [
                "generated_at": iso.string(from: now), "daily_forecast": daily,
                "forecast": ["probability_24h": 11, "probability_48h": 21],
                "tibo": ["handle": "thsottiaux", "items": posts, "stale": true],
            ]
            return try RadarAPI.decode(JSONSerialization.data(withJSONObject: response), now: now)
        }
        let value = try sample()
        check(value.forecast(at: now) == .valid(43, now - 200), "valid day")
        check(value.forecast(at: now + 400) == .expired, "expiry")
        check(value.forecast(at: start) == .missing, "rollover")
        check(value.rolling?.hours24 == 11 && value.rolling?.hours48 == 21, "separate rolling probabilities")
        daily["today_date"] = "2026-12-31"
        daily["today"] =
            [
                "date": "2026-12-31", "evaluated_at": iso.string(from: now - 50),
                "window_start": iso.string(from: now - 50), "window_end": iso.string(from: start), "probability": 8,
            ] as JSON
        let both = try sample()
        check(
            both.todayForecast(at: now) == .valid(8, now - 50) && both.forecast(at: now) == .valid(43, now - 200),
            "independent daily windows")
        check(both.todayForecast(at: start) == .missing && both.forecast(at: start) == .missing, "both dates roll over")
        check(both.todayForecast(at: now + 550) == .expired, "today expires")
        context["pending_today"] = true
        let firstPending = try sample()
        check(
            firstPending.todayForecast(at: now) == .pending && firstPending.forecast(at: now) == .valid(43, now - 200),
            "pending today independent")
        context["pending_today"] = nil
        daily["today"] = nil
        func model(_ matches: Bool) throws -> Snapshot {
            let experiment: JSON = [
                "available": true, "baseline_matches": matches, "evaluated_at": iso.string(from: now),
                "baseline": ["probability_24h": 20, "probability_48h": 45],
                "adjusted": ["probability_24h": 22, "probability_48h": 49],
            ]
            let body: JSON = [
                "generated_at": iso.string(from: now), "probability_model": experiment,
                "forecast": ["probability_24h": 0, "probability_48h": 111],
            ]
            return try RadarAPI.decode(JSONSerialization.data(withJSONObject: body), now: now)
        }
        let adjusted = try model(true).rolling
        check(
            adjusted?.hours24 == 22 && adjusted?.hours48 == 49 && adjusted?.baseline24 == 20
                && adjusted?.baseline48 == 45, "matched experiment plus baseline")
        check(adjusted?.refreshed == now, "matched model uses evaluation time")
        check(
            value.postsRefreshed == nil && value.rolling?.refreshed == nil && Beijing.refreshLabel(nil) == "上次刷新 —",
            "no invented source timestamps")
        var changed = value
        changed.postsRefreshed = now - 10
        check(
            Reading(snapshot: changed).differs(from: Reading(snapshot: value), at: now),
            "source refresh triggers widget even for identical posts")
        check(Beijing.refreshLabel(start) == "上次刷新 01/01 00:00", "Beijing refresh at midnight")
        let fallback = try model(false).rolling
        check(
            fallback?.hours24 == 0 && fallback?.hours48 == nil && fallback?.experimental == false,
            "ignore detached experiment, zero and invalid values")
        let changes = Reading(snapshot: value).changes(from: now)
        check(changes.contains(start) && changes.contains(now + 400), "scheduled transitions")
        check(value.posts.map(\.id) == ["1", "2"] && value.postsStale, "newest originals, deduplicated")
        check(
            value.posts.first?.excerpt == "摘录"
                && value.posts.first?.url.absoluteString == "https://x.com/thsottiaux/status/1", "translation and link")
        func state() throws -> Forecast { try sample().forecast(at: now) }
        context["pending_tomorrow"] = true
        check(try state() == .pending, "pending hides number")
        context = [
            "latest_signal_at": iso.string(from: now - 5),
            "latest_signal": ["published_at": iso.string(from: now - 10)],
        ]
        check(try state() == .pending, "unassessed signal")
        context = [:]
        daily["stale"] = true
        check(try state() == .expired, "stale daily channel")
        daily["stale"] = false
        entry["probability"] = 0
        check(try state() == .valid(0, now - 200), "explicit zero")
        entry["probability"] = 101
        check(try state() == .missing, "out of bounds")
        entry["probability"] = 54
        entry["window_end"] = iso.string(from: now + 86400)
        check(try state() == .missing, "reject rolling window")
        entry["date"] = "2026-12-31"
        entry["window_end"] = nil
        check(try state() == .missing, "wrong day")
        daily["entries"] = [entry.merging(["date": "2027-01-01"]) { _, new in new }]
        check(try state() == .valid(54, now - 200), "entries fallback")
        daily["entries"] = nil
        entry = [:]
        check(try state() == .missing, "no 24/48h substitution")
        let path = URL(filePath: ".build/test-cache.json")
        try JSONEncoder().encode(value).write(to: path)
        let cached = await RadarStore(path: path).cache()
        check(cached?.forecast(at: start) == .missing && cached?.posts.count == 2, "cache roundtrip and midnight")
        check(Reading(snapshot: nil, failed: true).forecast(at: now) == .unavailable, "offline without cache")
        let clock = now - 7200
        var pending = value
        pending.estimate = nil
        pending.pending = true
        pending.signalChanged = clock - 60
        let urgent = Reading(snapshot: pending)
        check(urgent.reload(after: clock) == clock + 900, "fresh signal requests 15 min")
        check(urgent.reload(after: clock + 3600) == clock + 5400, "quiet signal returns to 30 min")
        check(urgent.reload(after: start - 90) == start + 60, "midnight reload request")
        pending.signalUntil = now + 5
        check(pending.forecast(at: now + 6) == .missing, "pending signal ages out")
        let cacheFolder = URL(filePath: ".build/refresh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cacheFolder) }
        let store = RadarStore(path: cacheFolder.appendingPathComponent("snapshot"))
        func http(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: RadarAPI.endpoint, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        func body(_ date: Date) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "generated_at": iso.string(from: date),
                "tibo": ["handle": "thsottiaux", "items": posts, "stale": true],
            ])
        }
        let codexData = Data(
            #"{"result":{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":75},"secondary":null}}}"#
                .utf8)
        let sample = Quota.codex(codexData, now: now)!
        check(sample.weekly?.label == "25%" && sample.short == nil, "Codex weekly only by duration")
        let alternate = Data(
            #"{"result":{"rateLimitsByLimitId":{"codex":{"primary":{"windowDurationMins":300,"usedPercent":80},"secondary":{"windowDurationMins":10080,"usedPercent":40}}}}}"#
                .utf8)
        let dualQuota = Quota.codex(alternate, now: now)!
        check(dualQuota.weekly?.label == "60%" && dualQuota.short?.label == "20%", "Codex short and weekly independent")
        let groupData = Data(
            #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Claude and GPT models","buckets":[{"window":"5h","remaining_fraction":1},{"window":"weekly","remaining_fraction":0}]},{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.97758},{"window":"5h","remaining_fraction":1}]}]}}}"#
                .utf8)
        let group = Quota.antigravity(groupData, now: now)
        check(
            group["gemini"]?.weekly?.label == "98%" && group["gemini"]?.short?.label == "100%",
            "Gemini independent windows")
        check(
            group["claude"]?.weekly?.label == "0%" && group["claude"]?.short?.label == "100%",
            "Claude GPT shared windows and actual zero")
        check(Quota.codex(Data()) == nil && Quota.antigravity(Data()).isEmpty, "no fabricated usage")
        check(Allowance(101) == nil && Allowance(-1) == nil, "bounds")
        check(
            sample.valid(at: now + 301) == nil && sample.valid(at: now + 299) != nil,
            "unavailable after five minutes without data")
        let expiry = Quota(weekly: Allowance(12, resets: now + 30), short: Allowance(3), checked: now)
        check(
            expiry.valid(at: now + 31)?.weekly == nil && expiry.valid(at: now + 31)?.short?.label == "3%",
            "only expired allowance omitted")
        var meters = QuotaSet(codex: sample, gemini: group["gemini"], claude: group["claude"])
        let key = SymmetricKey(size: .bits256)
        let packet = try QuotaLink.packet(meters, key: key)
        let restored = try QuotaLink.open(packet, key: key)
        check(restored == meters, "local numeric packet round trip")
        check(
            (try? QuotaLink.open(packet, key: SymmetricKey(size: .bits256))) == nil,
            "ignore unrelated loopback responses")
        let future = QuotaSet(codex: expiry, gemini: group["gemini"], claude: group["claude"])
        check(
            future.deadlines == [now + 30] && future.beforeResets(at: now + 30).codex?.weekly == nil,
            "timeline hides expiring week")
        check(future.beforeResets(at: now + 30).codex?.short?.label == "3%", "other window stays visible")
        let later = QuotaSet(
            codex: Quota(weekly: sample.weekly, checked: now + 60), gemini: group["gemini"], claude: group["claude"])
        check(later.displayKey == meters.displayKey, "same values a minute later avoid widget reload")
        check(
            QuotaSet(codex: dualQuota).displayKey != QuotaSet(codex: sample).displayKey,
            "new values request widget reload")
        let cardSource = try String(contentsOfFile: "Sources/Card.swift", encoding: .utf8)
        check(
            !["Text(\"今天", "Text(\"明天", "RefreshRadarIntent", "本机同步", "Text(\"周", "Text(\"5h"].contains(
                where: cardSource.contains), "no calendar forecast or manual control")
        check(
            cardSource.contains("mark(\"Gemini\"") && cardSource.contains("mark(\"Claude\", size: 21, opacity: inner)")
                && cardSource.contains("mark(\"ChatGPT\""), "three template icons and a lighter inner-ring mark")
        check(
            !cardSource.contains("Circle().fill") && !cardSource.contains("GPT + Claude")
                && !cardSource.contains("quotas.gemini?.weekly?.label")
                && !cardSource.contains("quotas.claude?.weekly?.label"), "no dotted key or Antigravity percentage")
        check(cardSource.components(separatedBy: "Divider()").count == 2, "one divider between outlook and posts")
        check(
            !cardSource.contains("Text(\"Antigravity") && !cardSource.contains("Text(\"@thsottiaux"),
            "drop redundant visible headings")
        check(
            cardSource.contains("Link(destination: post.url)")
                && cardSource.contains("Link(destination: PublishedForecast.home)"), "post and outlook links retained")
        check(
            cardSource.contains("Text(quotas.codex?.weekly?.label")
                && cardSource.contains("accessibilityLabel(\"Codex "),
            "ChatGPT symbol keeps Codex percentage and VoiceOver label")
        if CommandLine.arguments.count > 2 {
            meters = try JSONDecoder().decode(
                QuotaSet.self, from: Data(contentsOf: URL(filePath: CommandLine.arguments[2])))
        }
        check(Beijing.relativeDay(start - 1, now: start) == "昨天", "one second across Beijing midnight")
        check(Beijing.relativeDay(start, now: start + 86399) == "今天", "same day near midnight")
        check(Beijing.relativeDay(start - 86401, now: start) == "前天", "two calendar days across New Year")
        check(Beijing.relativeDay(start - 172801, now: start) == "12/29", "three days use month and day")
        check(Beijing.relativeDay(start + 86400, now: start) == "01/02", "future time never mislabeled today")
        check(QuotaMotion.curve.value(at: 0) == 0 && QuotaMotion.curve.value(at: 1) == 1, "animation endpoints")
        let easing = (0...18).map { QuotaMotion.curve.value(at: Double($0) / 18) }
        check(easing == easing.sorted() && easing[9] > 0.5, "smooth deceleration without overshoot")
        // Exercise the rendered paths at both ring sizes, including animation frames.
        for size in [89.5, 73.5] {
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            for (origin, span, center) in [(-152.0, 124.0, -90.0), (-9.0, 198.0, 90.0)] {
                var arc = QuotaArc(start: origin, span: span, fraction: 0)
                check(arc.path(in: rect).isEmpty, "empty quota has no filled arc")
                for value in easing.dropFirst() {
                    arc.animatableData = value
                    let path = arc.path(in: rect)
                    let radians = (center + span * value / 2) * Double.pi / 180
                    var first: CGPoint?
                    path.forEach { if case .move(let point) = $0 { first = point } }
                    let end = path.currentPoint!
                    let radius = size / 2
                    check(
                        abs(first!.x + end.x - size) < 0.001 && abs(first!.y - end.y) < 0.001
                            && abs(end.x - radius * (1 + cos(radians))) < 0.001
                            && abs(end.y - radius * (1 + sin(radians))) < 0.001,
                        "split arc stays centered and proportional, \(span)° at \(value)")
                }
            }
            let half = QuotaArc(start: -90, span: 360, fraction: 0.5).path(in: rect)
            check(
                abs(half.boundingRect.minX - size / 2) < 0.001 && abs(half.boundingRect.maxX - size) < 0.001,
                "weekly-only ring still starts at twelve")
        }
        let fallbackDates = Provider.entryDates(from: now, deadlines: [start, start, now - 10])
        check(
            fallbackDates.map { Beijing.relativeDay(now, now: $0) } == ["今天", "昨天", "前天", "12/31"],
            "offline sequence includes three local midnights without duplicates")
        let blank = FooterTimes(reading: Reading(snapshot: nil), quotas: QuotaSet(), now: now)
        check(blank.lastRefresh == "—" && blank.prediction == "—", "missing times are not invented")
        let prior = FooterTimes(reading: Reading(snapshot: nil), quotas: QuotaSet(codex: sample), now: start)
        check(prior.lastRefresh == "昨天 23:30", "midnight adds previous date, no fake reload")
        let timed = try model(true)
        var direct = later
        let upstream = PublishedForecast(hours24: 50, hours48: 75, updated: now - 90, expires: now + 120, received: now)
        direct.forecast = upstream
        let stamps = FooterTimes(reading: Reading(snapshot: timed), quotas: direct, now: now + 90)
        check(
            stamps.lastRefresh == "今天 23:31" && stamps.prediction == "今天 23:28",
            "direct publication time independent from old model and latest query")
        let atMidnight = FooterTimes(reading: Reading(snapshot: timed, failed: true), quotas: direct, now: start)
        check(
            atMidnight.prediction == "昨天 23:28" && atMidnight.lastRefresh == "昨天 23:31",
            "failure retains dated observations")
        check(
            FooterTimes(reading: Reading(snapshot: timed), quotas: later, now: now).prediction == "—",
            "never display legacy overview as direct forecast")
        func response(_ code: Int = 200, _ fields: [String: String] = [:], feed: Bool = false) -> HTTPURLResponse {
            HTTPURLResponse(
                url: feed ? PublishedFeed.endpoint : PublishedForecast.endpoint, statusCode: code, httpVersion: nil,
                headerFields: fields)!
        }
        let freshBody = Data(
            #"{"updated_at":"2026-12-31T15:28:30.000Z","probabilities":{"rounded_24h":50,"rounded_48h":75,"model_24h":11,"model_48h":21,"signal_percent":93},"reset_outlook":{"rounded_24h":46,"rounded_48h":71}}"#
                .utf8)
        let headers = response(
            200, ["x-published-expires-at": "2026-12-31T15:32:00.000Z", "Cache-Control": "public, max-age=60"])
        let parsed = try PublishedForecast.parse(freshBody, http: headers, at: now)
        check(parsed == upstream, "only top-level signal-adjusted odds and publication timestamp")
        check(
            !parsed.rolling(at: now + 119).stale && parsed.rolling(at: now + 120).stale,
            "server expiry switches to dimmed panel")
        check(
            direct.deadlines.contains(now + 120) && direct.beforeResets(at: now + 120).forecast == upstream,
            "precomputed expiry entry keeps original odds")
        check(
            (try? PublishedForecast.parse(freshBody, http: response(), at: now)) == nil,
            "missing upstream deadline cannot extend freshness")
        let malformed = Data(
            String(decoding: freshBody, as: UTF8.self).replacingOccurrences(of: ":75", with: ":120").utf8)
        check(
            (try? PublishedForecast.parse(malformed, http: headers, at: now)) == nil,
            "reject malformed upstream percentages")
        var poll = ForecastPoll()
        check(poll.reserve(at: now) && !poll.reserve(at: now + 59.999), "both endpoints share a minute gate")
        poll.complete(data: freshBody, http: headers, at: now)
        let gate = try JSONDecoder().decode(ForecastPoll.self, from: JSONEncoder().encode(poll))
        check(gate.next > now + 60 && gate.latest == upstream, "reservation and publication survive restart")
        check(
            poll.reserve(at: now + 61) && poll.shouldFetchFeed(at: now + 61),
            "initial next slot reserved for Chinese feed")
        poll.lastFeedAttempt = now + 61
        poll.complete(data: nil, http: response(429, ["Retry-After": "180"], feed: true), at: now + 61, isFeed: true)
        check(!poll.reserve(at: now + 240) && poll.reserve(at: now + 241), "feed Retry-After also blocks forecast")
        poll.complete(data: nil, http: nil, at: now + 241)
        check(
            poll.latest == upstream && poll.latest!.rolling(at: now + 241).stale,
            "offline preserves published odds and time")
        let newBody = Data(
            String(decoding: freshBody, as: UTF8.self).replacingOccurrences(of: "15:28:30", with: "15:35:00").utf8)
        poll.complete(
            data: newBody, http: response(200, ["X-Published-Expires-At": "2026-12-31T15:38:00Z"]), at: now + 302)
        let recoveredF = poll.latest!
        check(
            recoveredF.updated == now + 300 && !recoveredF.rolling(at: now + 302).stale && poll.failures == 0,
            "new edition restores normal style even when odds unchanged")
        poll.complete(data: freshBody, http: headers, at: now + 370)
        check(poll.latest == recoveredF, "delayed upstream response cannot roll back forecast")
        _ = await store.mergeForecast(recoveredF)
        let older = await store.mergeForecast(upstream)
        let disconnected = await RadarStore(path: cacheFolder.appendingPathComponent("snapshot")).mergeForecast(nil)
        check(
            older == recoveredF && disconnected == recoveredF,
            "extension fallback rejects regression and survives host exit")
        var dry = ForecastPoll()
        var slots = [Int]()
        for tick in 0..<12 {
            let current = now + Double(tick) * 61
            guard dry.reserve(at: current) else { fatalError("missed scheduled poll") }
            if dry.shouldFetchFeed(at: current) {
                slots.append(tick)
                dry.lastFeedAttempt = current
            } else {
                dry.latest = PublishedForecast(
                    hours24: 50, hours48: 75, updated: current - 5, expires: current + 170, received: current)
            }
        }
        check(slots == [1, 6, 11], "healthy poll schedule splits forecast and feed with no double calls")
        var limitedPoll = ForecastPoll()
        limitedPoll.complete(data: nil, http: response(429, ["Retry-After": "Thu, 31 Dec 2026 15:50:00 GMT"]), at: now)
        check(limitedPoll.next == now + 1200, "Retry-After as HTTP date")
        let noLegacy = try String(contentsOfFile: "Sources/Widget.swift", encoding: .utf8)
        check(!noLegacy.contains("store.refresh") && !noLegacy.contains("URLSession"), "no external polling by widget")
        let zhData = Data(
            #"{"profile":{"handle":"thsottiaux"},"locale":"zh","translation_status":"pending","fetched_at":"2026-12-31T15:30:00Z","stale":false,"tweets":[{"id":"4","at":"2026-12-31T15:29:30Z","is_reply":true,"localized_text":"回复","translation_status":"translated","url":"https://x.com/thsottiaux/status/4"},{"id":"3","at":"2026-12-31T15:29:00Z","is_reply":false,"localized_text":"待翻译","translation_status":"pending","url":"https://x.com/thsottiaux/status/3"},{"id":"2","at":"2026-12-31T15:28:00Z","is_reply":false,"localized_text":"中文原帖 https://t.co/123","translation_status":"translated","url":"https://x.com/thsottiaux/status/2"},{"id":"2","at":"2026-12-31T15:28:00Z","is_reply":false,"localized_text":"中文原帖","translation_status":"translated","url":"https://x.com/thsottiaux/status/2"},{"id":"1","at":"2026-12-31T15:27:00Z","is_reply":false,"localized_text":"另一条","translation_status":"translated","url":"https://x.com/thsottiaux/status/1"}]}"#
                .utf8)
        let zh = try PublishedFeed.parse(zhData, http: response(feed: true), at: now, previous: nil)
        check(
            zh.posts.map(\.id) == ["2", "1"] && zh.posts.first?.excerpt == "中文原帖",
            "translated originals only, de-duplicate, ignore global pending")
        check(
            PublishedFeed.excerpt(String(repeating: "介绍。", count: 25) + "明天会重置。再见。") == "明天会重置。再见。",
            "complete reset sentence in long post")
        direct.feed = zh
        let combined = try QuotaLink.open(QuotaLink.packet(direct, key: key), key: key).valid(at: now + 600)
        check(
            combined.forecast == upstream && combined.feed == zh && combined.codex == nil,
            "public payload independent of quota validity")
        _ = await store.mergeFeed(zh)
        let retained = await store.mergeFeed(nil)
        check(retained?.posts == zh.posts, "offline Chinese excerpts from same source")
        let a = await store.refresh(at: now) { (try body(now), http(200, ["Cache-Control": "public, max-age=30"])) }
        await store.prepareManualRefresh(at: now + 29)
        let b = await store.refresh(at: now + 29) { fatalError("double fetch") }
        check(a.snapshot?.fetched == now && b.snapshot?.fetched == now, "30s cache hit")
        let c = await store.refresh(at: now + 31) { (try body(now + 31), http(200)) }
        check(c.snapshot?.fetched == now + 31, "manual refresh after TTL")
        let d = await store.refresh(at: now + 70) { throw URLError(.notConnectedToInternet) }
        check(d.failed && d.snapshot?.posts.count == 2 && d.retry == now + 1870, "offline keeps previous cache")
        let e = await RadarStore(path: cacheFolder.appendingPathComponent("snapshot")).refresh(at: now + 90) {
            fatalError("retry too early")
        }
        check(e.failed && e.retry == d.retry, "backoff survives process restart")
        await store.prepareManualRefresh(at: now + 99)
        let early = await store.refresh(at: now + 99) { fatalError("tap retried too early") }
        check(early.failed && early.retry == d.retry, "tap respects retry cooldown")
        await store.prepareManualRefresh(at: now + 101)
        let recovered = await RadarStore(path: cacheFolder.appendingPathComponent("snapshot")).refresh(at: now + 101) {
            (try body(now + 101), http(200))
        }
        check(
            recovered.snapshot?.fetched == now + 101 && !recovered.failed,
            "widget tap retries after offline across processes")
        let f = await store.refresh(at: now + 1870) { (Data(), http(429, ["Retry-After": "7200"])) }
        check(f.failed && f.retry == now + 9070, "429 Retry-After")
        await store.prepareManualRefresh(at: now + 5000)
        let limited = await store.refresh(at: now + 5000) { fatalError("ignored server delay") }
        check(limited.retry == f.retry, "tap honors Retry-After")
        let g = await store.refresh(at: now + 9071) { (try body(now + 9071), http(200)) }
        check(!g.failed && g.snapshot?.target == "2027-01-02", "recovered after midnight")
        let h = await store.refresh(at: now + 9171) { (try body(now), http(200)) }
        check(h.failed && h.snapshot?.generated == g.snapshot?.generated, "reject older server data")
        let config = RadarStore.networkConfiguration()
        check(
            config.timeoutIntervalForRequest == 24 && config.timeoutIntervalForResource == 90,
            "separate idle and total download timeouts")
        check(config.httpCookieStorage == nil && config.urlCredentialStorage == nil, "no cookies or credentials")
        let slowPath = cacheFolder.appendingPathComponent("slow")
        let slow = RadarStore(path: slowPath)
        let legacy = RadarStore.Limits(until: now + 3600, failures: 2, manualRetry: now + 30)
        try JSONEncoder().encode(legacy).write(to: slowPath.appendingPathExtension("limits"))
        let blocked = await slow.refresh(at: now + 15) { fatalError("ignored previous retry deadline") }
        check(blocked.failed && blocked.retry == now + 3600, "old retry deadline observed")
        let migrated = await slow.refresh(at: now + 31) { (try body(now + 31), http(200)) }
        check(
            !migrated.failed && migrated.snapshot?.fetched == now + 31, "upgrade recovers from earlier one-hour backoff"
        )
        let timeout1 = await slow.refresh(at: now + 70) { throw URLError(.timedOut) }
        check(
            timeout1.failed && timeout1.timedOut && timeout1.retry == now + 370
                && timeout1.snapshot?.fetched == now + 31, "timeout keeps last good data and requests 5 min retry")
        let persisted = await RadarStore(path: slowPath).refresh(at: now + 120) { fatalError("early automatic retry") }
        check(persisted.timedOut && persisted.retry == timeout1.retry, "timeout reason and backoff survive restart")
        let timeout2 = await slow.refresh(at: now + 370) { throw URLError(.timedOut) }
        check(timeout2.timedOut && timeout2.retry == now + 1270, "second timeout requests 15 min retry")
        await slow.prepareManualRefresh(at: now + 401)
        let resumed = await slow.refresh(at: now + 401) { (try body(now + 401), http(200)) }
        check(
            !resumed.failed && !resumed.timedOut && resumed.snapshot?.fetched == now + 401, "tap resumes after timeout")
        let foreground = RadarStore(path: cacheFolder.appendingPathComponent("foreground"))
        let failed = await foreground.refresh(at: now, foreground: true) { throw URLError(.timedOut) }
        check(failed.retry == now + 60, "foreground timeout retries in one minute")
        let again = await foreground.refresh(at: now + 60, foreground: true) { (try body(now + 60), http(200)) }
        check(!again.failed && again.snapshot?.posts.first?.id == "5", "foreground retry succeeds")
        let store2 = RadarStore(path: cacheFolder.appendingPathComponent("rollover"))
        _ = await store2.refresh(at: start - 10) { (try body(start - 10), http(200)) }
        let crossing = await store2.refresh(at: start + 1) { (try body(start + 1), http(200)) }
        check(crossing.snapshot?.target == "2027-01-02", "midnight bypasses previous day response cache")
        // Render offline by default. Explicit paths allow private compatibility checks.
        do {
            let time: Date
            let live: Snapshot
            if CommandLine.arguments.count > 1 {
                let data = try Data(contentsOf: URL(filePath: CommandLine.arguments[1]))
                let json = try JSONSerialization.jsonObject(with: data) as! JSON
                time = iso.date(from: json["generated_at"] as! String)!
                live = try RadarAPI.decode(data, now: time)
                check(live.target == Beijing.day(Beijing.next(time)), "overview target")
            } else {
                time = SampleData.date
                meters = SampleData.quotas(at: time)
                live = meters.feed!.snapshot
            }
            let _ = NSApplication.shared
            for (key, scheme) in [("Light", ColorScheme.light), ("Dark", .dark)] {
                let card = RadarCard(
                    reading: Reading(snapshot: meters.feed?.snapshot ?? live), quotas: meters, now: time
                )
                .frame(width: 344, height: 344).background(Color.radarSurface).clipShape(
                    RoundedRectangle(cornerRadius: 27.88)
                )
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: card)
                renderer.scale = 2
                let image = renderer.cgImage!
                let bitmap = NSBitmapImageRep(cgImage: image)
                let background = bitmap.colorAt(x: 344, y: 10)!.usingColorSpace(.sRGB)!.redComponent
                check(scheme == .light ? background > 0.98 : background < 0.16, key + " background")
                var neutral = true
                var primaryPixels = 0
                for y in stride(from: 16, to: 672, by: 4) {
                    for x in stride(from: 16, to: 672, by: 4) {
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.99 else {
                            continue
                        }
                        if abs(c.redComponent - c.greenComponent) > 0.025
                            || abs(c.blueComponent - c.greenComponent) > 0.025
                        {
                            neutral = false
                        }
                        if abs(c.redComponent - background) > 0.65 { primaryPixels += 1 }
                    }
                }
                check(neutral && primaryPixels > 100, key + " monochrome and readable foreground")
                check(image.width == 688 && image.height == 688, key + " 344pt widget")
                // Verify actual rendered content in each mark's bounds. A missing
                // asset or an SVG truncated by CoreSVG must not pass silently.
                func ink(_ xs: Range<Int>, _ ys: Range<Int>) -> Int {
                    var count = 0
                    for x in xs {
                        for y in ys {
                            guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            if abs(pixel.redComponent - background) > 0.26 { count += 1 }
                        }
                    }
                    return count
                }
                check(ink(85..<129, 114..<158) > 250, key + " Gemini star")
                check(ink(139..<183, 114..<158) > 280, key + " Claude sunburst")
                check(ink(334..<382, 86..<135) > 490, key + " ChatGPT mark for Codex quota")
                // Compare rendered text rows, not just the configured line limit.
                func postRows(_ count: Int) -> [ClosedRange<Int>] {
                    var sample = live
                    sample.posts = ["11", "12"].map {
                        Post(id: $0, date: time, excerpt: String(repeating: "测", count: count))
                    }
                    let fixed = RadarCard(reading: Reading(snapshot: sample), quotas: meters, now: time)
                        .frame(width: 344, height: 344).background(Color.radarSurface)
                        .environment(\.colorScheme, scheme)
                    let r = ImageRenderer(content: fixed)
                    r.scale = 2
                    let pixels = NSBitmapImageRep(cgImage: r.cgImage!)
                    var rows = [ClosedRange<Int>]()
                    for y in 340..<668 {
                        guard
                            (132..<646).contains(where: { x in
                                guard let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                                return abs(c.redComponent - background) > 0.2
                            })
                        else { continue }
                        if let last = rows.last, y - last.upperBound <= 4 {
                            rows[rows.count - 1] = last.lowerBound...y
                        } else {
                            rows.append(y...y)
                        }
                    }
                    return rows
                }
                let brief = postRows(3)
                let long = postRows(160)
                check(brief.count == 3 && long.count == 7, key + " two posts, up to three lines each, plus footer")
                check(
                    brief[0] == long[0] && brief[1] == long[3] && brief.last == long.last,
                    key + " fixed post size and stable second row and footer")
                let bytes = bitmap.representation(using: .png, properties: [:])!
                try bytes.write(to: URL(filePath: "Previews/\(key).png"))
            }
        }
        print(count, "checks passed")
    }
}
