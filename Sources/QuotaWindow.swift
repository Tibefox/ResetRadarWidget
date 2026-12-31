import OSLog
import QuartzCore
import SwiftUI

private final class FocusPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
}

private struct MeasuredHeight: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct PanelContent: View {
    let meter: Meter
    let resized: (CGFloat) -> Void
    var body: some View {
        MeterPanel(meter: meter)
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: MeasuredHeight.self, value: geometry.size.height)
                }
            )
            .onPreferenceChange(MeasuredHeight.self) { height in
                if height > 0 { DispatchQueue.main.async { resized(height) } }
            }
    }
}

struct PanelTravel {
    let dx, dy, scale: CGFloat
    init(_ edge: PanelPlacement.Edge, reduced: Bool) {
        if reduced {
            dx = 0
            dy = 0
            scale = 1
            return
        }
        switch edge {
        case .right: (dx, dy, scale) = (-150, 0, 0.925)
        case .left: (dx, dy, scale) = (150, 0, 0.925)
        case .below: (dx, dy, scale) = (0, 150, 0.925)
        case .above: (dx, dy, scale) = (0, -150, 0.925)
        case .inPlace: (dx, dy, scale) = (0, 0, 0.88)
        case .menu: (dx, dy, scale) = (0, 22, 0.96)
        }
    }
    var transform: CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1)
    }
}

@MainActor final class QuotaWindow: NSObject {
    private let log = Logger(subsystem: "local.tfox.ResetRadar", category: "Tap")
    private let panel = FocusPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    private let viewport = NSView()
    private let motion = NSView()
    private let scroll = NSScrollView()
    private var host: NSHostingView<PanelContent>?
    private var anchor: PanelPlacement.Anchor?
    private var placement: PanelPlacement?
    private var localMouse, globalMouse: Any?
    private var generation = 0
    private var closedAt = -Double.infinity
    private(set) var showing = false
    var suppressRepeat: Bool { ProcessInfo.processInfo.systemUptime - closedAt < 0.4 }
    private weak var button: NSStatusBarButton?

