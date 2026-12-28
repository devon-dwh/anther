import SwiftUI
import AppKit

enum AetherTheme {
    static let emerald = Color(red: 0.06, green: 0.73, blue: 0.51)
    static let emeraldSoft = Color(red: 0.06, green: 0.73, blue: 0.51).opacity(0.13)
    static let sky = Color(red: 0.22, green: 0.56, blue: 0.96)
    static let skySoft = Color(red: 0.22, green: 0.56, blue: 0.96).opacity(0.13)
    static let amber = Color(red: 0.95, green: 0.62, blue: 0.07)
    static let coral = Color(red: 0.92, green: 0.30, blue: 0.30)

    static let hairline = Color.primary.opacity(0.08)
    static let specularRim = LinearGradient(
        colors: [
            Color.white.opacity(0.28),
            Color.primary.opacity(0.06),
            Color.primary.opacity(0.03)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let cardFill = Color.primary.opacity(0.038)
    static let cardHoverFill = Color.primary.opacity(0.068)

    static let springSnappy = Animation.spring(response: 0.30, dampingFraction: 0.80)
    static let springGentle = Animation.spring(response: 0.45, dampingFraction: 0.85)

    static func delayColor(_ ms: Int?) -> Color {
        guard let ms, ms > 0 else { return .secondary }
        if ms < 240 { return emerald }
        if ms < 420 { return amber }
        return coral
    }
}

// MARK: - Stable Frosted Glass (Locked Active — Zero Dark-Grey Flash on Minimize or App Switch)

struct ActiveVisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .withinWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active // Prevents macOS from dimming to flat dark grey during minimize / focus transitions
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blendingMode { nsView.blendingMode = blendingMode }
        if nsView.state != .active { nsView.state = .active }
    }
}

private struct StableFrostedGlassBackground<S: InsettableShape>: View {
    let shape: S
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = (colorScheme == .dark)
        ZStack {
            ActiveVisualEffectBackdrop(material: .popover, blendingMode: .withinWindow)
                .clipShape(shape)

            shape.fill(
                LinearGradient(
                    colors: isDark
                        ? [Color.white.opacity(0.085), Color.white.opacity(0.03)]
                        : [Color.white.opacity(0.72), Color.white.opacity(0.46)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            if let tint {
                shape.fill(tint.opacity(isDark ? 0.16 : 0.12))
            }

            shape.strokeBorder(
                LinearGradient(
                    colors: isDark
                        ? [Color.white.opacity(0.24), Color.white.opacity(0.07)]
                        : [Color.white.opacity(0.92), Color.black.opacity(0.07)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
        }
    }
}

struct AetherGlassContainer<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
    }
}

extension View {
    /// Applies consistent luminous frosted glass to floating controls (Dock, pills, bars).
    /// Locked active so macOS never flashes dark grey during window minimize, Space switch, or focus loss.
    @ViewBuilder
    func aetherGlassControl<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        self.background(StableFrostedGlassBackground(shape: shape, tint: tint))
    }

    /// Floating glass panel surface (locked active to prevent inactive grey dimming).
    @ViewBuilder
    func aetherGlassPanel(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self.background(StableFrostedGlassBackground(shape: shape, tint: nil))
    }
}

/// Unified Aether Brand Emblem matching the macOS AppIcon (Dual-Channel Nested "A" Prism).
struct AetherBrandLogo: View {
    var size: CGFloat = 34

    var body: some View {
        let corner = size * 0.28
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.04, green: 0.11, blue: 0.18),
                            Color(red: 0.04, green: 0.20, blue: 0.25),
                            Color(red: 0.04, green: 0.36, blue: 0.31)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.38), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                )
                .shadow(color: AetherTheme.emerald.opacity(0.24), radius: 5, y: 2)

            Canvas { ctx, sz in
                let w = sz.width
                let h = sz.height
                func p(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
                    // SwiftUI Canvas y grows downward -> flip ny from bottom-up icon coords
                    CGPoint(x: w * nx, y: h * (1.0 - ny))
                }

                // Outer white "A" chevron
                var outer = Path()
                outer.move(to: p(0.245, 0.250))
                outer.addCurve(to: p(0.468, 0.742), control1: p(0.315, 0.435), control2: p(0.398, 0.625))
                outer.addQuadCurve(to: p(0.532, 0.742), control: p(0.500, 0.798))
                outer.addCurve(to: p(0.755, 0.250), control1: p(0.602, 0.625), control2: p(0.685, 0.435))
                ctx.stroke(
                    outer,
                    with: .linearGradient(
                        Gradient(colors: [.white, Color(red: 0.78, green: 0.96, blue: 0.94)]),
                        startPoint: p(0.5, 0.82),
                        endPoint: p(0.5, 0.20)
                    ),
                    style: StrokeStyle(lineWidth: w * 0.11, lineCap: .round, lineJoin: .round)
                )

                // Inner dual-channel emerald -> sky prism chevron
                var inner = Path()
                inner.move(to: p(0.372, 0.275))
                inner.addQuadCurve(to: p(0.478, 0.462), control: p(0.426, 0.390))
                inner.addQuadCurve(to: p(0.522, 0.462), control: p(0.500, 0.494))
                inner.addQuadCurve(to: p(0.628, 0.275), control: p(0.574, 0.390))
                ctx.stroke(
                    inner,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.28, green: 0.98, blue: 0.76),
                            Color(red: 0.28, green: 0.70, blue: 1.00)
                        ]),
                        startPoint: p(0.35, 0.50),
                        endPoint: p(0.66, 0.25)
                    ),
                    style: StrokeStyle(lineWidth: w * 0.092, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: size, height: size)
    }
}

