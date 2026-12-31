import Foundation

enum Beijing {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    static func next(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!
    }
    static func format(_ date: Date, _ pattern: String = "MM/dd HH:mm") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
    static func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    static func relativeDay(_ date: Date, now: Date) -> String {
        let delta = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day
        switch delta {
        case 0: return "今天"
        case 1: return "昨天"
        case 2: return "前天"
        default: return format(date, "MM/dd")
        }
    }
    static func refreshLabel(_ date: Date?) -> String {
        "上次刷新 " + (date.map { format($0) } ?? "—")
    }
}

enum Forecast: Equatable {
    case valid(Double, Date)
    case pending, expired, missing, unavailable, loading
    var title: String {
        switch self {
        case .valid(let value, _): return "\(value.formatted(.number.precision(.fractionLength(0...2))))%"
        case .pending: return "待评估"
        case .expired: return "已过期"
        case .missing: return "暂无预测"
        case .unavailable: return "暂不可用"
        case .loading: return "正在获取"
        }
    }
}

struct Rolling: Codable, Equatable {
    var hours24, hours48: Double?
    var baseline24, baseline48: Double?
    var experimental: Bool
    var refreshed: Date?
    var updated: Date?
    var stale: Bool

    static func label(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + "%"
    }
}

struct Post: Codable, Identifiable, Equatable {
    let id: String
    let date: Date
    let excerpt: String
    var url: URL { URL(string: "https://x.com/thsottiaux/status/" + id)! }
}

// Only cache the two relevant calendar days, rolling values and post excerpts.
struct Snapshot: Codable {
    var fetched: Date
    var dataFormat: Int?
    var generated: Date
    var target: String
    var estimate: Estimate?
    var pending: Bool
    var expired: Bool
    var signalUntil: Date?
    var signalChanged: Date?
    var posts: [Post]
    var postsStale: Bool
    var postsRefreshed: Date?
    var today: Day?
    var rolling: Rolling?
    struct Day: Codable {
        var date: String
        var estimate: Estimate?
        var pending = false
        var expired = false
        func status(now: Date, signalUntil: Date?) -> Forecast {
            if expired || (estimate.map { now >= $0.expires } ?? false) { return .expired }
            if pending {
                if estimate == nil, let end = signalUntil, now >= end { return .missing }
                return .pending
            }
            guard let item = estimate else { return .missing }
            return .valid(item.value, item.evaluated)
        }
    }
    struct Estimate: Codable {
        var value: Double
        var evaluated: Date
        var expires: Date
    }

    func forecast(at now: Date) -> Forecast {
        guard target == Beijing.day(Beijing.next(now)) else { return .missing }
        return Day(date: target, estimate: estimate, pending: pending, expired: expired)
            .status(now: now, signalUntil: signalUntil)
    }
    func todayForecast(at now: Date) -> Forecast {
        guard let today, today.date == Beijing.day(now) else { return .missing }
        return today.status(now: now, signalUntil: signalUntil)
    }
}

struct Reading {
    var snapshot: Snapshot?
    var failed = false
    var retry: Date?
    var timedOut = false
    func reload(after now: Date) -> Date {
        if failed { return retry ?? now + 1800 }
        // A new signal may arrive shortly before its evaluation. Don't accelerate indefinitely.
        let recent = snapshot?.signalChanged.map { $0 <= now && now.timeIntervalSince($0) < 3600 } ?? false
        let interval = forecast(at: now) == .pending && recent ? 900.0 : 1800.0
        return min(now + interval, Beijing.next(now) + 60)
    }
    func differs(from other: Reading, at now: Date) -> Bool {
        forecast(at: now) != other.forecast(at: now) || snapshot?.target != other.snapshot?.target
            || snapshot?.todayForecast(at: now) != other.snapshot?.todayForecast(at: now)
            || snapshot?.rolling != other.snapshot?.rolling
            || snapshot?.postsRefreshed != other.snapshot?.postsRefreshed
            || snapshot?.posts.map { $0.id + $0.excerpt } != other.snapshot?.posts.map { $0.id + $0.excerpt }
    }
    func forecast(at now: Date) -> Forecast {
        snapshot?.forecast(at: now) ?? (failed ? .unavailable : .loading)
    }
    func changes(from now: Date) -> [Date] {
        let midnight = Beijing.next(now)
        let events = [
            midnight, Beijing.next(midnight), snapshot?.estimate?.expires, snapshot?.signalUntil,
            snapshot?.today?.estimate?.expires,
        ]
        return [now] + Set(events.compactMap { $0 }.filter { $0 > now }).sorted()
    }
}

