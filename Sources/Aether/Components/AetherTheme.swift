import SwiftUI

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

// MARK: - Native Apple Liquid Glass Wrappers (macOS 26/27 GPU-batched, zero CPU overhead)

struct AetherGlassContainer<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    /// Applies native Apple Liquid Glass to floating controls (buttons, pills, bars)
    /// rendered directly in macOS WindowServer Metal compositor with ~0% CPU overhead.
    @ViewBuilder
    func aetherGlassControl<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0.opacity(0.22)) } ?? .regular
            let finalGlass: Glass = interactive ? base.interactive() : base
            self.glassEffect(finalGlass, in: shape)
        } else {
            self.background(
                shape
                    .fill(tint?.opacity(0.14) ?? Color(nsColor: .controlBackgroundColor).opacity(0.75))
                    .overlay(shape.strokeBorder(AetherTheme.specularRim, lineWidth: 0.75))
            )
        }
    }

    /// Floating Liquid Glass sidebar / panel surface (used sparingly per Apple HIG).
    @ViewBuilder
    func aetherGlassPanel(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(
                shape
                    .fill(.regularMaterial)
                    .overlay(shape.strokeBorder(AetherTheme.specularRim, lineWidth: 0.8))
            )
        }
    }
}

/// Clean Apple HIG content card: translucent surface + subtle specular rim (no nested glass blur bloat).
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
                    shape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.66))
                    if let accentTint {
                        shape.fill(
                            LinearGradient(
                                colors: [accentTint.opacity(0.09), accentTint.opacity(0.01)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    shape.strokeBorder(
                        accentTint != nil
                            ? LinearGradient(colors: [accentTint!.opacity(0.32), AetherTheme.hairline], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : AetherTheme.specularRim,
                        lineWidth: 0.85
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
