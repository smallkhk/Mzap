import SwiftUI
import UIKit

enum NoraColor {
    static let canvas = adaptive(0x141914, 0xF6F3EB)
    static let surface = adaptive(0x202620, 0xFFFFFF)
    static let text = adaptive(0xF5F7FF, 0x222720)
    static let muted = adaptive(0xC1C9BB, 0x575D53)
    static let border = adaptive(0x414A40, 0xDDDCD2)
    static let action = adaptive(0xC7D6A6, 0x283E30)
    static let actionText = adaptive(0x141914, 0xFFFFFF)
    static let tron = adaptive(0xFF9C9C, 0x9F3829)

    private static func adaptive(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

struct NoraPulse: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0.18, 0.78), (0.18, 0.23), (0.37, 0.41), (0.46, 0.34),
                                            (0.55, 0.63), (0.63, 0.55), (0.80, 0.78), (0.80, 0.23)]
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
        return path
    }
}

struct NoraMark: View {
    var size: CGFloat = 52
    var body: some View {
        NoraPulse().stroke(NoraColor.action, style: .init(lineWidth: size * 0.075, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct NoraButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(NoraColor.actionText)
            .background(NoraColor.action.opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.48),
                        in: RoundedRectangle(cornerRadius: 14))
    }
}

extension View {
    func noraCard() -> some View {
        self.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoraColor.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(NoraColor.border).allowsHitTesting(false) }
    }
}

struct EnvironmentBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(NoraColor.text)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .overlay { Capsule().strokeBorder(NoraColor.border) }
    }
}

struct AddressDetail: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(NoraColor.muted)
            Text(value).font(.body.monospaced()).textSelection(.enabled)
                .accessibilityLabel("\(title), \(value)")
        }
    }
}