    override init() {
        super.init()
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.dismiss = { [weak self] in self?.hide("escape") }
        viewport.wantsLayer = true
        viewport.layer?.masksToBounds = true
        motion.wantsLayer = true
        motion.layer?.cornerRadius = 21
        motion.layer?.cornerCurve = .continuous
        motion.layer?.masksToBounds = true
        motion.layer?.borderWidth = 0.5
        motion.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        panel.contentView = viewport
        viewport.addSubview(motion)
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = false
        motion.addSubview(scroll)
        NotificationCenter.default.addObserver(
            self, selector: #selector(deactivate), name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(spaceChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.willSleepNotification, object: nil)
    }

    @objc private func deactivate() { hide("deactivate") }
    @objc private func spaceChanged() { hide("space") }

    func present(meter: Meter, button: NSStatusBarButton, from origin: PanelPlacement.Anchor) {
        if showing { return }
        self.button = button
        prepare(meter: meter, origin: origin)
        let id = generation
        let time = animate(open: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        watchOutsideClicks()
        let edge = placement?.edge.rawValue ?? "unknown"
        log.notice(
            "Details visible: \(self.panel.isVisible, privacy:.public) side=\(edge, privacy:.public) matched=\(origin.exact, privacy:.public)"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            guard let self, self.generation == id else { return }
            self.panel.invalidateShadow()
        }
    }

    private func prepare(meter: Meter, origin: PanelPlacement.Anchor) {
        generation += 1
        let id = generation
        showing = true
        anchor = origin
        placement = nil
        let content = PanelContent(meter: meter) { [weak self] height in
            guard let self, self.showing, self.generation == id else { return }
            self.layout(height)
        }
        let next = NSHostingView(rootView: content)
        let size = next.fittingSize
        next.sizingOptions = []
        host = next
        scroll.documentView = next
        layout(size.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        panel.ignoresMouseEvents = false
        viewport.layoutSubtreeIfNeeded()
    }

    private func layout(_ height: CGFloat) {
        guard let anchor, height > 0 else { return }
        let wanted = CGSize(width: 368, height: ceil(height))
        var next = anchor.layout(wanted, prefer: placement?.edge)
        if let placement, wanted.height > placement.frame.height,
            anchor.neighbors.contains(where: { $0.intersects(next.frame) })
        {
            next = placement
        }
        if placement == next && host?.frame.size == wanted { return }
        let revealing = wanted.height > (host?.frame.height ?? 0) + 65 && placement != nil
        placement = next
        panel.setFrame(next.frame, display: false)
        motion.frame = viewport.bounds
        scroll.frame = motion.bounds
        scroll.hasVerticalScroller = wanted.height > next.frame.height
        host?.frame = CGRect(origin: .zero, size: wanted)
        if scroll.hasVerticalScroller && revealing {
            host?.scrollToEndOfDocument(nil)
        } else if !scroll.hasVerticalScroller {
            scroll.contentView.scroll(to: .zero)
        }
        panel.invalidateShadow()
    }

    private func animate(open: Bool) -> Double {
        guard let layer = motion.layer, let placement else { return 0 }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let travel = PanelTravel(placement.edge, reduced: reduced)
        let span = reduced ? 0.1 : (open ? 0.32 : 0.22)
        let start = layer.presentation()
        let movement = CABasicAnimation(keyPath: "transform")
        movement.fromValue = NSValue(
            caTransform3D: open ? travel.transform : (start?.transform ?? CATransform3DIdentity))
        movement.toValue = NSValue(caTransform3D: open ? CATransform3DIdentity : travel.transform)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = open ? Float(0) : (start?.opacity ?? 1)
        fade.toValue = open ? Float(1) : Float(0)
        let group = CAAnimationGroup()
        movement.duration = span
        fade.duration = span
        group.duration = span
        group.animations = [movement, fade]
        group.timingFunction =
            open
            ? CAMediaTimingFunction(controlPoints: 0.22, 0.76, 0.24, 1.045)
            : CAMediaTimingFunction(controlPoints: 0.43, 0.04, 0.74, 0.58)
        group.isRemovedOnCompletion = open
        group.fillMode = .both
        layer.add(group, forKey: "quotaTransition")
        return span
    }

    func hide(_ reason: String) {
        guard showing else { return }
        showing = false
        closedAt = ProcessInfo.processInfo.systemUptime
        generation += 1
        let id = generation
        removeMonitors()
        panel.ignoresMouseEvents = true
        let duration = animate(open: false)
        log.notice("Closing details: \(reason, privacy:.public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.generation == id else { return }
            self.panel.orderOut(nil)
            self.motion.layer?.removeAnimation(forKey: "quotaTransition")
            self.scroll.documentView = nil
            self.host = nil
            self.placement = nil
            self.anchor = nil
            self.log.notice("Details hidden")
        }
    }

    private func watchOutsideClicks() {
        removeMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Only while open. No keyboard monitor outside this application.
        globalMouse = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.hide("outside")
        }
        localMouse = NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.hide("escape")
                    return nil
                }
            } else if event.window !== self.panel && event.window !== self.button?.window
                && event.window?.parent !== self.panel && !self.panel.frame.contains(NSEvent.mouseLocation)
            {
                self.hide("outside")
            }
            return event
        }
    }

    private func removeMonitors() {
        if let localMouse {
            NSEvent.removeMonitor(localMouse)
            self.localMouse = nil
        }
        if let globalMouse {
            NSEvent.removeMonitor(globalMouse)
            self.globalMouse = nil
        }
    }
}

#if RADAR_TAP_TEST
    extension QuotaWindow {
        func verifyOffscreen() {
            let sample = Meter()
            let q = Quota(weekly: Allowance(80), short: Allowance(45), checked: Date())
            sample.values = QuotaSet(codex: Quota(weekly: Allowance(22), checked: Date()), gemini: q, claude: q)
            let origin = PanelPlacement.Anchor(
                card: CGRect(x: 24, y: 415, width: 344, height: 344),
                visible: CGRect(x: 0, y: 0, width: 1300, height: 800))
            prepare(meter: sample, origin: origin)
            precondition(!panel.isVisible && showing && placement?.edge == .right)
            precondition(panel.frame.size == CGSize(width: 368, height: 397))
            precondition(scroll.frame.size == panel.frame.size && host?.frame.size == panel.frame.size)
            let open = animate(open: true)
            precondition(open > 0 && motion.layer?.animation(forKey: "quotaTransition") != nil)
            layout(528)
            precondition(panel.frame.height == 528 && scroll.frame.height == 528)
            panel.cancelOperation(nil)
            precondition(!showing && panel.ignoresMouseEvents && suppressRepeat)
            prepare(meter: sample, origin: origin)
            hide("outside")
            precondition(!showing && suppressRepeat)
            print("Native panel: 368x397, resize, transition, Esc, outside dismissal, re-open guard passed")
        }
    }
#endif
