import SwiftUI
import AppKit
import QuartzCore

// MARK: - Zero-CPU CoreAnimation Breathing Status Orb

struct BreathingOrb: View {
    let isActive: Bool
    var color: Color = AetherTheme.emerald
    var size: CGFloat = 9

    var body: some View {
        CALayerOrbView(isActive: isActive, color: NSColor(color), size: size)
            .frame(width: size * 2.4, height: size * 2.4)
    }
}

private struct CALayerOrbView: NSViewRepresentable {
    let isActive: Bool
    let color: NSColor
    let size: CGFloat

    func makeNSView(context: Context) -> OrbHostView {
        OrbHostView(size: size)
    }

    func updateNSView(_ nsView: OrbHostView, context: Context) {
        nsView.configure(isActive: isActive, color: color, size: size)
    }

    final class OrbHostView: NSView {
        private let haloLayer = CAShapeLayer()
        private let dotLayer = CAShapeLayer()
        private var currentActive: Bool?
        private var currentColor: NSColor = .systemGreen
        private var dotSize: CGFloat

        init(size: CGFloat) {
            self.dotSize = size
            super.init(frame: CGRect(x: 0, y: 0, width: size * 2.4, height: size * 2.4))
            wantsLayer = true
            layer?.masksToBounds = false
            layer?.addSublayer(haloLayer)
            layer?.addSublayer(dotLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            layoutSublayers()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            if let active = currentActive {
                applyColors(isActive: active, color: currentColor)
            }
        }

        private func layoutSublayers() {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let haloD = dotSize * 2.2
            haloLayer.bounds = CGRect(x: 0, y: 0, width: haloD, height: haloD)
            haloLayer.position = center
            haloLayer.path = CGPath(ellipseIn: haloLayer.bounds, transform: nil)

            dotLayer.bounds = CGRect(x: 0, y: 0, width: dotSize, height: dotSize)
            dotLayer.position = center
            dotLayer.path = CGPath(ellipseIn: dotLayer.bounds, transform: nil)
        }

        private func applyColors(isActive: Bool, color: NSColor) {
            let resolvedActive = color.usingColorSpace(.sRGB)?.cgColor ?? color.cgColor
            let inactiveCG = NSColor.secondaryLabelColor.withAlphaComponent(0.4).cgColor

            dotLayer.fillColor = isActive ? resolvedActive : inactiveCG
            dotLayer.shadowColor = resolvedActive
            dotLayer.shadowOpacity = isActive ? 0.55 : 0.0
            dotLayer.shadowRadius = 4
            dotLayer.shadowOffset = .zero

            haloLayer.fillColor = color.withAlphaComponent(0.32).cgColor
        }

        func configure(isActive: Bool, color: NSColor, size: CGFloat) {
            let sizeChanged = dotSize != size
            let colorChanged = currentColor != color
            let activeChanged = currentActive != isActive

            dotSize = size
            currentColor = color
            if sizeChanged { layoutSublayers() }
            guard activeChanged || sizeChanged || colorChanged else { return }

            currentActive = isActive
            applyColors(isActive: isActive, color: color)

            if activeChanged || sizeChanged {
                haloLayer.removeAllAnimations()
                if isActive {
                    haloLayer.isHidden = false
                    let scale = CABasicAnimation(keyPath: "transform.scale")
                    scale.fromValue = 0.55
                    scale.toValue = 1.15

                    let opacity = CABasicAnimation(keyPath: "opacity")
                    opacity.fromValue = 0.72
                    opacity.toValue = 0.0

                    let group = CAAnimationGroup()
                    group.animations = [scale, opacity]
                    group.duration = 2.5
                    group.repeatCount = .infinity
                    group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    group.isRemovedOnCompletion = false
                    haloLayer.add(group, forKey: "aether.breathe")
                } else {
                    haloLayer.isHidden = true
                }
            }
        }
    }
}

// MARK: - Apple Liquid Glass Fluid Mode Switcher

struct ModeSegmentedControl: View {
    let selected: ProxyMode
    let onSelect: (ProxyMode) -> Void
    @Namespace private var pillNS

    var body: some View {
        AetherGlassContainer(spacing: 4) {
            HStack(spacing: 3) {
                ForEach(ProxyMode.allCases) { mode in
                    let isSelected = mode == selected
                    Button {
                        onSelect(mode)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(mode.label)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.95))
                                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                    .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.6))
                                    .matchedGeometryEffect(id: "mode_pill", in: pillNS)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3.5)
            .aetherGlassControl(in: Capsule(), interactive: false)
            .animation(AetherTheme.springSnappy, value: selected)
        }
    }
}

// MARK: - Smooth Rolling Telemetry Numbers

struct SmoothSpeedText: View {
    let bytesPerSec: Int64
    var fontSize: CGFloat = 20
    var weight: Font.Weight = .semibold
    var color: Color = .primary
    var prefix: String? = nil