enum RadarAPI {
    static let home = URL(string: "https://www.codexreset-news.com/")!
    static let endpoint = home.appendingPathComponent("api/v1/overview")
    enum Failure: Error { case invalid }
    private struct Response: Decodable {
        var generated_at: String
        var forecast: Pair?
        var probability_model: Model?
        var channels: Channels?
        var daily_forecast: Daily?
        var tibo: Feed?
    }
    private struct Pair: Decodable {
        var updated_at: String?
        var probability_24h, probability_48h: Double?
        var stale: Bool?
    }
    private struct Model: Decodable {
        var baseline, adjusted: Pair?
        var available, baseline_matches, stale, evaluation_stale: Bool?
        var evaluated_at: String?
    }
    private struct Channels: Decodable {
        struct Channel: Decodable {
            var data: Pair?
            var stale, available: Bool?
            var fetched_at: String?
        }
        var forecast: Channel?
    }
    private struct Daily: Decodable {
        var timezone, probability_basis, today_date, tomorrow_date: String?
        var available, stale: Bool?
        var entries: [Entry]?
        var tomorrow, today: Entry?
        var stale_after_seconds: Double?
        var signal_context: Context?
    }
    private struct Entry: Decodable {
        var date, evaluated_at, window_start, window_end: String?
        var probability: Double?
        var stale: Bool?
    }
    private struct Context: Decodable {
        var today_date, reason_today, tomorrow_date, reason_tomorrow, latest_signal_at: String?
        var pending_today, pending_tomorrow: Bool?
        struct Signal: Decodable { var published_at: String? }
        var latest_signal: Signal?
    }
    private struct Feed: Decodable {
        var handle, fetched_at: String?
        var available, stale, partial_stale: Bool?
        var items: [Item]?
    }
    private struct Item: Decodable {
        var id, text, published_at, url: String?
        var is_reply, stale: Bool?
        struct Translation: Decodable {
            let zh: String?
            init(from decoder: Decoder) throws {
                // The API emits [] when a post has no translations.
                zh = (try? decoder.singleValueContainer().decode([String: String].self))?["zh-CN"]
            }
        }
        var translations: Translation?
    }

