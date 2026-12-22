import SwiftUI

struct TronGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let vertices: [(CGFloat, CGFloat)] = [(0.07, 0.06), (0.77, 0.19), (0.95, 0.38), (0.37, 0.95), (0.43, 0.35)]
        let p = vertices.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) }
        return Path {
            $0.addLines([p[0], p[1], p[2], p[3], p[0], p[4], p[1]])
            $0.move(to: p[3]); $0.addLines([p[3], p[4], p[2]])
        }
    }
}

struct FoldedN: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0.03, 0.89), (0.27, 0.11), (0.49, 0.11), (0.62, 0.49),
            (0.76, 0.11), (0.97, 0.11), (0.72, 0.89), (0.50, 0.89), (0.37, 0.51), (0.23, 0.89)]
        return Path {
            $0.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
            $0.closeSubpath()
        }
    }
}

struct ThemeMark: View {
    let theme: NoraTheme
    var body: some View {
        FoldedN()
            .fill(LinearGradient(colors: [theme == .lagoon ? Color(noraHex: 0x15E5A8) : theme.accent,
                                          theme == .lagoon ? Color(noraHex: 0x00896E) : theme == .ember ? Color(noraHex: 0xFF9C21) : theme.accent],
                                 startPoint: .bottomLeading, endPoint: .topTrailing))
            .overlay { if theme == .circuit { FoldedN().stroke(.black, lineWidth: 2) } }
            .shadow(color: theme == .circuit ? .black : theme.accent.opacity(0.25),
                    radius: theme == .circuit ? 0 : 4, x: theme == .circuit ? 2 : 0, y: 2)
            .accessibilityHidden(true)
    }
}

struct ThemeArtwork: View {
    enum Kind {
        case lagoon(review: Bool), dial, route, sticker, coin(tron: Bool)
    }
    let kind: Kind