    var body: some View {
        let parts = ByteFormatter.speedParts(bytesPerSec)
        HStack(alignment: .firstTextBaseline, spacing: fontSize >= 16 ? 5 : 3) {
            if let prefix {
                Text(prefix)
            }
            Text(parts.value)
                .contentTransition(.numericText(value: Double(bytesPerSec)))
            Text(parts.unit)
                .contentTransition(.opacity)
        }
        .font(.system(size: fontSize, weight: weight, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .animation(.smooth(duration: 0.42), value: parts)
    }
}

struct SmoothSizeText: View {
    let bytes: Int64
    var fontSize: CGFloat = 10.5
    var weight: Font.Weight = .regular

    var body: some View {
        let parts = ByteFormatter.sizeParts(bytes)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(parts.value)
                .contentTransition(.numericText(value: Double(bytes)))
            Text(parts.unit)
                .contentTransition(.opacity)
        }
        .font(.system(size: fontSize, weight: weight, design: .monospaced))
        .monospacedDigit()
        .lineLimit(1)
        .animation(.smooth(duration: 0.42), value: parts)
    }
}

// MARK: - Hardware-Accelerated Continuous Flowing Traffic Waveform Canvas

@MainActor
private final class SparklineAnimator {
    var renderTime: TimeInterval?
    var lastFrameTime: TimeInterval?
    var displayedMaxVal: Double = 1024.0 * 1.18
    var hasInitializedMax: Bool = false

    func step(
        now: Date,
        points: [SpeedPoint],
        windowDuration: TimeInterval,
        leadDelay: TimeInterval
    ) -> (tLeft: TimeInterval, tRight: TimeInterval, maxVal: Double) {
        let nowSec = now.timeIntervalSinceReferenceDate
        let rawDt = lastFrameTime.map { nowSec - $0 } ?? (1.0 / 60.0)
        lastFrameTime = nowSec
        let dt = min(max(rawDt, 0.0), 0.1)

        // Trailing wall clock by ~1 sample interval keeps the incoming sample already buffered
        // ahead of x = w, letting the waveform glide continuously right-to-left at display refresh rate.
        let desiredTime: TimeInterval
        if let latest = points.last?.timestamp.timeIntervalSinceReferenceDate {
            desiredTime = min(nowSec - leadDelay, latest)
        } else {
            desiredTime = nowSec - leadDelay
        }

        let currentRenderTime: TimeInterval
        if let prev = renderTime {
            let diff = desiredTime - prev
            if abs(diff) > 3.0 {
                currentRenderTime = desiredTime
            } else if diff > 0 {
                // Exact 1.0x speed in steady state; smooth exponential catch-up after minor stream jitter
                let advance = dt + (diff - dt) * (1.0 - exp(-dt * 6.0))
                currentRenderTime = min(desiredTime, prev + max(0.0, advance))
            } else {
                currentRenderTime = prev
            }
        } else {
            currentRenderTime = desiredTime
        }
        renderTime = currentRenderTime

        let tRight = currentRenderTime
        let tLeft = tRight - windowDuration

        // Smooth exponential Y-axis auto-scale: expand swiftly for incoming peaks, relax gently as old peaks exit
        var visiblePeak: Double = 0
        for pt in points {
            let ts = pt.timestamp.timeIntervalSinceReferenceDate
            if ts >= tLeft - 0.5 && ts <= tRight + 0.8 {
                visiblePeak = max(visiblePeak, max(pt.down, pt.up))
            }
        }
        let targetMax = max(1024.0, visiblePeak) * 1.18
        if !hasInitializedMax {
            displayedMaxVal = targetMax
            hasInitializedMax = true
        } else {
            let rate = targetMax > displayedMaxVal ? 9.0 : 2.8
            let alpha = 1.0 - exp(-dt * rate)
            displayedMaxVal += (targetMax - displayedMaxVal) * alpha
        }

        return (tLeft, tRight, displayedMaxVal)
    }
}

struct TrafficSparklineCanvas: View {
    let points: [SpeedPoint]
    var isActive: Bool = true
    var height: CGFloat = 54
    var windowDuration: TimeInterval = 32.0

    @State private var animator = SparklineAnimator()

    private let leadDelay: TimeInterval = 1.20

    var body: some View {
        TimelineView(.animation(paused: !isActive)) { timeline in
            Canvas { ctx, size in
                drawWaveform(in: &ctx, size: size, now: timeline.date)
            }
        }
        .frame(height: height)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.035),
                    .init(color: .black, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }

