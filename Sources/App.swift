import Network
import OSLog
import ServiceManagement
import SwiftUI
import WidgetKit

private let log = Logger(subsystem: "local.tfox.ResetRadar", category: "Quota")

// Each query runs a CLI subcommand directly, without a shell, model turn,
// credentials, session history, or persistent output from this app.
enum MeterCLI {
    static func run(_ name: String, arguments: [String], rpc: Bool) -> Data? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let executable = home.appendingPathComponent(".local/bin/" + name)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let process = Process()
        let output = Pipe()
        let input = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = home
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = rpc ? input : FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 42, execute: deadline)
        defer {
            deadline.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            try? output.fileHandleForReading.close()
        }
        if !rpc {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            return data.count <= 1024 * 1024 ? data : nil
        }
        func send(_ line: String) throws {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        }
        do {
            try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"reset_radar","version":"1.0"}}}"#)
            var buffer = Data()
            while process.isRunning {
                let block = output.fileHandleForReading.availableData
                if block.isEmpty { break }
                buffer.append(block)
                if buffer.count > 1024 * 1024 { return nil }
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                        let id = json["id"] as? Int
                    else { continue }
                    if id == 1 {
                        try send(#"{"method":"initialized","params":{}}"#)
                        try send(#"{"id":2,"method":"account/rateLimits/read","params":{}}"#)
                    } else if id == 2 {
                        return line
                    }
                }
            }
        } catch { return nil }
        return nil
    }
}

// WidgetKit delivers a user activity for the unlinked part of the widget.
// macOS can also open a system URL directly. Handle only the links we emit.
enum RadarTap: Equatable {
    case showDetails
    case web(URL)

    static func route(_ url: URL) -> Self? {
        if url == PublishedForecast.home { return .web(url) }
        let prefix = "https://x.com/thsottiaux/status/"
        let id = url.absoluteString.dropFirst(prefix.count)
        guard url.absoluteString.hasPrefix(prefix), (1...24).contains(id.count),
            id.utf8.allSatisfy({ (48...57).contains($0) })
        else { return nil }
        return .web(url)
    }

    static func route(_ activity: NSUserActivity) -> Self? {
        if let url = activity.webpageURL, let action = route(url) { return action }
        guard
            activity.userInfo?[WidgetCenter.UserInfoKey.kind] as? String == "ResetRadarLarge"
                || activity.activityType == "ResetRadarLarge"
        else { return nil }
        return .showDetails
    }
}

@MainActor final class Meter: NSObject, ObservableObject, NSApplicationDelegate {
    @Published var values = QuotaSet()
    private var listener: NWListener?
    private var monitor: Task<Void, Never>?
    private var publicMonitor: Task<Void, Never>?
    private var poll = ForecastPoll()
    private let publicCache = URL.cachesDirectory.appendingPathComponent("local.tfox.ResetRadar/public-v1.json")
    private var lastRequested: Date?
    private var first = true
    private var packet = Data()

