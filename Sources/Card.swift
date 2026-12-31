import SwiftUI
import WidgetKit

extension Color {
    static var radarSurface: Color { Color(nsColor: .textBackgroundColor) }
}

// In screen coordinates the short arc straddles twelve o'clock and the long
// arc straddles six. Each denominator is the full span of its own window.
struct QuotaArc: Shape {
    let start: Double
    let span: Double
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard fraction > 0 else { return path }
        // Recompute both endpoints for every animation frame. The unsplit ring
        // keeps its fixed start at twelve o'clock.
        let sweep = span * min(1, fraction)
        let first = span == 360 ? start : start + (span - sweep) / 2
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(first), endAngle: .degrees(first + sweep), clockwise: false)
        return path
    }
}

enum QuotaMotion {
    static let duration = 0.72
    static let curve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.30, y: 0),
        endControlPoint: UnitPoint(x: 0.20, y: 1))
    static let animation = Animation.timingCurve(curve, duration: duration)
}

struct QuotaRing: View {
    let quota: Quota?
    var split: Bool
    var shade: Double
    var thickness: CGFloat = 4.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func arc(_ start: Double, _ span: Double, _ amount: Allowance?) -> some View {
        let style = StrokeStyle(lineWidth: thickness, lineCap: .round)
        let fraction = (amount?.percent ?? 0) / 100
        return ZStack {
            QuotaArc(start: start, span: span, fraction: 1).stroke(Color.primary.opacity(0.11), style: style)
            QuotaArc(start: start, span: span, fraction: fraction)
                .stroke(Color.primary.opacity(shade), style: style)
                .animation(reduceMotion ? nil : QuotaMotion.animation, value: fraction)
        }
    }
    var body: some View {
        ZStack {
            if split {
                arc(-152, 124, quota?.short)
                arc(-9, 198, quota?.weekly)
            } else {
                arc(-90, 360, quota?.weekly)
            }
        }.padding(thickness / 2).accessibilityHidden(true)
    }
}

struct FooterTimes {
    let lastRefresh: String
    let prediction: String

    init(reading: Reading, quotas: QuotaSet, now: Date) {
        func stamp(_ date: Date?) -> String {
            guard let date else { return "—" }
            return Beijing.relativeDay(date, now: now) + " " + Beijing.format(date, "HH:mm")
        }
        // Always use a real successful observation. A local timeline entry
        // (e.g. at midnight) must not advance either timestamp on its own.
        let times =
            quotas.items.compactMap { $0.1?.checked }
            + [reading.snapshot?.fetched, quotas.forecast?.received].compactMap { $0 }
        lastRefresh = stamp(times.max())
        prediction = stamp(quotas.forecast?.updated)
    }
}

struct ForecastPanel: View {
    let rolling: Rolling?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    private var labelInk: Color { ink.opacity(contrast == .increased ? 0.88 : 0.68) }
    private var subduedInk: Color { Color.primary.opacity(contrast == .increased ? 0.78 : 0.53) }
    private var subduedPanel: Bool {
        rolling?.stale == true || (rolling?.hours24 == nil && rolling?.hours48 == nil)
    }
    private func metric(_ title: String, _ value: Double?) -> some View {
        let subdued = subduedPanel || value == nil
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(subdued ? subduedInk : labelInk)
            Spacer(minLength: 0)
            Text(Rolling.label(value)).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(subdued ? subduedInk : ink)
        }.monospacedDigit()
            .accessibilityValue(value == nil ? "暂无预测" : (rolling?.stale == true ? "已超过上游发布有效期" : ""))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("重置概率").font(.system(size: 13, weight: .medium))
                .foregroundStyle(subduedPanel ? subduedInk : ink)
            metric("24h", rolling?.hours24)
            metric("48h", rolling?.hours48)
        }.frame(width: 78).contentShape(Rectangle())
    }
}