    var body: some View {
        Canvas { context, size in
            switch kind {
            case .lagoon(let review): lagoon(context, size, review)
            case .dial: dial(context, size)
            case .route: route(context, size)
            case .sticker: sticker(context, size)
            case .coin(let tron): coin(context, size, tron)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func polygon(_ points: [CGPoint]) -> Path {
        Path { p in p.addLines(points); p.closeSubpath() }
    }

    private func lagoon(_ ctx: GraphicsContext, _ s: CGSize, _ review: Bool) {
        for index in 0..<3 {
            let offset = CGFloat(index) * 19
            let y = s.height * 0.52 + offset
            let wave = Path { p in
                p.move(to: CGPoint(x: 0, y: y))
                p.addCurve(to: CGPoint(x: s.width, y: y - 8),
                           control1: CGPoint(x: s.width * 0.39, y: y - 69 + 25 * CGFloat(index)),
                           control2: CGPoint(x: s.width * 0.58, y: y + 101 - 31 * CGFloat(index)))
                p.addLine(to: CGPoint(x: s.width, y: s.height))
                p.addLine(to: CGPoint(x: 0, y: s.height))
                p.closeSubpath()
            }
            let colors: [Color] = [Color(noraHex: 0x1FB5A7).opacity(index == 0 ? 0.48 : 0.23), .clear]
            ctx.fill(wave, with: .linearGradient(.init(colors: colors), startPoint: CGPoint(x: 0, y: y - 42),
                                                 endPoint: CGPoint(x: 0, y: s.height)))
        }
        if review {
            let trail = Path { p in
                p.move(to: CGPoint(x: s.width * 0.04, y: s.height * 0.9))
                p.addCurve(to: CGPoint(x: s.width * 0.44, y: s.height * 0.48),
                           control1: CGPoint(x: s.width * 0.15, y: s.height * 0.58),
                           control2: CGPoint(x: s.width * 0.44, y: s.height * 0.83))
                p.addCurve(to: CGPoint(x: s.width * 0.37, y: s.height * 0.55),
                           control1: CGPoint(x: s.width * 0.42, y: s.height * 0.23),
                           control2: CGPoint(x: s.width * 0.27, y: s.height * 0.51))
                p.addQuadCurve(to: CGPoint(x: s.width * 0.65, y: s.height * 0.44),
                               control: CGPoint(x: s.width * 0.49, y: s.height * 0.71))
            }
            ctx.stroke(trail, with: .color(.white.opacity(0.92)), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 7]))
        }
        let w = s.width * (review ? 0.37 : 0.61)
        let h = min(s.height * (review ? 0.57 : 0.91), w * 0.64)
        let origin = CGPoint(x: s.width * (review ? 0.59 : 0.25), y: review ? 8 : 1)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + w * x, y: origin.y + h * y) }
        let tip = p(1, 0), left = p(0, 0.46), heel = p(0.30, 0.99), fold = p(0.28, 0.59), wing = p(0.65, 0.94)
        var shadow = ctx
        shadow.addFilter(.blur(radius: 9))
        shadow.fill(Path(ellipseIn: CGRect(x: origin.x + w * 0.2, y: origin.y + h * 0.88,
                                          width: w * 0.70, height: h * 0.18)), with: .color(Color(noraHex: 0x006E60).opacity(0.36)))
        let facets = [
            ([left, tip, fold], [0xE6FFFC, 0x24E9B6, 0x009F82]),
            ([fold, tip, heel], [0x00896E, 0x007F65, 0x91FFE4]),
            ([heel, tip, wing], [0xB8FFF1, 0x00CDA0, 0x007A68]),
            ([p(0.36, 0.73), tip, wing], [0x32D8B5, 0xA7FFF1, 0x00A885])
        ] as [([CGPoint], [UInt32])]
        for (vertices, colors) in facets {
            let shape = polygon(vertices)
            ctx.fill(shape, with: .linearGradient(.init(colors: colors.map { Color(noraHex: $0) }),
                                                   startPoint: p(0, 0.22), endPoint: p(0.61, 1)))
            ctx.stroke(shape, with: .color(.white.opacity(0.65)), lineWidth: 0.9)
        }
    }

    private func dial(_ ctx: GraphicsContext, _ s: CGSize) {
        let r = min(s.width, s.height) * 0.48
        let center = CGPoint(x: s.width / 2, y: s.height / 2)
        func circle(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        func point(_ a: Double, _ radius: CGFloat) -> CGPoint {
            CGPoint(x: center.x + CGFloat(Foundation.cos(a)) * radius, y: center.y + CGFloat(Foundation.sin(a)) * radius)
        }
        let bracket = Chamfer(corner: r * 0.26).path(in: CGRect(x: 4, y: s.height * 0.1, width: s.width - 8, height: s.height * 0.80))
        ctx.fill(bracket, with: .linearGradient(.init(colors: [Color(noraHex: 0x303032), Color(noraHex: 0x181819)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: s.width, y: s.height)))
        ctx.stroke(bracket, with: .color(Color(noraHex: 0x585859)), lineWidth: 0.75)
        var shadow = ctx
        shadow.addFilter(.blur(radius: 6))
        shadow.fill(circle(r), with: .color(.black))
        ctx.fill(circle(r), with: .linearGradient(.init(colors: [Color(noraHex: 0x636363), Color(noraHex: 0x151515), Color(noraHex: 0x373737)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: s.width, y: s.height)))
        ctx.fill(circle(r * 0.94), with: .color(Color(noraHex: 0x101010)))
        ctx.stroke(circle(r * 0.935), with: .color(.white.opacity(0.17)), lineWidth: 0.8)
        for i in 0..<120 {
            let angle = Double(i) * .pi / 60 - .pi / 2
            let length: CGFloat = i.isMultiple(of: 10) ? 0.11 : i.isMultiple(of: 5) ? 0.075 : 0.045
            let tick = Path { p in
                p.move(to: point(angle, r * 0.89)); p.addLine(to: point(angle, r * (0.89 - length)))
            }
            ctx.stroke(tick, with: .color(i.isMultiple(of: 15) ? NoraTheme.ember.accent : .white.opacity(0.63)),
                       lineWidth: i.isMultiple(of: 15) ? 1.75 : 0.7)
        }
        let arc = Path { $0.addArc(center: center, radius: r * 0.90, startAngle: .degrees(-89), endAngle: .degrees(-2), clockwise: false) }
        var glow = ctx
        glow.addFilter(.blur(radius: 4))
        glow.stroke(arc, with: .color(NoraTheme.ember.accent), lineWidth: 11)
        ctx.stroke(arc, with: .linearGradient(.init(colors: [Color(noraHex: 0xFF9C21), NoraTheme.ember.accent]),
                                             startPoint: point(-.pi / 2, r), endPoint: point(0, r)), lineWidth: max(2, r * 0.066))
        ctx.fill(polygon([point(-1.64, r * 1.03), point(-1.50, r * 1.03), point(-.pi / 2, r * 0.91)]),
                 with: .color(NoraTheme.ember.accent))
        for x in [s.width * 0.12, s.width * 0.88] {
            for y in [s.height * 0.15, s.height * 0.85] {
                let screw = Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                ctx.fill(screw, with: .color(.black))
                ctx.stroke(screw, with: .color(.white.opacity(0.32)), lineWidth: 0.8)
            }
        }
    }

    private func route(_ ctx: GraphicsContext, _ s: CGSize) {
        for i in 0..<8 {
            let dx = CGFloat(i) * 7
            let hatch = Path { p in
                p.move(to: CGPoint(x: dx, y: s.height * 0.67))
                p.addLine(to: CGPoint(x: dx + s.width * 0.23, y: 0))
            }
            ctx.stroke(hatch, with: .color(.black.opacity(0.55)), lineWidth: 2)
        }
        let from = CGPoint(x: s.width * 0.17, y: s.height * 0.75)
        let to = CGPoint(x: s.width * 0.86, y: s.height * 0.16)
        let trace = Path { p in
            p.move(to: from)
            p.addQuadCurve(to: CGPoint(x: s.width * 0.30, y: s.height * 0.67), control: CGPoint(x: s.width * 0.23, y: s.height * 0.66))
            p.addLine(to: CGPoint(x: s.width * 0.42, y: s.height * 0.67))
            p.addCurve(to: CGPoint(x: s.width * 0.62, y: s.height * 0.28),
                       control1: CGPoint(x: s.width * 0.50, y: s.height * 0.68),
                       control2: CGPoint(x: s.width * 0.53, y: s.height * 0.28))
            p.addLine(to: CGPoint(x: s.width * 0.75, y: s.height * 0.28))
            p.addQuadCurve(to: to, control: CGPoint(x: s.width * 0.82, y: s.height * 0.28))
        }
        var glow = ctx
        glow.addFilter(.blur(radius: 5))
        glow.stroke(trace, with: .color(NoraTheme.ember.accent), lineWidth: 5)
        ctx.stroke(trace, with: .color(NoraTheme.ember.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        for point in [from, to] {
            let ring = Path(ellipseIn: CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16))
            ctx.fill(ring, with: .color(NoraTheme.ember.canvas))
            ctx.stroke(ring, with: .color(NoraTheme.ember.accent), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)),
                     with: .color(Color(noraHex: 0xFFA221)))
        }
    }

    private func sticker(_ ctx: GraphicsContext, _ s: CGSize) {
        var tilted = ctx
        tilted.translateBy(x: s.width * 0.56, y: s.height * 0.51)
        tilted.rotate(by: .degrees(-9))
        let r = CGRect(x: -s.width * 0.32, y: -s.height * 0.38, width: s.width * 0.69, height: s.height * 0.75)
        let mark = FoldedN().path(in: r)
        tilted.stroke(mark, with: .color(NoraTheme.circuit.ink), style: StrokeStyle(lineWidth: 11, lineJoin: .round))
        tilted.stroke(mark, with: .color(.white), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
        tilted.stroke(mark, with: .color(.black), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        tilted.fill(mark, with: .color(NoraTheme.circuit.accent))
        rays(ctx, s, x: 0.12)
    }

    private func coin(_ ctx: GraphicsContext, _ s: CGSize, _ tron: Bool) {
        var tilted = ctx
        tilted.translateBy(x: s.width * 0.54, y: s.height * 0.51)
        tilted.rotate(by: .degrees(-36))
        let w = min(s.width * 0.55, s.height * 1.28)
        let h = w * 0.55
        let r = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        tilted.fill(Path(ellipseIn: r.offsetBy(dx: 1, dy: 13)), with: .color(.black))
        tilted.fill(Path(ellipseIn: r.offsetBy(dx: 0, dy: 6)), with: .color(Color(noraHex: 0xFBEF01)))
        tilted.stroke(Path(ellipseIn: r.offsetBy(dx: 0, dy: 6)), with: .color(.black), lineWidth: 3)
        tilted.fill(Path(ellipseIn: r), with: .color(NoraTheme.circuit.accent))
        tilted.stroke(Path(ellipseIn: r), with: .color(.black), lineWidth: 3)
        let glyphRect = r.insetBy(dx: w * 0.28, dy: h * 0.17)
        if tron {
            tilted.stroke(TronGlyph().path(in: glyphRect), with: .color(Color(noraHex: 0xEF1427)), lineWidth: 3.3)
        } else {
            tilted.fill(FoldedN().path(in: glyphRect), with: .color(.black))
        }
        rays(ctx, s, x: 0.26)
    }

    private func rays(_ ctx: GraphicsContext, _ s: CGSize, x: CGFloat) {
        for index in 0..<3 {
            let y = s.height * (0.23 + CGFloat(index) * 0.11)
            let d = CGFloat(3 - index) * 3
            let ray = polygon([CGPoint(x: s.width * x, y: y),
                               CGPoint(x: s.width * x - 14 - d, y: y - d),
                               CGPoint(x: s.width * x - 9 - d, y: y - 7 - d)])
            ctx.fill(ray, with: .color(.black))
        }
    }
}
