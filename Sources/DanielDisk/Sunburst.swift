import SwiftUI

struct Segment {
    let node: Node
    let depth: Int        // 1 = innermost ring
    let start: Double     // radians, 0 = 12 o'clock, clockwise
    let end: Double
    let color: Color
}

enum SunburstLayout {
    static let rings = 5
    static let minSpan = 0.004 // radians; thinner slices are skipped

    static func build(from focus: Node) -> [Segment] {
        var out: [Segment] = []
        out.reserveCapacity(2048)
        recurse(focus, depth: 1, start: 0, end: 2 * .pi, hue: nil, into: &out)
        return out
    }

    static func color(for node: Node, hue: Double, depth: Int) -> Color {
        if node.isAggregate { return Color(white: 0.55 - Double(depth) * 0.03) }
        if !node.isDirectory {
            return Color(hue: hue, saturation: 0.22, brightness: 0.82 - Double(depth) * 0.03)
        }
        return Color(hue: hue,
                     saturation: max(0.35, 0.78 - Double(depth - 1) * 0.09),
                     brightness: min(1.0, 0.86 + Double(depth - 1) * 0.03))
    }

    private static func recurse(_ node: Node, depth: Int, start: Double, end: Double,
                                hue parentHue: Double?, into out: inout [Segment]) {
        guard depth <= rings, node.size > 0 else { return }
        let total = Double(node.size)
        var a = start
        for child in node.children {
            let span = (end - start) * Double(child.size) / total
            defer { a += span }
            if span < minSpan || child.size <= 0 { continue }
            let mid = (a + span / 2) / (2 * .pi)
            // Top level spreads the spectrum by position; deeper rings drift slightly around their parent's hue.
            let hue: Double = parentHue.map { ($0 + (mid - 0.5) * 0.06 + 1).truncatingRemainder(dividingBy: 1) } ?? (0.58 + mid * 0.85).truncatingRemainder(dividingBy: 1)
            out.append(Segment(node: child, depth: depth, start: a, end: a + span,
                               color: color(for: child, hue: hue, depth: depth)))
            if child.isDirectory && !child.children.isEmpty {
                recurse(child, depth: depth + 1, start: a, end: a + span, hue: hue, into: &out)
            }
        }
    }
}

struct SunburstView: View {
    @ObservedObject var model: AppModel
    let focus: Node
    let segments: [Segment]

    @State private var hoverIndex: Int?

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let outerR = side / 2 - 10
            let innerR = outerR * 0.24
            let ring = (outerR - innerR) / Double(SunburstLayout.rings)

            ZStack {
                Canvas { ctx, _ in
                    for (i, s) in segments.enumerated() {
                        let r0 = innerR + ring * Double(s.depth - 1)
                        let r1 = r0 + ring - 1.2
                        let path = Self.wedge(center: center, r0: r0, r1: r1, a0: s.start, a1: s.end)
                        let highlighted = hoverIndex == i || (model.hovered === s.node && hoverIndex == nil)
                        ctx.fill(path, with: .color(highlighted ? s.color.opacity(0.55) : s.color))
                        if highlighted {
                            ctx.stroke(path, with: .color(.white), lineWidth: 2)
                        }
                    }
                    let hub = Path(ellipseIn: CGRect(x: center.x - innerR + 2, y: center.y - innerR + 2,
                                                     width: (innerR - 2) * 2, height: (innerR - 2) * 2))
                    ctx.fill(hub, with: .color(Color(nsColor: .controlBackgroundColor)))
                    ctx.stroke(hub, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                }

                hubLabel
                    .frame(width: innerR * 1.6)
                    .position(center)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let idx = hitTest(p, center: center, innerR: innerR, ring: ring, outerR: outerR)
                    if idx != hoverIndex {
                        hoverIndex = idx
                        model.hovered = idx.map { segments[$0].node }
                    }
                case .ended:
                    hoverIndex = nil
                    model.hovered = nil
                }
            }
            .gesture(SpatialTapGesture().onEnded { v in
                let d = hypot(v.location.x - center.x, v.location.y - center.y)
                if d < innerR {
                    model.goUp()
                } else if let i = hitTest(v.location, center: center, innerR: innerR, ring: ring, outerR: outerR) {
                    let n = segments[i].node
                    if n.isDirectory { model.drill(into: n) } else { model.quickLook(n) }
                }
            })
            .contextMenu {
                if let h = model.hovered, !h.isAggregate {
                    NodeMenu(model: model, node: h)
                }
            }
        }
        .onChange(of: focus.id) { _, _ in hoverIndex = nil }
    }

    private var hubLabel: some View {
        let n = model.hovered ?? focus
        return VStack(spacing: 2) {
            Text(n.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(Fmt.bytes(n.size))
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
            if n === focus, focus.parent != nil {
                Text("click to go up").font(.caption2).foregroundStyle(.secondary)
            } else if n.fileCount > 1 {
                Text("\(Fmt.count(n.fileCount)) files").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func hitTest(_ p: CGPoint, center: CGPoint, innerR: Double, ring: Double, outerR: Double) -> Int? {
        let dx = p.x - center.x, dy = p.y - center.y
        let d = hypot(dx, dy)
        guard d >= innerR, d <= outerR else { return nil }
        let depth = Int((d - innerR) / ring) + 1
        var angle = atan2(dy, dx) + .pi / 2 // screen y points down, so this runs clockwise from 12 o'clock
        if angle < 0 { angle += 2 * .pi }
        return segments.firstIndex { $0.depth == depth && angle >= $0.start && angle < $0.end }
    }

    static func wedge(center c: CGPoint, r0: Double, r1: Double, a0: Double, a1: Double) -> Path {
        func pt(_ r: Double, _ a: Double) -> CGPoint {
            let t = a - .pi / 2
            return CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
        }
        let steps = max(2, Int((a1 - a0) * r1 / 3))
        var p = Path()
        p.move(to: pt(r1, a0))
        for i in 1...steps { p.addLine(to: pt(r1, a0 + (a1 - a0) * Double(i) / Double(steps))) }
        for i in stride(from: steps, through: 0, by: -1) {
            p.addLine(to: pt(r0, a0 + (a1 - a0) * Double(i) / Double(steps)))
        }
        p.closeSubpath()
        return p
    }
}

struct NodeMenu: View {
    @ObservedObject var model: AppModel
    let node: Node

    var body: some View {
        if node.isDirectory && !node.children.isEmpty {
            Button("Open") { model.drill(into: node) }
        }
        Button("Reveal in Finder") { model.reveal(node) }
        if !node.isAggregate {
            Button("Quick Look") { model.quickLook(node) }
        }
        Button("Copy Path") { model.copyPath(node) }
        if node.canCollect {
            Divider()
            if model.isCollected(node) {
                Button("Remove from Collector") { model.uncollect(node) }
            } else {
                Button("Add to Collector") { model.collect(node) }
            }
        }
    }
}