/// Ultra-subtle ambient vector watermark of Aether's Dual-Channel Nested "A" Prism (0% animation CPU).
struct AetherBrandWatermark: View {
    var size: CGFloat = 340
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = (colorScheme == .dark)
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            func p(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
                CGPoint(x: w * nx, y: h * (1.0 - ny))
            }

            // Subtle concentric radar rings framing the emblem
            let center = CGPoint(x: w * 0.5, y: h * 0.52)
            for radiusFactor in [0.34, 0.46] as [CGFloat] {
                let r = w * radiusFactor
                let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                ctx.stroke(
                    Path(ellipseIn: rect),
                    with: .color((isDark ? Color.white : Color.primary).opacity(isDark ? 0.032 : 0.028)),
                    style: StrokeStyle(lineWidth: 0.9, dash: [3, 6])
                )
            }

            // Outer "A" chevron
            var outer = Path()
            outer.move(to: p(0.245, 0.250))
            outer.addCurve(to: p(0.468, 0.742), control1: p(0.315, 0.435), control2: p(0.398, 0.625))
            outer.addQuadCurve(to: p(0.532, 0.742), control: p(0.500, 0.798))
            outer.addCurve(to: p(0.755, 0.250), control1: p(0.602, 0.625), control2: p(0.685, 0.435))
            ctx.stroke(
                outer,
                with: .linearGradient(
                    Gradient(colors: [
                        (isDark ? Color.white : Color.primary).opacity(isDark ? 0.055 : 0.045),
                        AetherTheme.emerald.opacity(isDark ? 0.050 : 0.040)
                    ]),
                    startPoint: p(0.5, 0.82),
                    endPoint: p(0.5, 0.20)
                ),
                style: StrokeStyle(lineWidth: w * 0.075, lineCap: .round, lineJoin: .round)
            )

            // Inner dual-channel prism chevron
            var inner = Path()
            inner.move(to: p(0.372, 0.275))
            inner.addQuadCurve(to: p(0.478, 0.462), control: p(0.426, 0.390))
            inner.addQuadCurve(to: p(0.522, 0.462), control: p(0.500, 0.494))
            inner.addQuadCurve(to: p(0.628, 0.275), control: p(0.574, 0.390))
            ctx.stroke(
                inner,
                with: .linearGradient(
                    Gradient(colors: [
                        AetherTheme.emerald.opacity(isDark ? 0.075 : 0.060),
                        AetherTheme.sky.opacity(isDark ? 0.065 : 0.055)
                    ]),
                    startPoint: p(0.35, 0.50),
                    endPoint: p(0.66, 0.25)
                ),
                style: StrokeStyle(lineWidth: w * 0.062, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .mask(
            RadialGradient(
                colors: [.black, .black.opacity(0.65), .clear],
                center: .center,
                startRadius: size * 0.08,
                endRadius: size * 0.52
            )
        )
        .allowsHitTesting(false)
    }
}

/// Clean Apple HIG content card: surface lightness hierarchy first, whisper-quiet edge (no nested glass blur bloat).
struct AetherCard<Content: View>: View {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 18
    var accentTint: Color? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .padding(padding)
            .background(
                ZStack {
                    shape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
                    if let accentTint {
                        shape.fill(
                            LinearGradient(
                                colors: [accentTint.opacity(0.085), accentTint.opacity(0.01)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    shape.strokeBorder(
                        accentTint != nil
                            ? LinearGradient(colors: [accentTint!.opacity(0.28), AetherTheme.hairline], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : LinearGradient(colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: accentTint != nil ? 0.8 : 0.55
                    )
                }
            )
    }
}

/// Pure SwiftUI wrapping flow layout for responsive badge/pill rows (zero overflow at narrow widths).
struct AetherFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width
            usedWidth = max(usedWidth, x)
            x += horizontalSpacing
        }
        let finalWidth: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            finalWidth = proposed
        } else {
            finalWidth = usedWidth
        }
        return CGSize(width: finalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
    }
}
