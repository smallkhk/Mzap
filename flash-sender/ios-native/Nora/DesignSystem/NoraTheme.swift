import SwiftUI

enum NoraTheme: String, CaseIterable, Identifiable {
    case lagoon, ember, circuit

    var id: Self { self }
    var name: String { rawValue.capitalized }
    var scheme: ColorScheme { self == .ember ? .dark : .light }
    var canvas: Color { color(0xD2FAF5, 0x161616, 0xFDF5E9) }
    var surface: Color { color(0xFAFEFE, 0x242424, 0xFFF9F0) }
    var key: Color { color(0xE8FAF8, 0x303031, 0xFFF9F0) }
    var ink: Color { color(0x003F38, 0xFAF9F6, 0x070704) }
    var muted: Color { color(0x307D73, 0xC6C3BE, 0x403D32) }
    var border: Color { color(0xABDEDA, 0x555354, 0x070704) }
    var accent: Color { color(0x00776A, 0xFF6300, 0xFDFA03) }
    var actionInk: Color { color(0xFFFFFF, 0x110A03, 0x070704) }
    var radius: CGFloat { self == .ember ? 10 : self == .circuit ? 16 : 18 }
    var isKeypad: Bool { self != .circuit }
    var outline: CGFloat { self == .circuit ? 2.5 : 0.75 }
    var titleSize: CGFloat { self == .circuit ? 66 : self == .ember ? 38 : 36 }
    var amountSize: CGFloat { self == .circuit ? 84 : self == .ember ? 75 : 68 }
    var reviewSize: CGFloat { self == .circuit ? 56 : self == .ember ? 64 : 55 }
    var reviewTitle: CGFloat { self == .circuit ? 39 : self == .ember ? 38 : 35 }

    func type(_ size: CGFloat, _ weight: Font.Weight = .bold, numbers: Bool = false) -> Font {
        var font = Font.system(size: size, weight: weight, design: self == .lagoon && numbers ? .rounded : .default)
        if self == .ember { font = font.width(.condensed) }
        return font
    }

    private func color(_ lagoon: UInt32, _ ember: UInt32, _ circuit: UInt32) -> Color {
        Color(noraHex: self == .lagoon ? lagoon : self == .ember ? ember : circuit)
    }
}

