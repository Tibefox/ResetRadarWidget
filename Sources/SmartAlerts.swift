import OSLog
import SwiftUI
import UserNotifications

enum AlertKind: String, CaseIterable {
    case quota, reset, probability
    var label: String {
        switch self {
        case .quota: "额度恢复"
        case .reset: "Codex 额外重置"
        case .probability: "未来 24h 概率 ≥ 70%"
        }
    }
}

extension UNNotificationRequest {
    // macOS may silently replace an earlier banner if its identifier is reused.
    func distinctDelivery() -> UNNotificationRequest {
        UNNotificationRequest(identifier: identifier + "." + UUID().uuidString, content: content, trigger: trigger)
    }
}

struct RadarNotice {
    let kind: AlertKind
    let title: String
    let body: String
    var request: UNNotificationRequest { makeRequest(demo: false) }
    func makeRequest(demo: Bool, suffix: String = "") -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = (demo ? "【DEMO】" : "") + title
        content.body = body
        let prefix = demo ? "radar.demo." : "radar."
        return UNNotificationRequest(
            identifier: prefix + kind.rawValue + (demo ? suffix : ""), content: content, trigger: nil)
    }
}

// Keep just the last valid observation in memory. Never persist personal balances.
struct RecoveryDetector {
    private struct Sample {
        let allowance: Allowance
        let time: Date
        let notified: Date?
    }
    private var windows: [String: Sample] = [:]

    mutating func observe(_ values: QuotaSet, now: Date) -> RadarNotice? {
        var groups: [(names: [String], detail: String)] = []
        for (name, value) in values.items {
            guard let quota = value?.valid(at: now) else { continue }
            var recovered: [String] = []
            for (label, balance) in [("5h", quota.short), ("周", quota.weekly)] {
                guard let balance else { continue }
                let key = name + label
                let old = windows[key]
                if let old, quota.checked <= old.time { continue }
                var sent = old?.notified
                if let old, now.timeIntervalSince(old.time) <= 12 * 3600,
                    balance.percent > old.allowance.percent,
                    now.timeIntervalSince(sent ?? .distantPast) >= 900
                {
                    let rolled = old.allowance.resets.map { $0 <= quota.checked } ?? false
                    if old.allowance.percent == 0 || rolled {
                        recovered.append("\(label) \(balance.label)")
                        sent = now
                    }
                }
                windows[key] = Sample(allowance: balance, time: quota.checked, notified: sent)
            }
            guard !recovered.isEmpty else { continue }
            let detail = recovered.joined(separator: " · ")
            if let index = groups.firstIndex(where: { $0.detail == detail }) {
                groups[index].names.append(name)
            } else {
                groups.append(([name], detail))
            }
        }
        guard !groups.isEmpty else { return nil }
        let lines = groups.map { $0.names.joined(separator: "、") + " " + $0.detail }
        return RadarNotice(kind: .quota, title: "额度恢复", body: lines.joined(separator: "\n"))
    }
}

// This state only describes public data. Ignore retries, older versions and expired forecasts.
struct ForecastAlerts: Codable, Equatable {
    private var version: Date?
    private var lastReset: Date?
    private var high = false
    private var lastWarning: Date?

    mutating func observe(_ forecast: PublishedForecast, data: Data, now: Date) -> RadarNotice? {
        guard forecast.source == PublishedForecast.home.absoluteString,
            forecast.expires > now, forecast.updated <= now + 60,
            forecast.updated > (version ?? .distantPast)
        else { return nil }
        let first = version == nil
        version = forecast.updated
        let wasHigh = high
        if forecast.hours24 >= 70 { high = true }
        if forecast.hours24 <= 60 { high = false }

        struct Reset: Decodable { let last_reset_at: String }
        if let raw = try? JSONDecoder().decode(Reset.self, from: data).last_reset_at,
            let at = (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(raw, strategy: .iso8601)),
            at <= now, at <= forecast.updated, at > (lastReset ?? .distantPast)
        {
            let newRecord = lastReset != nil
            lastReset = at
            if newRecord, now.timeIntervalSince(at) <= 12 * 3600 {
                return RadarNotice(
                    kind: .reset, title: "Codex 额外重置",
                    body: "\(Beijing.format(at)) · 站点已确认")
            }
        }
        guard !first, !wasHigh, high, now.timeIntervalSince(lastWarning ?? .distantPast) >= 6 * 3600 else { return nil }
        lastWarning = now
        return RadarNotice(
            kind: .probability, title: "Codex 重置预警",
            body: "24h \(Int(forecast.hours24))% · 48h \(Int(forecast.hours48))%")
    }
}

