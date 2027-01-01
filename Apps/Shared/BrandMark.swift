import SwiftUI

/// WristDeck's symbol: an open dial with a pointer leaving through the gap.
struct BrandMark: View {
    var ring: Color = .primary, pointer: Color = Color(red: 0.29, green: 0.5, blue: 1)
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                DialArc().stroke(ring, style: .init(lineWidth: s * 0.105, lineCap: .round)).padding(s * 0.08)
                PointerShape().fill(pointer)
            }.frame(width: s, height: s).position(x: g.size.width / 2, y: g.size.height / 2)
        }.accessibilityHidden(true)
    }
}
struct DialArc: Shape {
    func path(in r: CGRect) -> Path { Path { $0.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2, startAngle: .degrees(-6), endAngle: .degrees(-84), clockwise: false) } }
}
struct PointerShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        return Path { $0.move(to: p(0.90, 0.10)); $0.addLine(to: p(0.30, 0.38)); $0.addLine(to: p(0.53, 0.47)); $0.addLine(to: p(0.62, 0.70)); $0.closeSubpath() }
            .strokedPath(.init(lineWidth: r.width * 0.045, lineJoin: .round)).union(Path { $0.move(to: p(0.90, 0.10)); $0.addLine(to: p(0.30, 0.38)); $0.addLine(to: p(0.53, 0.47)); $0.addLine(to: p(0.62, 0.70)); $0.closeSubpath() })
    }
}
