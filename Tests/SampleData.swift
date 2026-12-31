import Foundation

// Synthetic values for offline tests and documentation. Never read the installed app.
enum SampleData {
    static let date = ISO8601DateFormatter().date(from: "2026-12-31T08:20:00Z")!

    static func quotas(at now: Date) -> QuotaSet {
        let feed = PublishedFeed(
            fetched: now - 120, received: now - 60,
            posts: [
                Post(id: "1001", date: now - 3600, excerpt: "示例消息：这里显示最近两条中文原帖，点击即可阅读原文。"),
                Post(id: "1002", date: now - 21000, excerpt: "较长的帖子会优先摘录额度重置相关的句子，最多显示三行。"),
            ])
        let forecast = PublishedForecast(
            hours24: 35, hours48: 60, updated: now - 120,
            expires: now + 60, received: now - 30)
        return QuotaSet(
            codex: Quota(weekly: Allowance(72, resets: now + 356400), checked: now),
            gemini: Quota(
                weekly: Allowance(81, resets: now + 259200),
                short: Allowance(62, resets: now + 6000), checked: now),
            claude: Quota(
                weekly: Allowance(54, resets: now + 172800),
                short: Allowance(85, resets: now + 9900), checked: now),
            forecast: forecast, feed: feed
        )
    }
}