    static func decode(_ data: Data, now: Date, previous: Snapshot? = nil) throws -> Snapshot {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let iso = ISO8601DateFormatter()
        let millis = ISO8601DateFormatter()
        millis.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func parse(_ string: String?) -> Date? {
            guard let s = string else { return nil }
            return iso.date(from: s) ?? millis.date(from: s)
        }
        guard let generated = parse(response.generated_at), generated <= now + 300,
            response.tibo != nil || response.daily_forecast != nil || response.forecast != nil
                || response.probability_model != nil
        else { throw Failure.invalid }
        let start = Beijing.next(now)
        let target = Beijing.day(start)
        var result = Snapshot(
            fetched: now, dataFormat: 2, generated: generated, target: target, pending: false, expired: false,
            posts: previous?.posts ?? [], postsStale: true, postsRefreshed: previous?.postsRefreshed)
        if let feed = response.tibo, feed.handle == "thsottiaux", let items = feed.items {
            var seen = Set<String>()
            var selected: [Post] = []
            var stale = feed.stale == true || feed.partial_stale == true || feed.available == false
            let sorted = items.filter { $0.is_reply == false }.sorted {
                ($0.published_at ?? "") > ($1.published_at ?? "")
            }
            for item in sorted {
                guard let id = item.id, (1...24).contains(id.count), id.utf8.allSatisfy({ (48...57).contains($0) }),
                    let date = parse(item.published_at), date <= now,
                    let url = item.url.flatMap(URL.init(string:)), url.scheme == "https",
                    ["x.com", "twitter.com"].contains(url.host?.lowercased() ?? ""),
                    url.path.lowercased() == "/thsottiaux/status/" + id
                else { continue }
                let zh = item.translations?.zh?.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = (zh?.isEmpty == false ? zh : item.text) ?? ""
                let excerpt = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                guard !excerpt.isEmpty, seen.insert(id).inserted else { continue }
                stale = stale || item.stale == true
                selected.append(Post(id: id, date: date, excerpt: String(excerpt.prefix(200))))
                if selected.count == 2 { break }
            }
            if !selected.isEmpty || !stale {
                result.posts = selected
                result.postsRefreshed = parse(feed.fetched_at)
                result.postsStale = stale
            }
        }
        // Follow the site's probabilityOutlook selection. A detached experiment may be weeks old.
        func percent(_ n: Double?) -> Double? {
            guard let n, (0...100).contains(n) else { return nil }
            return n
        }
        let model = response.probability_model
        let useModel =
            model?.available == true && model?.baseline_matches != false
            && percent(model?.adjusted?.probability_24h) != nil && percent(model?.adjusted?.probability_48h) != nil
        let source = response.channels?.forecast
        let pair = useModel ? model?.adjusted : (source?.data ?? response.forecast)
        let stale =
            useModel
            ? (model?.stale == true || model?.evaluation_stale == true)
            : (source?.stale == true || source?.available == false || pair?.stale == true)
        if let pair {
            result.rolling = Rolling(
                hours24: percent(pair.probability_24h), hours48: percent(pair.probability_48h),
                baseline24: useModel ? percent(model?.baseline?.probability_24h) : nil,
                baseline48: useModel ? percent(model?.baseline?.probability_48h) : nil,
                experimental: useModel, refreshed: parse(useModel ? model?.evaluated_at : source?.fetched_at),
                updated: parse(useModel ? model?.evaluated_at : pair.updated_at), stale: stale)
        }
        guard let daily = response.daily_forecast, daily.timezone == "Asia/Shanghai",
            daily.probability_basis == "independent_calendar_day"
        else { return result }
        let context = daily.signal_context
        result.signalChanged = parse(context?.latest_signal_at)
        if let signal = parse(context?.latest_signal?.published_at), signal <= now, signal + 172800 > now {
            result.signalUntil = signal + 172800
        }
        let candidates = (daily.entries ?? []) + [daily.today, daily.tomorrow].compactMap { $0 }
        func day(_ date: Date, tomorrow: Bool) -> Snapshot.Day {
            let key = Beijing.day(date)
            var outcome = Snapshot.Day(date: key)
            let reported =
                tomorrow ? context?.tomorrow_date ?? daily.tomorrow_date : context?.today_date ?? daily.today_date
            let reason = reported == key ? (tomorrow ? context?.reason_tomorrow : context?.reason_today) : nil
            let pending = tomorrow ? context?.pending_tomorrow : context?.pending_today
            outcome.pending =
                reported == key
                && (pending == true || reason == "new_signal"
                    || (reason == "missing_forecast" && result.signalUntil != nil))
            outcome.expired = reason == "expired"
            guard
                let entry = candidates.filter({ $0.date == key }).max(by: {
                    (parse($0.evaluated_at) ?? .distantPast) < (parse($1.evaluated_at) ?? .distantPast)
                })
            else { return outcome }
            guard let evaluated = parse(entry.evaluated_at), evaluated <= now + 60 else {
                outcome.expired = true
                return outcome
            }
            let expires = evaluated + (daily.stale_after_seconds ?? 21600)
            outcome.expired = outcome.expired || entry.stale == true || daily.stale == true || now >= expires
            if result.signalUntil != nil, let changed = result.signalChanged, changed > evaluated {
                outcome.pending = true
            }
            if let raw = entry.window_start {
                guard let begin = parse(raw), tomorrow ? begin == date : (begin >= date && begin <= now + 60)
                else { return outcome }
            }
            guard daily.available != false, reason == nil || reason == "current",
                entry.window_end == nil || parse(entry.window_end) == Beijing.next(date),
                let value = percent(entry.probability)
            else { return outcome }
            outcome.estimate = .init(value: value, evaluated: evaluated, expires: expires)
            return outcome
        }
        result.today = day(Beijing.calendar.startOfDay(for: now), tomorrow: false)
        let tomorrow = day(start, tomorrow: true)
        result.pending = tomorrow.pending
        result.expired = tomorrow.expired
        result.estimate = tomorrow.estimate
        return result
    }
}

