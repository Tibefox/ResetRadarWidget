import AppKit

// All layout is in AppKit screen points (origin at the bottom left).
struct PanelPlacement: Equatable {
    enum Edge: String { case right, left, below, above, inPlace, menu }
    let frame: CGRect
    let edge: Edge
    static let gap: CGFloat = 12
    static let margin: CGFloat = 8

    struct Anchor {
        let card: CGRect
        let visible: CGRect
        var neighbors: [CGRect] = []
        var menu = false
        var exact = true

        func layout(_ size: CGSize, prefer: Edge? = nil) -> PanelPlacement {
            let safe = visible.insetBy(dx: margin, dy: margin)
            // A disclosure or a fresh quota bucket must never swap the side
            // of an already visible panel. Keep the near edge and scroll instead.
            var room = safe.height
            if prefer == .below { room = min(room, card.minY - gap - safe.minY) }
            if prefer == .above { room = min(room, safe.maxY - card.maxY - gap) }
            let w = min(size.width, safe.width)
            let h = min(size.height, max(1, room))
            func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect {
                let a = min(max(safe.minX, x.rounded()), safe.maxX - w)
                let b = min(max(safe.minY, y.rounded()), safe.maxY - h)
                return CGRect(x: a, y: b, width: w, height: h)
            }
            let x = card.midX - w / 2
            let y = card.midY - h / 2
            if menu { return PanelPlacement(frame: fit(x, card.minY - h - 5), edge: .menu) }
            func candidate(_ side: Edge) -> CGRect? {
                switch side {
                case .right where card.maxX + gap + w <= safe.maxX:
                    return fit(card.maxX + gap, y)
                case .left where card.minX - gap - w >= safe.minX:
                    return fit(card.minX - gap - w, y)
                case .below where card.minY - gap - h >= safe.minY:
                    return fit(x, card.minY - gap - h)
                case .above where card.maxY + gap + h <= safe.maxY:
                    return fit(x, card.maxY + gap)
                default: return nil
                }
            }
            if let prefer {
                if let frame = candidate(prefer) { return PanelPlacement(frame: frame, edge: prefer) }
                return PanelPlacement(frame: fit(x, y), edge: .inPlace)
            }
            for side in [Edge.right, .left, .below, .above] {
                guard let rect = candidate(side),
                    !neighbors.contains(where: { $0.intersects(rect) })
                else { continue }
                return PanelPlacement(frame: rect, edge: side)
            }
            return PanelPlacement(frame: fit(x, y), edge: .inPlace)
        }
    }

    static func appKitFrame(_ quartz: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: quartz.minX, y: primaryHeight - quartz.maxY, width: quartz.width, height: quartz.height)
    }

    // Large widgets have an 8 pt outer margin on the tested macOS desktop.
    // Do not infer identity from order, window titles or a stored desktop position.
    static func locate(point: CGPoint, visible: CGRect, frames: [CGRect]) -> Anchor {
        let candidates = frames.filter {
            abs($0.width - $0.height) <= 1 && [344.0, 360.0].contains(Double($0.width)) && $0.contains(point)
        }
        let center = candidates.min { a, b in
            hypot(a.midX - point.x, a.midY - point.y) < hypot(b.midX - point.x, b.midY - point.y)
        }
        if let outer = center {
            let pad = (outer.width - 344) / 2
            let card = outer.insetBy(dx: pad, dy: pad)
            let nearby = frames.compactMap { r -> CGRect? in
                guard !r.intersects(card), r.intersects(visible),
                    [180, 360, 720].contains(r.width), [180, 360, 720].contains(r.height)
                else { return nil }
                return r.insetBy(dx: 8, dy: 8)
            }
            return Anchor(card: card, visible: visible, neighbors: nearby)
        }
        // Some macOS releases group the desktop into a single window. Bias
        // the estimated card toward its upper quota area and constrain it.
        let w = min(344, visible.width)
        let h = min(344, visible.height)
        let x = max(visible.minX, min(point.x - w / 2, visible.maxX - w))
        let y = max(visible.minY, min(point.y - h + 82, visible.maxY - h))
        return Anchor(card: CGRect(x: x, y: y, width: w, height: h), visible: visible, exact: false)
    }

    @MainActor static func desktop(at point: CGPoint) -> Anchor? {
        guard let primary = NSScreen.screens.first else { return nil }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main ?? primary
        let pids = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").map(
                \.processIdentifier))
        // Only geometric data from Notification Center; never request window images.
        let info = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        let frames: [(CGRect, Bool)] = info.compactMap { row in
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                let fields = row[kCGWindowBounds as String] as? [String: Any],
                let r = CGRect(dictionaryRepresentation: fields as CFDictionary),
                (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                r.width <= 720, r.height <= 720
            else { return nil }
            return (
                appKitFrame(r, primaryHeight: primary.frame.height), row[kCGWindowIsOnscreen as String] as? Bool == true
            )
        }
        let current = frames.filter { $0.1 }.map(\.0)
        let match = locate(point: point, visible: screen.visibleFrame, frames: current)
        if match.exact { return match }
        // During Space transitions the correct desktop window can temporarily
        // be marked offscreen. Require the pointer to fall inside that frame.
        return locate(point: point, visible: screen.visibleFrame, frames: frames.map(\.0))
    }
}
