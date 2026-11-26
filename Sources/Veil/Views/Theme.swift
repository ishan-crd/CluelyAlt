import SwiftUI

enum Theme {
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.10)
    static let stroke = Color.white.opacity(0.16)
    static let accent = Color(red: 0.55, green: 0.72, blue: 1.0)
    static let me = Color(red: 0.55, green: 0.86, blue: 0.70)
    static let them = Color(red: 0.62, green: 0.74, blue: 1.0)
    static let danger = Color(red: 1.0, green: 0.45, blue: 0.45)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}

/// Smoky dark Liquid Glass card with a soft hairline border — the Veil look.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 22
    @ObservedObject private var settings = Settings.shared

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Color.black.opacity(0.18 + settings.panelOpacity * 0.5)))
            .glassEffect(.regular, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}

extension View {
    func glassCard(radius: CGFloat = 22) -> some View { modifier(GlassCard(radius: radius)) }
}

/// Small keyboard key cap, like ⌘ and ↵ in Cluely's bar.
struct KeyCap: View {
    let symbol: String
    var body: some View {
        Text(symbol)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.secondary)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, symbol.count > 1 ? 4 : 0)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 0.8))
    }
}

struct Shortcut: View {
    let keys: [String]
    var body: some View { HStack(spacing: 4) { ForEach(keys, id: \.self) { KeyCap(symbol: $0) } } }
}

/// Plain button with a soft hover highlight.
struct HoverButtonStyle: ButtonStyle {
    var radius: CGFloat = 10
    var padding: EdgeInsets = EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, radius: radius, padding: padding)
    }
    private struct HoverBody: View {
        let configuration: Configuration
        let radius: CGFloat
        let padding: EdgeInsets
        @State private var hovering = false
        var body: some View {
            configuration.label
                .padding(padding)
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.white.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.09 : 0)))
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

struct IconButton: View {
    let systemName: String
    var help: String = ""
    var size: CGFloat = 15
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 26, height: 26)
        }
        .buttonStyle(HoverButtonStyle(radius: 8, padding: EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2)))
        .help(help)
    }
}

/// Animated shimmering text used for "Thinking…" states.
struct ShimmerText: View {
    let text: String
    @State private var phase: CGFloat = -1
    var body: some View {
        Text(text)
            .font(Theme.font(14, .medium))
            .foregroundStyle(Theme.tertiary)
            .overlay(
                LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 80)
                    .offset(x: phase * 220)
                    .mask(Text(text).font(Theme.font(14, .medium)))
            )
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1.2 }
            }
    }
}
