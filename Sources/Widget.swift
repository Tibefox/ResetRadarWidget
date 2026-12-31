import OSLog
import SwiftUI
import WidgetKit

struct RadarEntry: TimelineEntry {
    let date: Date
    let reading: Reading
    var quotas = QuotaSet()
}

struct Provider: TimelineProvider {
    // Persist day changes even if a scheduled network update gets deferred.
    static func entryDates(from now: Date, deadlines: [Date]) -> [Date] {
        let day1 = Beijing.next(now)
        let day2 = Beijing.next(day1)
        let day3 = Beijing.next(day2)
        let times = [day1, day2, day3] + deadlines.filter { $0 > now && $0 <= day3 }
        return [now] + Set(times).sorted()
    }

    func placeholder(in context: Context) -> RadarEntry {
        RadarEntry(date: Date(), reading: Reading(snapshot: nil))
    }
    func getSnapshot(in context: Context, completion: @escaping (RadarEntry) -> Void) {
        Task {
            var quotas = await QuotaLink.read()
            quotas.forecast = await RadarStore.shared.mergeForecast(quotas.forecast)
            let cached = await RadarStore.shared.mergeFeed(quotas.feed)
            completion(RadarEntry(date: Date(), reading: Reading(snapshot: cached), quotas: quotas))
        }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<RadarEntry>) -> Void) {
        Task {
            var quotas = await QuotaLink.read()
            quotas.forecast = await RadarStore.shared.mergeForecast(quotas.forecast)
            let now = Date()
            let reading = Reading(snapshot: await RadarStore.shared.mergeFeed(quotas.feed))
            let dates = Self.entryDates(from: now, deadlines: quotas.deadlines)
            let entries = dates.map { RadarEntry(date: $0, reading: reading, quotas: quotas.beforeResets(at: $0)) }
            Logger(subsystem: "local.tfox.ResetRadar", category: "Quota").notice(
                "Timeline quota rows=\(quotas.items.compactMap { $0.1 }.count, privacy: .public)")
            if let f = quotas.forecast {
                let summary =
                    "direct 24h=\(f.hours24) 48h=\(f.hours48) updated=\(Beijing.format(f.updated, "HH:mm:ss")) stale=\(now >= f.expires) entries=\(dates.count) zh=\(reading.snapshot?.posts.count ?? 0) newest=\(reading.snapshot?.posts.first.map { Beijing.format($0.date) } ?? "-")"
                Logger(subsystem: "local.tfox.ResetRadar", category: "Forecast").notice(
                    "Timeline \(summary, privacy:.public)")
            }
            completion(Timeline(entries: entries, policy: .after(now + 1800)))
        }
    }
}

#if !RADAR_TEST
    @main
#endif
struct ResetRadarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ResetRadarLarge", provider: Provider()) { entry in
            RadarCard(reading: entry.reading, quotas: entry.quotas, now: entry.date)
                .containerBackground(Color.radarSurface, for: .widget)
        }
        .configurationDisplayName("Reset Radar · 重置雷达")
        .description("Antigravity 与 Codex 剩余额度、重置概率和 Tibo 原帖")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}
