import AppKit
import WidgetKit

@main struct TapChecks {
    @MainActor static func main() {
        let blank = NSUserActivity(activityType: "widget")
        blank.userInfo = [WidgetCenter.UserInfoKey.kind: "ResetRadarLarge"]
        precondition(RadarTap.route(blank) == .showDetails)
        let unrecognized = NSUserActivity(activityType: "unrelated")
        precondition(RadarTap.route(unrecognized) == nil)
        let post = URL(string: "https://x.com/thsottiaux/status/2138488687654748540")!
        precondition(RadarTap.route(post) == .web(post))
        precondition(RadarTap.route(PublishedForecast.home) == .web(PublishedForecast.home))
        blank.webpageURL = post
        precondition(RadarTap.route(blank) == .web(post))
        for invalid in [
            "https://x.com/someone/status/123", "https://x.com/thsottiaux/status/",
            "https://x.com/thsottiaux/status/123?other=1", "https://codex-reset.com.invalid/", "file:///",
        ] {
            precondition(RadarTap.route(URL(string: invalid)!) == nil)
        }
        // Simulate delivery before applicationDidFinishLaunching without opening UI.
        let app = NSApplication.shared
        PanelChecks.verify()
        QuotaWindow().verifyOffscreen()
        let delegate: NSApplicationDelegate = Meter()
        let tap = NSUserActivity(activityType: "widget")
        tap.userInfo = [WidgetCenter.UserInfoKey.kind: "ResetRadarLarge"]
        precondition(delegate.application?(app, willContinueUserActivityWithType: tap.activityType) == true)
        precondition(delegate.application?(app, continue: tap, restorationHandler: { _ in }) == true)
        precondition(delegate.applicationShouldHandleReopen?(app, hasVisibleWindows: false) == false)
        print("10 tap routing and 3 cold-start delegate checks passed")
    }
}