struct RadarCard: View {
    let reading: Reading
    let quotas: QuotaSet
    var now = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    private var metadata: Color { Color.primary.opacity(contrast == .increased ? 0.85 : 0.67) }
    private var inner: Double { contrast == .increased ? 0.78 : 0.57 }
    private var rolling: Rolling? { quotas.forecast?.rolling(at: now) }
    private func mark(_ name: String, size: CGFloat, opacity: Double = 1) -> some View {
        Image(name + "Mark", bundle: .main)
            .renderingMode(.template)
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(Color.primary.opacity(opacity))
            .accessibilityLabel(name)
    }
    private var geminiRing: some View {
        ZStack {
            QuotaRing(quota: quotas.gemini, split: true, shade: 1)
            QuotaRing(quota: quotas.claude, split: true, shade: inner).padding(8)
            HStack(spacing: 6) {
                mark("Gemini", size: 21)
                    .accessibilityValue(quotas.gemini?.summary ?? "暂无数据")
                mark("Claude", size: 21, opacity: inner)
                    .accessibilityValue(quotas.claude?.summary ?? "暂无数据")
            }
        }.accessibilityElement(children: .combine)
    }
    private var codexRing: some View {
        ZStack {
            QuotaRing(quota: quotas.codex, split: quotas.codex?.short != nil, shade: 1)
            VStack(spacing: 3) {
                if let short = quotas.codex?.short {
                    Text(short.label).font(.system(size: 13, weight: .semibold))
                }
                mark("ChatGPT", size: quotas.codex?.short == nil ? 22 : 18)
                Text(quotas.codex?.weekly?.label ?? "—").font(.system(size: 19, weight: .semibold))
            }.offset(y: quotas.codex?.short == nil ? 2 : 1)
                .monospacedDigit().contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : QuotaMotion.animation, value: quotas.codex?.summary)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Codex " + (quotas.codex?.summary ?? "暂无数据"))
    }
    private var overview: some View {
        HStack(spacing: 0) {
            geminiRing.frame(width: 94, height: 94)
            Spacer(minLength: 6)
            codexRing.frame(width: 94, height: 94)
            Spacer(minLength: 6)
            Link(destination: PublishedForecast.home) {
                ForecastPanel(rolling: rolling).accessibilityHint("数据来源 codex-reset.com")
            }
        }
    }
    private var footer: some View {
        let times = FooterTimes(reading: reading, quotas: quotas, now: now)
        return HStack(spacing: 8) {
            Text("上次刷新 " + times.lastRefresh)
            Spacer(minLength: 0)
            Text("预测更新 " + times.prediction)
        }.font(.system(size: 11)).monospacedDigit()
            .foregroundStyle(Color.primary.opacity(contrast == .increased ? 0.78 : 0.55))
    }
    private var commonDate: String? {
        guard let posts = reading.snapshot?.posts, let first = posts.first,
            posts.allSatisfy({ Beijing.day($0.date) == Beijing.day(first.date) })
        else { return nil }
        return Beijing.relativeDay(first.date, now: now)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            overview
            Divider().padding(.vertical, 16)
            HStack(alignment: .firstTextBaseline) {
                Text("Tibo").font(.system(size: 15, weight: .semibold))
                Spacer()
                if let commonDate {
                    Text(commonDate).font(.system(size: 12)).foregroundStyle(metadata).monospacedDigit()
                }
            }.accessibilityLabel("Tibo @thsottiaux " + (commonDate ?? ""))
            if let posts = reading.snapshot?.posts, !posts.isEmpty {
                ForEach(posts) { post in
                    Spacer(minLength: 6).frame(maxHeight: post.id == posts.first?.id ? 15 : 19)
                    Link(destination: post.url) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2.5) {
                                if commonDate == nil { Text(Beijing.relativeDay(post.date, now: now)) }
                                Text(Beijing.format(post.date, "HH:mm"))
                            }.font(.system(size: 11.5)).monospacedDigit().foregroundStyle(metadata)
                                .frame(width: 36, alignment: .leading)
                            Text(verbatim: post.excerpt)
                                .font(.system(size: 14))
                                .lineLimit(3, reservesSpace: true)
                                .truncationMode(.tail)
                                .minimumScaleFactor(1)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Text(reading.snapshot == nil && !reading.failed ? "同步中…" : "暂无原帖").foregroundStyle(metadata)
                Spacer()
            }
            footer.padding(.top, 14)
        }.buttonStyle(.plain).tint(.primary).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.84)
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
    }
}
