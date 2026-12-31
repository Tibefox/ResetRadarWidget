import SwiftUI

@main @MainActor struct RenderPanel {
    static func panel(_ input: QuotaSet, at now: Date, scheme: ColorScheme, mode: QuotaPanel.Mode, expanded: Bool)
        -> some View
    {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return QuotaPanel(values: input, now: now, mode: mode, expanded: expanded)
            .background(
                LinearGradient(
                    colors: dark ? [Color(white: 0.157), Color(white: 0.128)] : [Color.white, Color(white: 0.981)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), in: shape
            )
            .overlay(shape.strokeBorder(Color.white.opacity(dark ? 0.16 : 0.7), lineWidth: 0.7))
            .overlay(shape.stroke(Color.black.opacity(dark ? 0.35 : 0.10), lineWidth: 0.5))
            .compositingGroup()
            .shadow(color: .black.opacity(dark ? 0.25 : 0.12), radius: 12, y: 6)
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            .environment(\.colorScheme, scheme)
    }
    static func save(_ content: some View, name: String) throws {
        let r = ImageRenderer(content: content)
        r.scale = 2
        let pix = NSBitmapImageRep(cgImage: r.cgImage!)
        print(name, pix.pixelsWide, pix.pixelsHigh)
        try pix.representation(using: .png, properties: [:])!.write(to: URL(filePath: "Previews/Menu-" + name + ".png"))
    }
    static func main() async throws {
        let _ = NSApplication.shared
        let ref = ISO8601DateFormatter().date(from: "2026-12-31T15:55:00Z")!
        precondition(QuotaPanel.instant(ref, now: ref) == "今天 23:55")
        precondition(QuotaPanel.instant(ref + 300, now: ref) == "明天 00:00")
        precondition(QuotaPanel.instant(ref + 86400 * 2, now: ref) == "01/02 23:55")
        precondition(QuotaPanel.duration(until: ref, from: ref) == "等待更新")
        precondition(QuotaPanel.duration(until: ref + 59, from: ref) == "不到 1 分钟")
        precondition(QuotaPanel.duration(until: ref + 60, from: ref) == "1 分钟")
        precondition(QuotaPanel.duration(until: ref + 86400 * 5 + 3600 * 18, from: ref) == "5 天 18 小时")
        precondition(QuotaPanel.duration(until: ref + 3600 * 4 + 59 * 60, from: ref) == "4 小时 59 分")
        let input = SampleData.quotas(at: SampleData.date)
        guard input.items.contains(where: { $0.1 != nil }) else { throw CocoaError(.fileReadNoSuchFile) }
        let now = SampleData.date
        for (name, scheme) in [("Light", ColorScheme.light), ("Dark", ColorScheme.dark)] {
            for (suffix, mode, show) in [
                ("", QuotaPanel.Mode.countdown, false), ("-Time", .instant, false), ("-Sources", .countdown, true),
            ] {
                let content = panel(input, at: now, scheme: scheme, mode: mode, expanded: show)
                    .padding(26).background(Color(white: scheme == .dark ? 0.235 : 0.91))
                try save(content, name: name + suffix)
            }
        }
        let pair = HStack(alignment: .top, spacing: 24) {
            panel(input, at: now, scheme: .light, mode: .countdown, expanded: false)
            panel(input, at: now, scheme: .dark, mode: .instant, expanded: false)
        }.padding(26).background(Color(white: 0.89))
        try save(pair, name: "Compare")
    }
}