extension Color {
    init(noraHex value: UInt32) {
        self.init(red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

extension EnvironmentValues {
    @Entry var noraTheme: NoraTheme = .lagoon
}

struct ThemeBackground: View {
    let theme: NoraTheme

    var body: some View {
        Group {
            switch theme {
            case .lagoon:
                LinearGradient(stops: [
                    .init(color: Color(noraHex: 0xD2FAF5), location: 0),
                    .init(color: Color(noraHex: 0xB5F4EB), location: 0.35),
                    .init(color: Color(noraHex: 0xCEF9F4), location: 0.55),
                    .init(color: Color(noraHex: 0xDFFFF9), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            case .ember:
                RadialGradient(colors: [Color(noraHex: 0x303033), theme.canvas, Color(noraHex: 0x101011)],
                               center: .top, startRadius: 0, endRadius: 530)
            case .circuit:
                theme.canvas
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct Chamfer: InsettableShape {
    var corner: CGFloat = 12
    var insetAmount: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let c = max(0, min(corner - insetAmount, min(r.width, r.height) / 2))
        return Path { p in
            p.addLines([
                CGPoint(x: r.minX + c, y: r.minY), CGPoint(x: r.maxX - c, y: r.minY),
                CGPoint(x: r.maxX, y: r.minY + c), CGPoint(x: r.maxX, y: r.maxY - c),
                CGPoint(x: r.maxX - c, y: r.maxY), CGPoint(x: r.minX + c, y: r.maxY),
                CGPoint(x: r.minX, y: r.maxY - c), CGPoint(x: r.minX, y: r.minY + c)
            ])
            p.closeSubpath()
        }
    }
    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

struct ThemePlate: ViewModifier {
    let theme: NoraTheme
    let fill: Color
    var radius: CGFloat? = nil
    var outlined = true

    func body(content: Content) -> some View {
        content.background {
            if theme == .ember && radius == nil {
                Chamfer().fill(LinearGradient(colors: [fill, Color(noraHex: 0x19191A)],
                                              startPoint: .top, endPoint: .bottom))
                    .overlay { Chamfer().strokeBorder(theme.border, lineWidth: outlined ? theme.outline : 0) }
                    .shadow(color: .black.opacity(0.45), radius: 5, y: 3)
            } else {
                RoundedRectangle(cornerRadius: radius ?? theme.radius)
                    .fill(fill)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius ?? theme.radius)
                            .strokeBorder(theme.border, lineWidth: outlined ? theme.outline : 0)
                    }
                    .shadow(color: theme == .circuit ? .black : theme.accent.opacity(0.15),
                            radius: theme == .circuit ? 0 : 7, x: theme == .circuit ? 4 : 0, y: theme == .circuit ? 5 : 3)
            }
        }
    }
}

struct ThemePress: ButtonStyle {
    let theme: NoraTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.92 : 1)
            .offset(y: configuration.isPressed && theme == .circuit && !reduceMotion ? 2 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ThemeAction: View {
    let theme: NoraTheme
    let title: String
    let icon: String
    var review = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if review { Image(systemName: icon).font(.system(size: 24, weight: .semibold)) }
                Text(title).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                if !review { Image(systemName: icon).font(.system(size: 23, weight: .semibold)) }
            }
            .font(theme.type(theme == .circuit ? 22 : 19, theme == .circuit ? .heavy : .bold))
            .padding(.horizontal, 15).padding(.vertical, 8)
            .frame(minHeight: review ? (theme == .circuit ? 70 : 58) : theme == .circuit ? 69 : theme == .ember ? 55 : 49)
            .foregroundStyle(theme == .ember && !review ? theme.accent : theme.actionInk)
            .background { background }
        }
        .buttonStyle(ThemePress(theme: theme))
    }

    @ViewBuilder private var background: some View {
        switch theme {
        case .lagoon:
            RoundedRectangle(cornerRadius: review ? 25 : 21)
                .fill(LinearGradient(colors: [Color(noraHex: 0x058776), Color(noraHex: 0x006359)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay { RoundedRectangle(cornerRadius: review ? 25 : 21).strokeBorder(.white.opacity(0.36)) }
                .shadow(color: theme.accent.opacity(0.19), radius: 9, y: 4)
        case .ember:
            Chamfer().fill(review ? theme.accent : theme.surface)
                .overlay { Chamfer().strokeBorder(theme.accent, lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.5), radius: 6, y: 4)
        case .circuit:
            RoundedRectangle(cornerRadius: 16).fill(theme.accent)
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.black, lineWidth: 2.5) }
                .shadow(color: .black, radius: 0, x: 4, y: 5)
        }
    }
}

struct EmberConfirmTrack: View {
    let title: String
    let disabled: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var travel: CGFloat = 0
    @State private var fired = false

    var body: some View {
        GeometryReader { geometry in
            let span = max(1, geometry.size.width - 84 - 14)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 28)
                    .fill(LinearGradient(colors: [Color(noraHex: 0xFF9C21), Color(noraHex: 0xFF5700)],
                                         startPoint: .top, endPoint: .bottom))
                    .padding(2)
                RoundedRectangle(cornerRadius: 28).strokeBorder(Color(noraHex: 0xC53B00), lineWidth: 2)
                Text(title.uppercased()).font(NoraTheme.ember.type(22, .heavy)).foregroundStyle(.black)
                    .minimumScaleFactor(0.72)
                    .padding(.leading, 92).padding(.trailing, 12).frame(maxWidth: .infinity)
                ZStack {
                    Chamfer().fill(Color(noraHex: 0x262221))
                        .overlay { Chamfer().strokeBorder(Color(noraHex: 0xA86936)) }
                    HStack(spacing: -1) {
                        ForEach(0..<3) { _ in Image(systemName: "chevron.forward").font(.subheadline.weight(.bold)) }
                    }.foregroundStyle(Color(noraHex: 0xFFD5B0))
                }
                .frame(width: 84, height: 53).padding(.leading, 7)
                .offset(x: min(span, max(0, travel)))
                .gesture(DragGesture(minimumDistance: 10)
                    .updating($travel) { value, state, _ in
                        if !disabled && !fired { state = value.translation.width }
                    }
                    .onEnded { value in
                        guard !disabled, !fired, value.translation.width >= span * 0.9 else { return }
                        fired = true
                        action()
                    })
            }
        }
        .frame(height: 70)
        .opacity(disabled ? 0.55 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: travel)
        .accessibilityHidden(true)
        .overlay(alignment: .trailing) {
            Button(action: action) {
                Image(systemName: "faceid").font(.caption.weight(.bold))
                    .foregroundStyle(.black).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .disabled(disabled || fired)
        }
        .onChange(of: disabled) { _, value in if !value { fired = false } }
    }
}

struct ThemeThumbnail: View {
    let theme: NoraTheme
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(theme.canvas)
            switch theme {
            case .lagoon: ThemeArtwork(kind: .lagoon(review: false))
            case .ember: ThemeArtwork(kind: .dial)
            case .circuit: ThemeArtwork(kind: .sticker)
            }
        }
        .frame(width: 74, height: 46)
        .clipShape(.rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border, lineWidth: theme.outline) }
        .accessibilityHidden(true)
    }
}
