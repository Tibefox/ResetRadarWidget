import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Renders the same SwiftUI views as the extension. All demo changes stay in memory.
@main @MainActor struct Demo {
    static func render<V: View>(_ view: V, scale: CGFloat = 2) -> CGImage {
        let r = ImageRenderer(content: view)
        r.scale = scale
        return r.cgImage!
    }
    static func save<V: View>(_ view: V, _ name: String) throws {
        let bitmap = NSBitmapImageRep(cgImage: render(view))
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "Previews/" + name + ".png"))
    }
    static func main() throws {
        let _ = NSApplication.shared
        let now: Date
        let snapshot: Snapshot
        let values: QuotaSet
        if CommandLine.arguments.count == 3 {
            now = Date()
            snapshot = try JSONDecoder().decode(
                Snapshot.self, from: Data(contentsOf: URL(filePath: CommandLine.arguments[1])))
            values = try JSONDecoder().decode(
                QuotaSet.self, from: Data(contentsOf: URL(filePath: CommandLine.arguments[2])))
        } else {
            now = SampleData.date
            values = SampleData.quotas(at: now)
            snapshot = values.feed!.snapshot
        }
        func card(_ snap: Snapshot, _ q: QuotaSet, _ scheme: ColorScheme, date: Date) -> some View {
            RadarCard(reading: Reading(snapshot: snap), quotas: q, now: date)
                .frame(width: 344, height: 344).background(Color.radarSurface)
                .clipShape(RoundedRectangle(cornerRadius: 27.88))
                .environment(\.colorScheme, scheme)
        }
        guard let publication = values.forecast else { throw CocoaError(.fileReadCorruptFile) }
        let current = publication.rolling(at: publication.updated)
        var stale = current
        stale.stale = true
        let cases: [(String, Rolling?)] = [("正常", current), ("已过期", stale), ("暂无预测", nil)]
        let comparison = HStack(spacing: 12) {
            ForEach(cases, id: \.0) { item in
                VStack(spacing: 9) {
                    Text(item.0).font(.system(size: 13, weight: .medium)).foregroundStyle(.black.opacity(0.7))
                    ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                        ForecastPanel(rolling: item.1).foregroundStyle(.primary)
                            .padding(.horizontal, 18).padding(.vertical, 16)
                            .background(Color.radarSurface).clipShape(RoundedRectangle(cornerRadius: 18))
                            .environment(\.colorScheme, scheme)
                    }
                }
            }
        }.padding(16).background(Color(white: 0.91))
        try save(comparison, "Forecast-States")
        let example = values.feed?.snapshot ?? snapshot
        try save(card(example, values, .light, date: max(now, publication.expires)), "Stale")
        let dates = VStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { i in
                let reference = Beijing.calendar.date(byAdding: .day, value: i, to: now)!
                let times = FooterTimes(reading: Reading(snapshot: snapshot), quotas: values, now: reference)
                HStack {
                    Text("上次刷新 " + times.lastRefresh)
                    Spacer()
                    Text("预测更新 " + times.prediction)
                }.font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.black.opacity(0.56))
                    .frame(width: 304).padding(.horizontal, 20).padding(.vertical, 12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
            }
        }.padding(14).background(Color(white: 0.91))
        try save(dates, "Dates")
        let stops: [[Double]] = [
            [93, 80, 78, 62, 72], [33, 59, 45, 43, 39], [86, 59, 96, 43, 24], [93, 80, 78, 62, 72],
        ]
        let count = Int((QuotaMotion.duration * 25).rounded())
        func frame(_ from: [Double], _ to: [Double], _ step: Int, _ scheme: ColorScheme) -> CGImage {
            let t = QuotaMotion.curve.value(at: Double(step) / Double(count))
            let x = zip(from, to).map { $0 + ($1 - $0) * t }
            let q = QuotaSet(
                codex: Quota(weekly: Allowance(x[4]), checked: now),
                gemini: Quota(weekly: Allowance(x[1]), short: Allowance(x[0]), checked: now),
                claude: Quota(weekly: Allowance(x[3]), short: Allowance(x[2]), checked: now), forecast: publication)
            return render(
                card(example, q, scheme, date: now).padding(12)
                    .background(Color(white: scheme == .light ? 0.91 : 0.24)), scale: 1.5)
        }
        for (name, scheme) in [("Light", ColorScheme.light), ("Dark", .dark)] {
            let url = URL(filePath: "Previews/Motion-" + name + ".gif")
            let length = (stops.count - 1) * count
            let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, length, nil)!
            CGImageDestinationSetProperties(
                dst, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for (a, b) in zip(stops, stops.dropFirst()) {
                for step in 0..<count {
                    autoreleasepool {
                        let delay: Double = step == 0 ? 0.96 : 0.04
                        let props =
                            [
                                kCGImagePropertyGIFDictionary: [
                                    kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
                                ]
                            ] as CFDictionary
                        CGImageDestinationAddImage(dst, frame(a, b, step, scheme), props)
                    }
                }
            }
            precondition(CGImageDestinationFinalize(dst))
            let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
            precondition(CGImageSourceGetCount(src) == length)
            let frames = [0, count / 2, count, 2 * count].map { CGImageSourceCreateImageAtIndex(src, $0, nil)! }
            precondition(Set(frames.map { $0.dataProvider!.data! as Data }).count == 4)
            print(name, length, "frames; keyframes verified")
        }
    }
}