    private func drawWaveform(in ctx: inout GraphicsContext, size: CGSize, now: Date) {
        let w = size.width
        let h = size.height
        guard w > 4, h > 4 else { return }

        let frame = animator.step(
            now: now,
            points: points,
            windowDuration: windowDuration,
            leadDelay: leadDelay
        )
        let tLeft = frame.tLeft
        let tRight = frame.tRight
        let maxVal = max(1024.0, frame.maxVal)

        let midLine = Path { p in
            p.move(to: CGPoint(x: 0, y: h * 0.5))
            p.addLine(to: CGPoint(x: w, y: h * 0.5))
        }
        ctx.stroke(midLine, with: .color(.primary.opacity(0.05)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))

        // Build visible sample slice with 1 off-screen anchor on each side for zero edge pops
        var visible: [(t: TimeInterval, down: Double, up: Double)] = []
        visible.reserveCapacity(points.count + 4)

        var validStart = 0
        if points.count >= 2 {
            for i in stride(from: points.count - 1, through: 1, by: -1) {
                if points[i].timestamp.timeIntervalSince(points[i - 1].timestamp) > 4.0 {
                    validStart = i
                    break
                }
            }
        }

        let activeSlice = points[validStart...]
        if !activeSlice.isEmpty {
            var startIdx = activeSlice.startIndex
            for idx in activeSlice.indices {
                if activeSlice[idx].timestamp.timeIntervalSinceReferenceDate <= tLeft {
                    startIdx = idx
                } else {
                    break
                }
            }

            var endIdx = activeSlice.endIndex - 1
            for idx in activeSlice.indices {
                if activeSlice[idx].timestamp.timeIntervalSinceReferenceDate >= tRight {
                    endIdx = idx
                    break
                }
            }

            if startIdx <= endIdx {
                let firstTs = activeSlice[startIdx].timestamp.timeIntervalSinceReferenceDate
                if firstTs > tLeft {
                    let leadZeroTs = firstTs - 1.0
                    if leadZeroTs > tLeft {
                        visible.append((tLeft, 0, 0))
                    }
                    visible.append((leadZeroTs, 0, 0))
                }

                for idx in startIdx...endIdx {
                    let p = activeSlice[idx]
                    visible.append((p.timestamp.timeIntervalSinceReferenceDate, p.down, p.up))
                }

                if let last = visible.last, last.t < tRight {
                    visible.append((tRight, last.down, last.up))
                }
            }
        }

        if visible.count < 2 {
            visible = [(tLeft, 0, 0), (tRight, 0, 0)]
        }

        let topPad: CGFloat = 4
        let bottomPad: CGFloat = 3
        let usableH = max(1, h - topPad - bottomPad)

        func coords(for selector: ((t: TimeInterval, down: Double, up: Double)) -> Double) -> [CGPoint] {
            visible.map { sample in
                let x = w * CGFloat((sample.t - tLeft) / windowDuration)
                let ratio = min(1.0, max(0.0, selector(sample) / maxVal))
                let y = h - bottomPad - CGFloat(ratio) * usableH
                return CGPoint(x: x, y: y)
            }
        }

        func smoothPath(from pts: [CGPoint]) -> Path {
            var path = Path()
            guard let first = pts.first else { return path }
            path.move(to: first)
            if pts.count == 2 {
                path.addLine(to: pts[1])
                return path
            }
            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let curr = pts[i]
                let midX = (prev.x + curr.x) * 0.5
                path.addCurve(
                    to: curr,
                    control1: CGPoint(x: midX, y: prev.y),
                    control2: CGPoint(x: midX, y: curr.y)
                )
            }
            return path
        }

        ctx.clip(to: Path(CGRect(origin: .zero, size: size)))

        let downPts = coords { $0.down }
        let downLine = smoothPath(from: downPts)

        var fillPath = downLine
        if let last = downPts.last, let first = downPts.first {
            fillPath.addLine(to: CGPoint(x: last.x, y: h))
            fillPath.addLine(to: CGPoint(x: first.x, y: h))
            fillPath.closeSubpath()
        }
        ctx.fill(
            fillPath,
            with: .linearGradient(
                Gradient(colors: [AetherTheme.emerald.opacity(0.24), AetherTheme.emerald.opacity(0.01)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: h)
            )
        )
        ctx.stroke(downLine, with: .color(AetherTheme.emerald), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))

        let upPts = coords { $0.up }
        let upLine = smoothPath(from: upPts)
        ctx.stroke(upLine, with: .color(AetherTheme.sky.opacity(0.75)), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - Delay Badge

struct DelayBadge: View {
    let delay: Int?
    let isTesting: Bool

    var body: some View {
        Group {
            if isTesting {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
            } else if let delay, delay > 0 {
                Text("\(delay) ms")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(AetherTheme.delayColor(delay))
                    .contentTransition(.numericText())
            } else {
                Text("—")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(AetherTheme.delayColor(delay).opacity(delay == nil ? 0.06 : 0.12))
        )
    }
}

// MARK: - Shield Status Capsule

struct ShieldCapsule: View {
    let title: String
    let active: Bool

    var body: some View {
        HStack(spacing: 4.5) {
            Circle()
                .fill(active ? AetherTheme.emerald : Color.secondary.opacity(0.35))
                .frame(width: 5.5, height: 5.5)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(active ? Color.primary : Color.secondary)
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(active ? AetherTheme.emeraldSoft : AetherTheme.cardFill)
                .overlay(
                    Capsule().strokeBorder(active ? AetherTheme.emerald.opacity(0.25) : AetherTheme.hairline, lineWidth: 0.5)
                )
        )
    }
}

// MARK: - Floating Toast Banner

struct AetherToastBanner: View {
    let toast: ToastBannerItem
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(toast.isError ? AetherTheme.coral : AetherTheme.emerald)
            Text(toast.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .aetherGlassControl(in: Capsule(), tint: toast.isError ? AetherTheme.coral : AetherTheme.emerald, interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }
}
