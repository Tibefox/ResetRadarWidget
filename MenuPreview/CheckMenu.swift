import SwiftUI

@main @MainActor struct CheckMenu {
    static func main() async throws {
        let _ = NSApplication.shared
        let smoke = SampleData.quotas(at: SampleData.date)
        precondition(smoke.items.allSatisfy { $0.1 != nil })
        for scheme in [ColorScheme.light, .dark] {
            for mode in QuotaPanel.Mode.allCases {
                var base: CGFloat = 0
                for show in [false, true] {
                    let v = QuotaPanel(values: smoke, now: SampleData.date, mode: mode, expanded: show).environment(
                        \.colorScheme, scheme)
                    let host = NSHostingView(rootView: v)
                    let size = host.fittingSize
                    print(scheme, mode, show, size)
                    precondition(size.width == 368 && size.height > 355 && size.height < 590)
                    if !show { base = size.height } else { precondition(size.height >= base + 115) }
                }
            }
        }
    }
}
