import SwiftUI

struct QuotaPanel: View {
    enum Mode: String, CaseIterable {
        case countdown = "倒计时"
        case instant = "重置时间"
    }
    let values: QuotaSet
    let now: Date
    @State private var mode: Mode
    @State private var expanded: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(values: QuotaSet, now: Date, mode: Mode = .countdown, expanded: Bool = false) {
        self.values = values
        self.now = now
        _mode = State(initialValue: mode)
        _expanded = State(initialValue: expanded)
    }

    private var secondaryInk: Color { Color.primary.opacity(0.64) }
    private var divider: some View { Rectangle().fill(Color.primary.opacity(0.115)).frame(height: 0.5) }
    private var animation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.18) }

    static func duration(until end: Date, from date: Date) -> String {
        let seconds = end.timeIntervalSince(date)
        guard seconds > 0 else { return "等待更新" }
        guard seconds >= 60 else { return "不到 1 分钟" }
        let minutes = Int(seconds / 60)
        if minutes >= 1440 {
            let hours = minutes / 60
            return "\(hours / 24) 天" + (hours % 24 > 0 ? " \(hours % 24) 小时" : "")
        }
        if minutes >= 60 {
            return "\(minutes / 60) 小时" + (minutes % 60 > 0 ? " \(minutes % 60) 分" : "")
        }
        return "\(minutes) 分钟"
    }
    static func instant(_ date: Date, now: Date) -> String {
        let day = Beijing.calendar.startOfDay(for: date)
        let label: String
        if day == Beijing.calendar.startOfDay(for: now) {
            label = "今天"
        } else if day == Beijing.next(now) {
            label = "明天"
        } else {
            label = Beijing.format(date, "MM/dd")
        }
        return label + " " + Beijing.format(date, "HH:mm")
    }

    private var statusTime: String {
        guard let checked = values.items.compactMap({ $0.1?.checked }).max() else { return "等待同步" }
        return "上次刷新 " + Beijing.format(checked, "HH:mm")
    }

    private var switcher: some View {
        HStack(spacing: 0) {
            ForEach(Mode.allCases, id: \.self) { option in
                Button {
                    withAnimation(animation) { mode = option }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 11.5, weight: mode == option ? .medium : .regular))
                        .foregroundStyle(mode == option ? Color.primary : secondaryInk)
                        .frame(width: 66, height: 23)
                        .background {
                            if mode == option {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(scheme == .dark ? Color(white: 0.34) : Color.white)
                                    .shadow(color: .black.opacity(0.10), radius: 1.5, y: 0.8)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    private func row(_ label: String, _ amount: Allowance) -> some View {
        let deadline = amount.resets
        let pending = deadline.map { $0 <= now } ?? false
        let text =
            deadline.map { d in
                pending ? "等待更新" : (mode == .countdown ? Self.duration(until: d, from: now) : Self.instant(d, now: now))
            } ?? "未提供"
        return HStack(spacing: 0) {
            Text(label).foregroundStyle(secondaryInk).frame(width: 54, alignment: .leading)
            GeometryReader { g in
                let length = max(0, min(1, amount.percent / 100)) * g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.105))
                    if !pending && length > 0 {
                        Capsule().fill(Color.primary.opacity(0.89)).frame(width: length)
                    }
                }
            }.frame(height: 5)
            Text(pending ? "—" : amount.label)
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .frame(width: 51, alignment: .trailing)
            Text(text)
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(deadline == nil ? Color.primary.opacity(0.46) : Color.primary.opacity(0.76))
                .frame(width: 108, alignment: .trailing)
                .help(deadline.map { Beijing.format($0, "yyyy/MM/dd HH:mm:ss") + " 北京时间" } ?? "数据源未返回重置时间")
        }.font(.system(size: 12.5)).frame(height: 19).accessibilityElement(children: .combine)
    }
    private func section(_ name: String, icon: String, quota: Quota?, shared: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(icon + "Mark", bundle: .main).renderingMode(.template)
                    .resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                Text(name).font(.system(size: 15, weight: .semibold))
                if shared {
                    Text("与 GPT 共享").font(.system(size: 11)).foregroundStyle(secondaryInk)
                }
                Spacer(minLength: 0)
                if let checked = quota?.checked, now.timeIntervalSince(checked) > 125 {
                    Text("上次可用 " + Beijing.format(checked, "HH:mm")).font(.system(size: 11)).foregroundStyle(
                        secondaryInk)
                }
            }
            VStack(spacing: 8) {
                if let short = quota?.short { row("5 小时", short) }
                if let weekly = quota?.weekly { row("每周", weekly) }
                if quota?.isEmpty != false {
                    Text("暂无额度数据").font(.system(size: 12)).foregroundStyle(secondaryInk).frame(height: 19)
                }
            }
        }.padding(.vertical, 15)
    }

    private func status(_ name: String, _ detail: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(detail).foregroundStyle(secondaryInk).monospacedDigit()
        }.font(.system(size: 12))
    }
    private func checked(_ date: Date?) -> String {
        guard let date else { return "暂无数据" }
        let label = now.timeIntervalSince(date) <= 125 ? "已同步" : "上次可用"
        return label + "  " + Beijing.format(date, "HH:mm")
    }
    private var sources: some View {
        VStack(spacing: 10) {
            status("Codex", checked(values.codex?.checked))
            status("Antigravity", checked([values.gemini?.checked, values.claude?.checked].compactMap { $0 }.max()))
            status(
                "重置概率",
                values.forecast.map { (now >= $0.expires ? "已过期  " : "预测更新  ") + Beijing.format($0.updated, "HH:mm") }
                    ?? "暂无数据")
            status("Tibo 中文原帖", values.feed.map { "来源更新  " + Beijing.format($0.fetched, "HH:mm") } ?? "暂无数据")
            Link(destination: PublishedForecast.home) {
                HStack(spacing: 4) {
                    Text("codex-reset.com")
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .medium))
                }.font(.system(size: 11.5))
            }.buttonStyle(.plain).foregroundStyle(secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.bottom, 17)
    }

    private var moreIcon: some View {
        Image(systemName: "ellipsis.circle").font(.system(size: 16, weight: .regular)).frame(width: 20, height: 22)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("剩余额度").font(.system(size: 17, weight: .semibold))
                Spacer()
                switcher
            }.padding(.top, 17).padding(.bottom, 14)
            divider
            section("Codex", icon: "ChatGPT", quota: values.codex)
            divider
            section("Gemini", icon: "Gemini", quota: values.gemini)
            divider
            section("Claude", icon: "Claude", quota: values.claude, shared: true)
            divider
            HStack(spacing: 14) {
                Text(statusTime).monospacedDigit()
                Spacer()
                Button {
                    withAnimation(animation) { expanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text("数据源")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }.frame(height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain)
                #if MENU_SNAPSHOT
                    moreIcon
                #else
                    Menu {
                        SmartAlertsMenu()
                        Divider()
                        Link("Data: codex-reset.com", destination: PublishedForecast.home)
                        Link("Reset Radar", destination: RadarAPI.home)
                        Divider()
                        Button("退出") { NSApp.terminate(nil) }.keyboardShortcut("q")
                    } label: {
                        moreIcon
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("更多")
                #endif
            }.font(.system(size: 11.5)).foregroundStyle(secondaryInk).padding(.vertical, 11)
            if expanded { sources }
        }.padding(.horizontal, 20).frame(width: 368)
    }
}