actor RadarStore {
    static let shared = RadarStore()
    let path: URL
    private var active: Task<Reading, Never>?
    init(path: URL = URL.cachesDirectory.appendingPathComponent("ResetRadar-v1.json")) { self.path = path }
    func cache() -> Snapshot? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }
    struct Limits: Codable {
        var until: Date
        var failures: Int
        var manualRetry: Date?
        var timedOut: Bool?
    }
    private var limitsPath: URL { path.appendingPathExtension("limits") }
    private func loadLimits() -> Limits? {
        (try? Data(contentsOf: limitsPath)).flatMap { try? JSONDecoder().decode(Limits.self, from: $0) }
    }
    // WidgetKit reloads the timeline after the intent returns. Allow that fetch
    // to retry a transient failure, preserving the origin's cache and rate limits.
    func prepareManualRefresh(at now: Date = Date()) {
        guard var limits = loadLimits(), limits.failures > 0, limits.until > now,
            let allowed = limits.manualRetry, allowed <= now
        else { return }
        limits.until = now
        save(limits)
    }

    private func save(_ limits: Limits) {
        try? FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(limits).write(to: limitsPath, options: .atomic)
    }

    typealias Fetch = () async throws -> (Data, HTTPURLResponse)
    static func networkConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        // The compressed overview is ~560 KB. A slow, progressing transfer
        // should not time out just because it takes more than 22 seconds.
        config.timeoutIntervalForRequest = 24
        config.timeoutIntervalForResource = 90
        return config
    }

    static func download() async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: RadarAPI.endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: networkConfiguration())
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RadarAPI.Failure.invalid }
        return (data, http)
    }

    func refresh(at clock: Date? = nil, foreground: Bool = false, fetch: @escaping Fetch = RadarStore.download) async
        -> Reading
    {
        if let active { return await active.value }
        let old = cache()
        let now = clock ?? Date()
        let limits = loadLimits()
        if let limits, limits.until > now {
            if limits.failures > 0 {
                // A pre-v11 failure has no timeout marker. Retry once after
                // its stored manual retry deadline, including any Retry-After.
                let legacyRetry = limits.timedOut == nil && (limits.manualRetry ?? limits.until) <= now
                if !legacyRetry {
                    return Reading(snapshot: old, failed: true, retry: limits.until, timedOut: limits.timedOut == true)
                }
            } else if let old, old.target == Beijing.day(Beijing.next(now)) {
                return Reading(snapshot: old)
            }
        }
        let task = Task { [path] in
            var serverDelay = 0.0
            do {
                let (data, http) = try await fetch()
                let received = clock ?? Date()
                if let retry = http.value(forHTTPHeaderField: "Retry-After") {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX")
                    f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
                    serverDelay = Double(retry) ?? f.date(from: retry)?.timeIntervalSince(received) ?? 0
                }
                if http.statusCode == 429 && serverDelay <= 0 { serverDelay = 1800 }
                guard http.statusCode == 200 else { throw RadarAPI.Failure.invalid }
                let fresh = try RadarAPI.decode(data, now: received, previous: old)
                if let old, fresh.generated < old.generated { throw RadarAPI.Failure.invalid }
                let cache = http.value(forHTTPHeaderField: "Cache-Control") ?? ""
                let maxAge =
                    cache.components(separatedBy: ",").compactMap { part -> Double? in
                        let field = part.trimmingCharacters(in: .whitespaces).lowercased()
                        return field.hasPrefix("max-age=") ? Double(field.dropFirst(8)) : nil
                    }.first ?? 30
                save(Limits(until: received + max(30, maxAge), failures: 0))
                try? JSONEncoder().encode(fresh).write(to: path, options: .atomic)
                return Reading(snapshot: fresh)
            } catch {
                let timeout = (error as? URLError)?.code == .timedOut
                let previousFailures = limits?.timedOut == timeout ? (limits?.failures ?? 0) : 0
                let failures = min(4, previousFailures + 1)
                let background = timeout ? [300.0, 900, 1800, 3600] : [1800.0, 3600, 7200, 14400]
                let intervals = foreground ? [60.0, 120, 300, 600] : background
                let delay = intervals[failures - 1]
                let failedAt = clock ?? Date()
                let retry = failedAt + max(delay, serverDelay)
                let manualRetry = timeout ? max(now + 30, failedAt) : failedAt + max(30, serverDelay)
                save(Limits(until: retry, failures: failures, manualRetry: manualRetry, timedOut: timeout))
                return Reading(snapshot: old, failed: true, retry: retry, timedOut: timeout)
            }
        }
        active = task
        let value = await task.value
        active = nil
        return value
    }
}