    private var statusItem: NSStatusItem?
    private lazy var details = QuotaWindow()
    private var pendingDetails: CGPoint?
    private let taps = Logger(subsystem: "local.tfox.ResetRadar", category: "Tap")

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Reset Radar")
            button.toolTip = "Reset Radar · 剩余额度"
            button.target = self
            button.action = #selector(toggleDetails)
        }
        taps.notice("Status item ready")
        if let point = pendingDetails {
            pendingDetails = nil
            showDetails("startup", point: point)
        }
    }

    @objc private func toggleDetails() {
        if details.showing {
            details.hide("menu")
            return
        }
        guard let button = statusItem?.button, let window = button.window else { return }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen =
            NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) ?? window.screen
        guard let screen else { return }
        let anchor = PanelPlacement.Anchor(card: frame, visible: screen.visibleFrame, menu: true)
        Task { await SmartAlerts.shared.authorize(request: false) }
        details.present(meter: self, button: button, from: anchor)
    }

    private func showDetails(_ source: String, point: CGPoint = NSEvent.mouseLocation) {
        guard let button = statusItem?.button else {
            pendingDetails = point
            return
        }
        // An outside click on the widget also delivers a launch activity.
        // Do not interpret it a second time and reopen during dismissal.
        guard !details.showing, !details.suppressRepeat,
            let anchor = PanelPlacement.desktop(at: point)
        else { return }
        taps.notice("Details requested: \(source, privacy:.public)")
        Task { await SmartAlerts.shared.authorize(request: false) }
        details.present(meter: self, button: button, from: anchor)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDetails("reopen")
        return false
    }

    func application(_ app: NSApplication, willContinueUserActivityWithType type: String) -> Bool {
        true
    }

    func application(
        _ app: NSApplication, continue activity: NSUserActivity,
        restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard let action = RadarTap.route(activity) else {
            taps.notice("Unrecognized user activity")
            return false
        }
        follow(action)
        return true
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        if let url = urls.first, let action = RadarTap.route(url) { follow(action) }
    }

    private func follow(_ action: RadarTap) {
        switch action {
        case .showDetails: showDetails("widget")
        case .web(let url):
            let success = NSWorkspace.shared.open(url)
            taps.notice("Source link handed off: \(success, privacy: .public)")
        }
    }

    private func checkLoginItem() {
        let service = SMAppService.mainApp
        let logger = Logger(subsystem: "local.tfox.ResetRadar", category: "LoginItem")
        let requested = CommandLine.arguments.contains("--enable-login")
        // Only an explicit installation request may register the installed app.
        // Normal launches must respect subsequent changes in System Settings.
        let installed = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Reset Radar.app", isDirectory: true)
        let initial = service.status
        if requested, Bundle.main.bundleURL.path == installed.path,
            initial == .notRegistered || initial == .notFound
        {
            logger.notice("Registering login item")
            do {
                try service.register()
            } catch {
                let failure = error as NSError
                logger.error(
                    "Login item registration failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)"
                )
            }
        }
        let state: String
        switch service.status {
        case .enabled: state = "enabled"
        case .requiresApproval: state = "requiresApproval"
        case .notRegistered: state = "notRegistered"
        case .notFound: state = "notFound"
        @unknown default: state = "unknown"
        }
        logger.notice("Login item status: \(state, privacy: .public), requested: \(requested, privacy: .public)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        checkLoginItem()
        SmartAlerts.shared.start()
        if let bytes = try? Data(contentsOf: publicCache),
            let saved = try? JSONDecoder().decode(ForecastPoll.self, from: bytes)
        {
            poll = saved
        }
        values.forecast = poll.latest
        values.feed = poll.feed
        sealPacket()
        startBridge()
        publicMonitor = Task { await pollWebsite() }
        monitor = Task {
            var next = ContinuousClock.now
            while !Task.isCancelled {
                let started = ContinuousClock.now
                await check()
                // Anchor the cadence. Avoid catch-up bursts after sleep or a slow CLI.
                next += .seconds(60)
                if next < started + .seconds(50) || next <= ContinuousClock.now {
                    next = max(started + .seconds(60), ContinuousClock.now + .seconds(10))
                }
                do { try await Task.sleep(until: next, tolerance: .milliseconds(150), clock: .continuous) } catch {
                    return
                }
            }
        }
        WidgetCenter.shared.getCurrentConfigurations { result in
            if case .success(let list) = result {
                let installed = list.contains { $0.kind == "ResetRadarLarge" }
                log.notice("ResetRadarLarge configured=\(installed, privacy: .public)")
            }
        }
    }

    private func sealPacket() {
        if let key = QuotaLink.key { packet = (try? QuotaLink.packet(values, key: key)) ?? Data() }
    }

    private func savePublicState() throws {
        try FileManager.default.createDirectory(
            at: publicCache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(poll).write(to: publicCache, options: .atomic)
    }

    // One shared reservation for both public endpoints. The widget only reads loopback.
    private func pollWebsite() async {
        let logger = Logger(subsystem: "local.tfox.ResetRadar", category: "Forecast")
        let config = RadarStore.networkConfiguration()
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 22
        config.urlCache = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        while !Task.isCancelled {
            let now = Date()
            guard poll.reserve(at: now) else {
                do { try await Task.sleep(for: .seconds(min(3600, max(0.1, poll.next.timeIntervalSinceNow)))) } catch {
                    return
                }
                continue
            }
            let feed = poll.shouldFetchFeed(at: now)
            if feed { poll.lastFeedAttempt = now }
            do { try savePublicState() } catch {
                logger.error("Unable to reserve public poll")
                continue
            }
            var request = URLRequest(url: feed ? PublishedFeed.endpoint : PublishedForecast.endpoint)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(
                "ResetRadarWidget/1.0 (+https://github.com/Tibefox/ResetRadarWidget)", forHTTPHeaderField: "User-Agent")
            let name = feed ? "feed.zh" : "forecast"
            logger.notice("Public GET \(name, privacy:.public)")
            let response = try? await session.data(for: request)
            if Task.isCancelled { return }
            let http = response?.1 as? HTTPURLResponse
            poll.complete(data: response?.0, http: http, at: Date(), isFeed: feed)
            do { try savePublicState() } catch { logger.error("Public cache write failed") }
            let changed = values.forecast != poll.latest || values.feed?.posts != poll.feed?.posts
            if !feed, let data = response?.0, let forecast = poll.latest, forecast != values.forecast {
                SmartAlerts.shared.published(forecast, data: data, now: Date())
            }
            values.forecast = poll.latest
            values.feed = poll.feed
            sealPacket()
            logger.notice(
                "Public result \(name, privacy:.public) status=\(http?.statusCode ?? 0, privacy:.public) changed=\(changed, privacy:.public)"
            )
            if changed {
                WidgetCenter.shared.reloadTimelines(ofKind: "ResetRadarLarge")
                lastRequested = Date()
            }
        }
    }

    private func startBridge() {
        guard QuotaLink.key != nil else {
            log.error("Missing local transport key")
            return
        }
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: QuotaLink.host, port: QuotaLink.port)
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { state in
                if case .ready = state { log.notice("Quota bridge ready on loopback") }
                if case .failed = state { log.error("Local quota bridge failed") }
            }
            listener.newConnectionHandler = { [weak self] client in
                Task { @MainActor in
                    guard let self, case .hostPort(let host, _) = client.endpoint,
                        host == QuotaLink.host
                    else {
                        client.cancel()
                        return
                    }
                    client.start(queue: .main)
                    client.send(
                        content: self.packet, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in client.cancel() })
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { client.cancel() }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch { log.error("Unable to create local quota bridge") }
    }

    private func check() async {
        log.notice("Quota check started")
        let codex = Task.detached(priority: .utility) {
            MeterCLI.run("codex", arguments: ["app-server", "--stdio"], rpc: true).flatMap { Quota.codex($0) }
        }
        let agy = Task.detached(priority: .utility) {
            MeterCLI.run("agy", arguments: ["usage", "--json"], rpc: false).map { Quota.antigravity($0) } ?? [:]
        }
        let c = await codex.value
        let g = await agy.value
        let now = Date()
        SmartAlerts.shared.quotas(QuotaSet(codex: c, gemini: g["gemini"], claude: g["claude"]), now: now)
        var fresh = values.valid(at: now)
        if let c { fresh.codex = c }
        if !g.isEmpty {
            fresh.gemini = g["gemini"]
            fresh.claude = g["claude"]
        }
        let changed = fresh.displayKey != values.displayKey
        values = fresh
        sealPacket()
        log.notice(
            "Quota check completed codex=\(c != nil, privacy: .public) gemini=\(g["gemini"] != nil, privacy: .public) claude=\(g["claude"] != nil, privacy: .public)"
        )
        if first || changed || now.timeIntervalSince(lastRequested ?? .distantPast) >= 1800 {
            WidgetCenter.shared.reloadTimelines(ofKind: "ResetRadarLarge")
            first = false
            lastRequested = now
            log.notice("Requested quota timeline")
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        monitor?.cancel()
        publicMonitor?.cancel()
        listener?.cancel()
        WidgetCenter.shared.reloadTimelines(ofKind: "ResetRadarLarge")
    }
}

struct MeterPanel: View {
    @ObservedObject var meter: Meter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Tick the displayed countdown locally. Only Meter ever polls the data sources.
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            QuotaPanel(values: meter.values, now: tick.date)
        }
        .fixedSize(horizontal: true, vertical: true)
        .background(
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(white: 0.157), Color(white: 0.128)]
                    : [Color.white, Color(white: 0.981)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
    }
}

#if !RADAR_TAP_TEST
    @main struct RadarApp {
        @MainActor static func main() {
            let app = NSApplication.shared
            let meter = Meter()
            app.delegate = meter
            withExtendedLifetime(meter) { app.run() }
        }
    }
#endif
