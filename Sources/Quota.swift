import CryptoKit
import Foundation
import Network

struct Allowance: Codable, Equatable {
    let percent: Double
    var resets: Date?
    init?(_ percent: Double, resets: Date? = nil) {
        guard (0...100).contains(percent) else { return nil }
        self.percent = percent
        self.resets = resets
    }
    var label: String {
        if percent > 0 && percent < 1 { return "<1%" }
        if percent > 99 && percent < 100 { return ">99%" }
        return String(Int(percent.rounded())) + "%"
    }
}

struct Quota: Codable, Equatable {
    var weekly: Allowance?
    var short: Allowance?
    var checked: Date
    var isEmpty: Bool { weekly == nil && short == nil }
    func valid(at date: Date) -> Quota? {
        guard date.timeIntervalSince(checked) < 300, date.timeIntervalSince(checked) >= -60 else { return nil }
        var current = self
        if let end = weekly?.resets, date >= end { current.weekly = nil }
        if let end = short?.resets, date >= end { current.short = nil }
        return current.isEmpty ? nil : current
    }

    static func codex(_ data: Data, now: Date = Date()) -> Quota? {
        struct Window: Decodable {
            var windowDurationMins: Int?
            var usedPercent: Double?
            var resetsAt: TimeInterval?
        }
        struct Limit: Decodable { var primary, secondary: Window? }
        struct Result: Decodable {
            var rateLimits: Limit?
            var rateLimitsByLimitId: [String: Limit]?
        }
        struct Envelope: Decodable { var result: Result? }
        guard let result = try? JSONDecoder().decode(Envelope.self, from: data).result,
            let limit = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits
        else { return nil }
        var quota = Quota(checked: now)
        for case let window? in [limit.primary, limit.secondary] {
            guard let used = window.usedPercent,
                let amount = Allowance(100 - used, resets: window.resetsAt.map(Date.init(timeIntervalSince1970:)))
            else { continue }
            switch window.windowDurationMins {
            case 300: quota.short = amount
            case 10080: quota.weekly = amount
            default: continue
            }
        }
        return quota.valid(at: now)
    }

    static func antigravity(_ data: Data, now: Date = Date()) -> [String: Quota] {
        struct Bucket: Decodable {
            var window: String
            var remaining_fraction: Double?
            var reset_time: String?
        }
        struct Group: Decodable {
            var name: String
            var buckets: [Bucket]
        }
        struct Groups: Decodable { var groups: [Group] }
        struct Command: Decodable { var data: Groups }
        struct Usage: Decodable {
            var status: String
            var command: Command
        }
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data), usage.status == "SUCCESS" else {
            return [:]
        }
        var values = [String: Quota]()
        let parser = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for group in usage.command.data.groups {
            let name = group.name.lowercased()
            let key: String
            if name.contains("gemini") {
                key = "gemini"
            } else if name.contains("claude") {
                key = "claude"
            } else {
                continue
            }
            var quota = Quota(checked: now)
            for bucket in group.buckets {
                let reset = bucket.reset_time.flatMap { parser.date(from: $0) ?? precise.date(from: $0) }
                guard let remaining = bucket.remaining_fraction,
                    let amount = Allowance(remaining * 100, resets: reset)
                else { continue }
                if bucket.window == "weekly" { quota.weekly = amount }
                if bucket.window == "5h" { quota.short = amount }
            }
            values[key] = quota.valid(at: now)
        }
        return values
    }
}

struct QuotaSet: Codable, Equatable {
    var codex: Quota?
    var gemini: Quota?
    var claude: Quota?
    var forecast: PublishedForecast?
    var feed: PublishedFeed?
    func valid(at now: Date) -> QuotaSet {
        QuotaSet(
            codex: codex?.valid(at: now), gemini: gemini?.valid(at: now), claude: claude?.valid(at: now),
            forecast: forecast, feed: feed)
    }
}

// The locally signed app and widget exchange a sealed snapshot over IPv4 loopback.
// This read-only bridge never accepts commands or triggers CLI queries.
enum QuotaLink {
    static var key: SymmetricKey? {
        guard let file = Bundle.main.url(forResource: "LocalBridge", withExtension: "bin"),
            let bytes = try? Data(contentsOf: file), bytes.count == 32
        else { return nil }
        return SymmetricKey(data: bytes)
    }
    static let port = NWEndpoint.Port(rawValue: 49372)!
    static let host = NWEndpoint.Host.ipv4(.loopback)
    static func packet(_ quotas: QuotaSet, key: SymmetricKey) throws -> Data {
        try ChaChaPoly.seal(JSONEncoder().encode(quotas), using: key).combined
    }
    static func open(_ data: Data, key: SymmetricKey) throws -> QuotaSet {
        let clear = try ChaChaPoly.open(.init(combined: data), using: key)
        return try JSONDecoder().decode(QuotaSet.self, from: clear)
    }
    static func read() async -> QuotaSet {
        guard let key else { return QuotaSet() }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "local.tfox.ResetRadar.receive")
            let connection = NWConnection(host: host, port: port, using: .tcp)
            let reader = Reader(connection, continuation, key)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: reader.receive()
                case .failed, .waiting, .cancelled: reader.finish()
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.5) { reader.finish() }
        }
    }
    // All methods run on the connection's serial queue.
    private final class Reader: @unchecked Sendable {
        let connection: NWConnection
        var completion: CheckedContinuation<QuotaSet, Never>?
        let key: SymmetricKey
        var buffer = Data()
        init(_ c: NWConnection, _ done: CheckedContinuation<QuotaSet, Never>, _ key: SymmetricKey) {
            connection = c
            completion = done
            self.key = key
        }
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, end, error in
                if let data { buffer.append(data) }
                if end || error != nil || buffer.count > 8192 { finish() } else { receive() }
            }
        }
        func finish() {
            guard let completion else { return }
            self.completion = nil
            connection.stateUpdateHandler = nil
            connection.cancel()
            let quotas = (try? QuotaLink.open(buffer, key: key)) ?? QuotaSet()
            completion.resume(returning: quotas.valid(at: Date()))
        }
    }
}

extension Quota {
    var summary: String {
        [short.map { "5h " + $0.label }, weekly.map { "周 " + $0.label }].compactMap { $0 }.joined(separator: "   ")
    }
}

extension QuotaSet {
    var items: [(String, Quota?)] { [("Gemini", gemini), ("Claude", claude), ("Codex", codex)] }
    var displayKey: [String] { items.map { $0.1?.summary ?? "—" } }
    var deadlines: [Date] {
        items.flatMap { _, q in [q?.weekly?.resets, q?.short?.resets] }.compactMap { $0 }
            + [forecast?.expires].compactMap { $0 }
    }
    func beforeResets(at date: Date) -> QuotaSet {
        func available(_ q: Quota?) -> Quota? {
            guard var q else { return nil }
            if let d = q.short?.resets, date >= d { q.short = nil }
            if let d = q.weekly?.resets, date >= d { q.weekly = nil }
            return q.isEmpty ? nil : q
        }
        return QuotaSet(
            codex: available(codex), gemini: available(gemini), claude: available(claude), forecast: forecast,
            feed: feed)
    }
}