// Separate type and files: an overview snapshot can never replace an upstream publication.
struct PublishedForecast: Codable, Equatable {
    static let home = URL(string: "https://codex-reset.com/")!
    static let endpoint = home.appendingPathComponent("api/forecast")
    let hours24: Double
    let hours48: Double
    let updated: Date
    let expires: Date
    let received: Date
    var source = "https://codex-reset.com/"

    private struct Payload: Decodable {
        let updated_at: String
        let probabilities: Probabilities
        struct Probabilities: Decodable {
            let rounded_24h, rounded_48h: Double
        }
    }

    static func parse(_ data: Data, http: HTTPURLResponse, at now: Date) throws -> Self {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let p = payload.probabilities
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func time(_ s: String) -> Date? { precise.date(from: s) ?? ISO8601DateFormatter().date(from: s) }
        guard http.statusCode == 200, http.url == endpoint,
            (0...100).contains(p.rounded_24h), (p.rounded_24h...100).contains(p.rounded_48h),
            let updated = time(payload.updated_at), updated <= now + 60,
            let deadline = http.value(forHTTPHeaderField: "X-Published-Expires-At"),
            let expires = time(deadline), expires > updated
        else { throw RadarAPI.Failure.invalid }
        return Self(hours24: p.rounded_24h, hours48: p.rounded_48h, updated: updated, expires: expires, received: now)
    }

    func rolling(at date: Date) -> Rolling {
        Rolling(
            hours24: hours24, hours48: hours48, experimental: false, refreshed: received,
            updated: updated, stale: date >= expires)
    }

    // Accept a newer issuance or a renewed deadline for the exact same version.
    func supersedes(_ old: Self?) -> Bool {
        guard source == Self.home.absoluteString else { return false }
        guard let old else { return true }
        if updated != old.updated { return updated > old.updated && !(expires <= received && old.expires > received) }
        return hours24 == old.hours24 && hours48 == old.hours48 && expires > old.expires
    }
}

struct PublishedFeed: Codable, Equatable {
    static let endpoint = URL(string: "https://codex-reset.com/api/feed?locale=zh")!
    let fetched: Date
    let received: Date
    let posts: [Post]
    var source = "https://codex-reset.com/"

    private struct Payload: Decodable {
        struct Profile: Decodable { let handle: String }
        struct Tweet: Decodable {
            let id, url, at, localized_text, translation_status: String?
            let is_reply: Bool?
        }
        let profile: Profile
        let locale, fetched_at: String
        let stale: Bool
        let tweets: [Tweet]
    }

    static func excerpt(_ text: String) -> String {
        guard text.count > 60 else { return text }
        // Extract intact source sentences. Never synthesize a claim or change its tense.
        var parts = [String]()
        var sentence = ""
        for ch in text {
            sentence.append(ch)
            if "。！？".contains(ch) {
                parts.append(sentence.trimmingCharacters(in: .whitespaces))
                sentence = ""
            }
        }
        if !sentence.isEmpty { parts.append(sentence.trimmingCharacters(in: .whitespaces)) }
        guard let i = parts.lastIndex(where: { $0.contains("重置") && !$0.contains("重置按钮") }) else {
            return String(text.prefix(180))
        }
        var result = parts[i]
        for next in parts.dropFirst(i + 1) {
            if result.count + next.count > 52 { break }
            result += next
        }
        return String(result.prefix(180))
    }

