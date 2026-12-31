import SwiftUI

@MainActor enum PanelChecks {
    static func verify() {
        typealias A = PanelPlacement.Anchor
        let size = CGSize(width: 368, height: 397)
        func sample(_ width: CGFloat, _ height: CGFloat, _ x: CGFloat, _ y: CGFloat) -> A {
            A(
                card: CGRect(x: x, y: y, width: 344, height: 344),
                visible: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let right = sample(1500, 900, 16, 510)
        let left = sample(1500, 900, 1100, 510)
        let down = sample(710, 920, 130, 525)
        let up = sample(710, 920, 130, 10)
        let center = sample(680, 750, 134, 152)
        let normal = right.layout(size)
        precondition(normal.edge == .right && normal.frame.minX - right.card.maxX == 12)
        precondition(left.layout(size).edge == .left && left.card.minX - left.layout(size).frame.maxX == 12)
        precondition(down.layout(size).edge == .below && down.card.minY - down.layout(size).frame.maxY == 12)
        precondition(up.layout(size).edge == .above && up.layout(size).frame.minY - up.card.maxY == 12)
        precondition(center.layout(size).edge == .inPlace && center.layout(size).frame.midX == center.card.midX)
        var other = right
        other.neighbors = [normal.frame]
        precondition(other.layout(size).edge == .inPlace)  // even a corner would overlap
        other.neighbors = [right.card.offsetBy(dx: 360, dy: 0)]
        precondition(other.layout(size).edge == .below)
        var menu = left
        menu.menu = true
        precondition(menu.layout(size).edge == .menu)
        let secondary = PanelPlacement.appKitFrame(
            CGRect(x: -1300, y: -250, width: 360, height: 360), primaryHeight: 982)
        precondition(secondary == CGRect(x: -1300, y: 872, width: 360, height: 360))
        let frame = CGRect(x: 364, y: 568, width: 360, height: 360)
        let nearby = CGRect(x: 904, y: 568, width: 360, height: 360)
        let screen = CGRect(x: 0, y: 64, width: 1500, height: 880)
        for r in [frame, nearby] {
            let origin = PanelPlacement.locate(
                point: CGPoint(x: r.midX, y: r.maxY - 67), visible: screen, frames: [frame, nearby])
            precondition(origin.exact && origin.card == r.insetBy(dx: 8, dy: 8))
            precondition(origin.layout(size).edge == .below)
            let zoom = origin.layout(CGSize(width: 368, height: 528))
            precondition(screen.contains(zoom.frame) && zoom.edge == .inPlace)
            let expanded = origin.layout(CGSize(width: 368, height: 528), prefer: .below)
            precondition(expanded.edge == .below && expanded.frame.height < 528 && screen.contains(expanded.frame))
            precondition(origin.layout(size, prefer: .inPlace).edge == .inPlace)
        }
        let guess = PanelPlacement.locate(point: CGPoint(x: 2, y: 124), visible: screen, frames: [])
        precondition(!guess.exact && screen.contains(guess.card))
        var combinations = 0
        for w in [620, 900, 1200, 1512, 2000] {
            for h in [430, 560, 760, 886, 1400] {
                for x in 0...8 {
                    for y in 0...8 {
                        for panelHeight in [343, 397, 424, 528, 555] {
                            let visible = CGRect(x: -w, y: -220, width: w, height: h)
                            let card = CGRect(
                                x: -w + (w - 344) * x / 8, y: -220 + (h - 344) * y / 8, width: 344, height: 344)
                            let origin = A(card: card, visible: visible)
                            let p = origin.layout(CGSize(width: 368, height: panelHeight))
                            precondition(visible.insetBy(dx: 8, dy: 8).contains(p.frame))
                            if p.edge != .inPlace { precondition(!p.frame.intersects(card.insetBy(dx: -11, dy: -11))) }
                            combinations += 1
                        }
                    }
                }
            }
        }
        for edge: PanelPlacement.Edge in [.right, .left, .above, .below, .inPlace, .menu] {
            let regular = PanelTravel(edge, reduced: false)
            let reduced = PanelTravel(edge, reduced: true)
            precondition(regular.scale < 1 && reduced.scale == 1 && reduced.dx == 0 && reduced.dy == 0)
        }
        precondition(PanelTravel(.right, reduced: false).dx < 0 && PanelTravel(.left, reduced: false).dx > 0)
        precondition(PanelTravel(.above, reduced: false).dy < 0 && PanelTravel(.below, reduced: false).dy > 0)
        print(
            "Placement passed: 5 directions, menu, neighbors, display conversion, reduced motion, \(combinations) layout cases"
        )
    }
}