@MainActor final class SmartAlerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = SmartAlerts()
    private let logger = Logger(subsystem: "local.tfox.ResetRadar", category: "Notifications")
    private var recovery = RecoveryDetector()
    private static let forecastKey = "alerts.forecast.v1"
    private var forecasts =
        UserDefaults.standard.data(forKey: SmartAlerts.forecastKey)
        .flatMap { try? JSONDecoder().decode(ForecastAlerts.self, from: $0) } ?? ForecastAlerts()
    @Published private(set) var permission: UNAuthorizationStatus?
    @Published private var disabled = Set(UserDefaults.standard.stringArray(forKey: "alerts.disabled") ?? [])
    private var center: UNUserNotificationCenter { .current() }

    func start() {
        center.delegate = self
        let request = CommandLine.arguments.contains("--enable-alerts")
        Task {
            await authorize(request: request)
            guard permission == .authorized else { return }
            if CommandLine.arguments.contains("--demo-alerts") {
                await demonstrate(forecastOnly: false)
            } else if CommandLine.arguments.contains("--demo-alerts=forecast") {
                await demonstrate(forecastOnly: true)
            }
        }
    }

    // Separate detectors and notification IDs keep demo data out of live state.
    static func examples(at now: Date) -> [UNNotificationRequest] {
        var balances = RecoveryDetector()
        var signals = ForecastAlerts()
        let empty = Quota(weekly: Allowance(0), short: Allowance(0), checked: now - 60)
        _ = balances.observe(QuotaSet(codex: empty, gemini: empty, claude: empty), now: now - 60)
        let weekly = Quota(weekly: Allowance(100), checked: now)
        let short = Quota(short: Allowance(100), checked: now)
        let restoredShort = balances.observe(QuotaSet(gemini: short, claude: short), now: now)
        let restoredWeek = balances.observe(QuotaSet(codex: weekly), now: now)
        func reading(_ date: Date, _ probability: Double, _ reset: Date) -> RadarNotice? {
            let forecast = PublishedForecast(
                hours24: probability, hours48: 90, updated: date, expires: date + 180, received: date)
            let data = Data("{\"last_reset_at\":\"\(reset.ISO8601Format())\"}".utf8)
            return signals.observe(forecast, data: data, now: date)
        }
        _ = reading(now - 120, 45, now - 86400)
        let reset = reading(now - 60, 10, now - 90)
        let high = reading(now, 75, now - 90)
        return [
            restoredShort?.makeRequest(demo: true, suffix: ".short"),
            restoredWeek?.makeRequest(demo: true, suffix: ".weekly"),
            reset?.makeRequest(demo: true), high?.makeRequest(demo: true),
        ].compactMap { $0 }
    }

    private func demonstrate(forecastOnly: Bool) async {
        let samples = Self.examples(at: Date()).filter { !forecastOnly || !$0.identifier.hasPrefix("radar.demo.quota") }
        let identifiers = samples.map(\.identifier)
        let prior = await center.deliveredNotifications().map(\.request.identifier).filter { id in
            identifiers.contains { id == $0 || id.hasPrefix($0 + ".") }
        }
        for (index, sample) in samples.enumerated() {
            do {
                if index > 0 { try await Task.sleep(for: .seconds(10)) }
                try await center.add(sample.distinctDelivery())
                // Keep a single example of each type in Notification Center.
                center.removeDeliveredNotifications(
                    withIdentifiers: prior.filter {
                        $0 == sample.identifier || $0.hasPrefix(sample.identifier + ".")
                    })
                logger.notice("Demo accepted: \(sample.identifier, privacy:.public)")
            } catch {
                logger.error("Demo failed: \((error as NSError).code, privacy:.public)")
                return
            }
        }
        try? await Task.sleep(for: .seconds(2))
        let count = await center.deliveredNotifications().filter { $0.request.identifier.hasPrefix("radar.demo.") }
            .count
        logger.notice("Demo in Notification Center: \(count, privacy:.public)")
    }

    func authorize(request: Bool) async {
        let before = await center.notificationSettings()
        if request, before.authorizationStatus == .notDetermined {
            logger.notice("Requesting system alert permission")
            do { _ = try await center.requestAuthorization(options: [.alert]) } catch {
                logger.error("System notification request failed: \((error as NSError).code, privacy:.public)")
            }
        }
        let settings = await center.notificationSettings()
        permission = settings.authorizationStatus
        let allowed = settings.authorizationStatus == .authorized
        logger.notice(
            "Notifications authorized=\(allowed, privacy:.public) state=\(settings.authorizationStatus.rawValue, privacy:.public)"
        )
        if request, allowed, !UserDefaults.standard.bool(forKey: "alerts.welcomed") {
            let content = UNMutableNotificationContent()
            content.title = "智能通知已开启"
            let id = "radar.authorized"
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                UserDefaults.standard.set(true, forKey: "alerts.welcomed")
                logger.notice("Setup notification accepted")
                try await Task.sleep(for: .seconds(2))
                let shown = await center.deliveredNotifications().contains { $0.request.identifier == id }
                logger.notice("Setup notification in Notification Center=\(shown, privacy:.public)")
            } catch { logger.error("Setup notification failed: \((error as NSError).code, privacy:.public)") }
        }
    }

    func enabled(_ kind: AlertKind) -> Bool { !disabled.contains(kind.rawValue) }
    func set(_ kind: AlertKind, enabled: Bool) {
        if enabled { disabled.remove(kind.rawValue) } else { disabled.insert(kind.rawValue) }
        UserDefaults.standard.set(disabled.sorted(), forKey: "alerts.disabled")
        if enabled { Task { await authorize(request: true) } }
    }

    func quotas(_ values: QuotaSet, now: Date) {
        if let notice = recovery.observe(values, now: now) { deliver(notice) }
    }

    func published(_ forecast: PublishedForecast, data: Data, now: Date) {
        let old = forecasts
        let notice = forecasts.observe(forecast, data: data, now: now)
        if old != forecasts, let bytes = try? JSONEncoder().encode(forecasts) {
            UserDefaults.standard.set(bytes, forKey: Self.forecastKey)
            logger.notice("Processed fresh forecast, notification=\(notice != nil, privacy:.public)")
        }
        if let notice { deliver(notice) }
    }

    private func deliver(_ notice: RadarNotice) {
        guard enabled(notice.kind) else { return }
        Task {
            let settings = await center.notificationSettings()
            permission = settings.authorizationStatus
            guard enabled(notice.kind), settings.authorizationStatus == .authorized else { return }
            do {
                try await center.add(notice.request.distinctDelivery())
                logger.notice("Local notification accepted: \(notice.kind.rawValue, privacy:.public)")
            } catch { logger.error("Notification failed: \((error as NSError).code, privacy:.public)") }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

struct SmartAlertsMenu: View {
    @ObservedObject private var alerts = SmartAlerts.shared
    var body: some View {
        Menu("智能通知") {
            if alerts.permission == .denied {
                Text("请在系统设置 → 通知中允许 Reset Radar")
            } else if alerts.permission == .notDetermined {
                Button("允许发送通知…") { Task { await alerts.authorize(request: true) } }
            }
            ForEach(AlertKind.allCases, id: \.rawValue) { kind in
                Toggle(
                    kind.label,
                    isOn: Binding(
                        get: { alerts.enabled(kind) },
                        set: { alerts.set(kind, enabled: $0) }))
            }
        }
    }
}