    static func parse(_ data: Data, http: HTTPURLResponse, at now: Date, previous: Self?) throws -> Self {
        let feed = try JSONDecoder().decode(Payload.self, from: data)
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ raw: String) -> Date? { precise.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) }
        guard http.statusCode == 200, http.url == endpoint, !feed.stale, feed.locale == "zh",
            feed.profile.handle == "thsottiaux", let fetched = date(feed.fetched_at),
            fetched <= now + 60, fetched >= (previous?.fetched ?? .distantPast)
        else {
            throw RadarAPI.Failure.invalid
        }
        var selected = Dictionary(uniqueKeysWithValues: (previous?.posts ?? []).map { ($0.id, $0) })
        // The overall translation status may be pending even when individual translations are ready.
        for item in feed.tweets {
            guard item.is_reply == false, let id = item.id, !id.isEmpty, id.count <= 24,
                id.utf8.allSatisfy({ (48...57).contains($0) }),
                item.url == "https://x.com/thsottiaux/status/" + id,
                let raw = item.at, let at = date(raw), at <= fetched + 60,
                item.translation_status == "translated", let text = item.localized_text
            else { continue }
            let zh = text.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard zh.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) else { continue }
            selected[id] = Post(id: id, date: at, excerpt: excerpt(zh))
        }
        let posts = selected.values.sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }
        guard !posts.isEmpty else { throw RadarAPI.Failure.invalid }
        return Self(fetched: fetched, received: now, posts: Array(posts.prefix(2)))
    }

    var snapshot: Snapshot {
        Snapshot(
            fetched: received, dataFormat: 3, generated: fetched, target: "", pending: false,
            expired: false, posts: posts, postsStale: false, postsRefreshed: fetched)
    }
}

struct ForecastPoll: Codable {
    var latest: PublishedForecast?
    var feed: PublishedFeed?
    var lastFeedAttempt: Date?
    func shouldFetchFeed(at date: Date) -> Bool {
        let since = date.timeIntervalSince(lastFeedAttempt ?? .distantPast)
        guard since >= 300 else { return false }
        guard let latest else { return failures > 0 }
        return latest.expires > date + 65 || since >= 480
    }
    var next = Date.distantPast
    var failures = 0

    mutating func reserve(at now: Date) -> Bool {
        guard now >= next else { return false }
        next = now + 60.25
        return true
    }

    mutating func complete(data: Data?, http: HTTPURLResponse?, at now: Date, isFeed: Bool = false) {
        if let raw = http?.value(forHTTPHeaderField: "Retry-After") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
            if let seconds = Double(raw), seconds.isFinite, seconds >= 0 {
                next = max(next, now + seconds)
            } else if let retry = formatter.date(from: raw) {
                next = max(next, retry)
            }
        }
        if let cache = http?.value(forHTTPHeaderField: "Cache-Control") {
            for field in cache.lowercased().split(separator: ",") {
                let part = field.trimmingCharacters(in: .whitespaces)
                if part.hasPrefix("max-age="), let ttl = Double(part.dropFirst(8)), ttl.isFinite {
                    let age = max(0, Double(http?.value(forHTTPHeaderField: "Age") ?? "") ?? 0)
                    next = max(next, now + (ttl - age))
                }
            }
        }
        if isFeed {
            // A feed-only error should not delay the forecast beyond the shared retry gate.
            if let data, let http, let parsed = try? PublishedFeed.parse(data, http: http, at: now, previous: feed) {
                feed = parsed
            } else if http?.statusCode == 429 && http?.value(forHTTPHeaderField: "Retry-After") == nil {
                next = max(next, now + 300)
            }
            return
        }
        guard let data, let http, let fresh = try? PublishedForecast.parse(data, http: http, at: now) else {
            failures = min(5, failures + 1)
            next = max(next, now + [60.0, 120, 240, 480, 900][failures - 1])
            if http?.statusCode == 429 && http?.value(forHTTPHeaderField: "Retry-After") == nil {
                next = max(next, now + 300)
            }
            return
        }
        failures = 0
        if fresh.supersedes(latest) { latest = fresh }
    }
}

// Extension-only fallback when the host is sleeping or not running.
extension RadarStore {
    func mergeFeed(_ incoming: PublishedFeed?) -> Snapshot? {
        let file = path.appendingPathExtension("zh")
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(PublishedFeed.self, from: $0) }
        guard let incoming, incoming.source == PublishedForecast.home.absoluteString,
            incoming.fetched >= (old?.fetched ?? .distantPast), incoming != old
        else { return old?.snapshot }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(incoming).write(to: file, options: .atomic)
        return incoming.snapshot
    }
    func mergeForecast(_ incoming: PublishedForecast?) -> PublishedForecast? {
        let file = path.appendingPathExtension("direct")
        let previous = (try? Data(contentsOf: file)).flatMap {
            try? JSONDecoder().decode(PublishedForecast.self, from: $0)
        }
        guard let incoming, incoming.supersedes(previous) else { return previous }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(incoming).write(to: file, options: .atomic)
        return incoming
    }
}
