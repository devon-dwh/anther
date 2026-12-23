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

// MARK: - Zero-CPU GPU CoreAnimation Rolling Telemetry Numbers

struct SmoothSpeedText: View {
    let bytesPerSec: Int64
    var fontSize: CGFloat = 20
    var weight: Font.Weight = .semibold
    var color: Color = .primary
    var prefix: String? = nil

    var body: some View {
        let parts = ByteFormatter.speedParts(bytesPerSec)
        let displayValue = prefix.map { "\($0) \(parts.value)" } ?? parts.value
        GPURollingMetricView(
            valueText: displayValue,
            unitText: parts.unit,
            numericValue: Double(bytesPerSec),
            fontSize: fontSize,
            weight: nsFontWeight(weight),
            color: NSColor(color),
            spacing: fontSize >= 16 ? 5 : 3
        )
        .frame(height: ceil(fontSize * 1.32))
    }
}

struct SmoothSizeText: View {
    let bytes: Int64
    var fontSize: CGFloat = 10.5
    var weight: Font.Weight = .regular
    var color: Color = Color(nsColor: .tertiaryLabelColor)

    var body: some View {
        let parts = ByteFormatter.sizeParts(bytes)
        GPURollingMetricView(
            valueText: parts.value,
            unitText: parts.unit,
            numericValue: Double(bytes),
            fontSize: fontSize,
            weight: nsFontWeight(weight),
            color: NSColor(color),
            spacing: 3
        )
        .frame(height: ceil(fontSize * 1.36))
    }
}

struct SmoothCountText: View {
    let count: Int
    let unit: String
    var fontSize: CGFloat = 11
    var weight: Font.Weight = .regular
    var color: Color = Color(nsColor: .secondaryLabelColor)
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        GPURollingMetricView(
            valueText: "\(count)",
            unitText: unit,
            numericValue: Double(count),
            fontSize: fontSize,
            weight: nsFontWeight(weight),
            color: NSColor(color),
            spacing: 4,
            alignRight: alignment == .trailing
        )
        .frame(height: ceil(fontSize * 1.36))
    }
}

private func nsFontWeight(_ weight: Font.Weight) -> NSFont.Weight {
    switch weight {
    case .ultraLight: return .ultraLight
    case .thin: return .thin
    case .light: return .light
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    case .heavy: return .heavy
    case .black: return .black
    default: return .regular
    }
}

/// Pure GPU CoreAnimation rolling numeric text (`CATextLayer` + `CABasicAnimation`).
/// Avoids SwiftUI `.contentTransition(.numericText())` CPU RenderBox blur/clipping overhead
/// while delivering crisp 120fps WindowServer-composited roll transitions.
private struct GPURollingMetricView: NSViewRepresentable {
    let valueText: String
    let unitText: String
    let numericValue: Double
    let fontSize: CGFloat
    let weight: NSFont.Weight
    let color: NSColor
    let spacing: CGFloat
    var alignRight: Bool = false

    func makeNSView(context: Context) -> RollingMetricHostView {
        RollingMetricHostView()
    }

    func updateNSView(_ nsView: RollingMetricHostView, context: Context) {
        nsView.configure(
            valueText: valueText,
            unitText: unitText,
            numericValue: numericValue,
            fontSize: fontSize,
            weight: weight,
            color: color,
            spacing: spacing,
            alignRight: alignRight
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RollingMetricHostView, context: Context) -> CGSize? {
        let intrinsic = nsView.intrinsicContentSize
        if alignRight, let proposedW = proposal.width, proposedW.isFinite {
            return CGSize(width: max(intrinsic.width, min(proposedW, 90)), height: intrinsic.height)
        }
        return intrinsic
    }

    final class RollingMetricHostView: NSView {
        private let valueLayer = CATextLayer()
        private let outgoingValueLayer = CATextLayer()
        private let unitLayer = CATextLayer()

        private var currentValueText: String?
        private var currentUnitText: String?
        private var currentNumericValue: Double = 0
        private var currentFontSize: CGFloat = 14
        private var currentWeight: NSFont.Weight = .regular
        private var currentColor: NSColor = .labelColor
        private var currentSpacing: CGFloat = 4
        private var currentAlignRight: Bool = false
        private var cachedIntrinsicSize: NSSize = NSSize(width: 40, height: 18)

        override var isFlipped: Bool { true }
        override var intrinsicContentSize: NSSize { cachedIntrinsicSize }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
            setupLayers()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        private func setupLayers() {
            guard let root = layer else { return }
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            for tl in [outgoingValueLayer, valueLayer, unitLayer] {
                tl.contentsScale = scale
                tl.alignmentMode = .left
                tl.truncationMode = .none
                tl.isWrapped = false
                root.addSublayer(tl)
            }
            outgoingValueLayer.opacity = 0
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outgoingValueLayer.contentsScale = scale
            valueLayer.contentsScale = scale
            unitLayer.contentsScale = scale
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyStyle()
        }

        override func layout() {
            super.layout()
            layoutTextLayers(animateUnitX: false)
        }

        private func makeFont() -> NSFont {
            NSFont.monospacedSystemFont(ofSize: currentFontSize, weight: currentWeight)
        }

        private func applyStyle() {
            let font = makeFont()
            let cgColor = currentColor.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for tl in [outgoingValueLayer, valueLayer, unitLayer] {
                tl.font = font
                tl.fontSize = currentFontSize
                tl.foregroundColor = cgColor
            }
            CATransaction.commit()
        }

        private func measure(_ text: String, font: NSFont) -> CGSize {
            let s = (text as NSString).size(withAttributes: [.font: font])
            return CGSize(width: ceil(s.width) + 1, height: ceil(s.height))
        }

        private func layoutTextLayers(animateUnitX: Bool) {
            let font = makeFont()
            let valSize = measure(currentValueText ?? "", font: font)
            let unitSize = currentUnitText.map { $0.isEmpty ? .zero : measure($0, font: font) } ?? .zero
            let gap = unitSize.width > 0 ? currentSpacing : 0
            let totalWidth = valSize.width + gap + unitSize.width
            let lineHeight = max(valSize.height, unitSize.height)
            let newIntrinsic = NSSize(width: ceil(totalWidth), height: ceil(max(lineHeight, currentFontSize * 1.3)))
            if abs(newIntrinsic.width - cachedIntrinsicSize.width) > 0.5 || abs(newIntrinsic.height - cachedIntrinsicSize.height) > 0.5 {
                cachedIntrinsicSize = newIntrinsic
                invalidateIntrinsicContentSize()
            }

            let originX: CGFloat = currentAlignRight ? max(0, bounds.width - totalWidth) : 0
            let originY: CGFloat = floor((bounds.height - lineHeight) * 0.5)

            let valFrame = CGRect(x: originX, y: originY, width: valSize.width, height: lineHeight)
            let unitFrame = CGRect(x: originX + valSize.width + gap, y: originY, width: unitSize.width, height: lineHeight)

            let oldUnitX = unitLayer.position.x
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            valueLayer.frame = valFrame
            outgoingValueLayer.frame = valFrame
            unitLayer.frame = unitFrame
            CATransaction.commit()

            if animateUnitX && unitSize.width > 0 && abs(oldUnitX - unitLayer.position.x) > 0.5 {
                let slide = CABasicAnimation(keyPath: "position.x")
                slide.fromValue = oldUnitX
                slide.toValue = unitLayer.position.x
                slide.duration = 0.24
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                unitLayer.add(slide, forKey: "aether.unitSlide")
            }
        }

        func configure(
            valueText: String,
            unitText: String,
            numericValue: Double,
            fontSize: CGFloat,
            weight: NSFont.Weight,
            color: NSColor,
            spacing: CGFloat,
            alignRight: Bool
        ) {
            let styleChanged = currentFontSize != fontSize || currentWeight != weight || currentColor != color
            let valueChanged = currentValueText != valueText
            let unitChanged = currentUnitText != unitText
            let layoutChanged = currentSpacing != spacing || currentAlignRight != alignRight

            let previousValue = currentValueText
            let previousNumeric = currentNumericValue

            currentFontSize = fontSize
            currentWeight = weight
            currentColor = color
            currentSpacing = spacing
            currentAlignRight = alignRight
            currentValueText = valueText
            currentUnitText = unitText
            currentNumericValue = numericValue

            if styleChanged || previousValue == nil {
                applyStyle()
            }

            if previousValue == nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                valueLayer.string = valueText
                unitLayer.string = unitText
                valueLayer.opacity = 1
                outgoingValueLayer.opacity = 0
                CATransaction.commit()
                layoutTextLayers(animateUnitX: false)
                return
            }

            guard valueChanged || unitChanged || styleChanged || layoutChanged else { return }

            let rising = numericValue >= previousNumeric
            let offset: CGFloat = rising ? 6.0 : -6.0

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if valueChanged, let prev = previousValue {
                outgoingValueLayer.string = prev
                valueLayer.string = valueText
            }
            if unitChanged {
                unitLayer.string = unitText
            }
            CATransaction.commit()

            layoutTextLayers(animateUnitX: valueChanged)

            if valueChanged {
                outgoingValueLayer.removeAllAnimations()
                valueLayer.removeAllAnimations()

                let baseY = valueLayer.position.y
                let timing = CAMediaTimingFunction(name: .easeOut)

                let outMove = CABasicAnimation(keyPath: "position.y")
                outMove.fromValue = baseY
                outMove.toValue = baseY - offset
                let outFade = CABasicAnimation(keyPath: "opacity")
                outFade.fromValue = 0.85
                outFade.toValue = 0.0
                let outGroup = CAAnimationGroup()
                outGroup.animations = [outMove, outFade]
                outGroup.duration = 0.24
                outGroup.timingFunction = timing
                outgoingValueLayer.add(outGroup, forKey: "aether.rollOut")

                let inMove = CABasicAnimation(keyPath: "position.y")
                inMove.fromValue = baseY + offset
                inMove.toValue = baseY
                let inFade = CABasicAnimation(keyPath: "opacity")
                inFade.fromValue = 0.0
                inFade.toValue = 1.0
                let inGroup = CAAnimationGroup()
                inGroup.animations = [inMove, inFade]
                inGroup.duration = 0.26
                inGroup.timingFunction = timing
                valueLayer.add(inGroup, forKey: "aether.rollIn")
            }

            if unitChanged {
                unitLayer.removeAnimation(forKey: "aether.unitFade")
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.35
                fade.toValue = 1.0
                fade.duration = 0.22
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                unitLayer.add(fade, forKey: "aether.unitFade")
            }
        }
    }
}

// MARK: - Zero-Layout-Overhead CoreAnimation Continuous Flowing Traffic Waveform

struct TrafficSparklineCanvas: View {
    let points: [SpeedPoint]
    var isActive: Bool = true
    var height: CGFloat = 54
    var windowDuration: TimeInterval = 32.0

    var body: some View {
        CALayerSparklineView(
            points: points,
            isActive: isActive,
            windowDuration: windowDuration
        )
        .frame(height: height)
    }
}

/// Hardware-accelerated CoreAnimation waveform view.
/// Directly updates `CAShapeLayer.path` inside `CATransaction` (no SwiftUI `TimelineView`,
/// no `CGDrawingLayer` software rasterization, no `NSHostingView.layout()` per frame).
private struct CALayerSparklineView: NSViewRepresentable {
    let points: [SpeedPoint]
    let isActive: Bool
    let windowDuration: TimeInterval

    func makeNSView(context: Context) -> SparklineHostView {
        SparklineHostView()
    }

    func updateNSView(_ nsView: SparklineHostView, context: Context) {
        nsView.update(points: points, isActive: isActive, windowDuration: windowDuration)
    }

    static func dismantleNSView(_ nsView: SparklineHostView, coordinator: ()) {
        nsView.stopTimer()
    }

    final class SparklineHostView: NSView {
        private let contentLayer = CALayer()
        private let leftFadeMask = CAGradientLayer()
        private let midLineLayer = CAShapeLayer()
        private let downFillGradient = CAGradientLayer()
        private let downFillMask = CAShapeLayer()
        private let downStrokeLayer = CAShapeLayer()
        private let upStrokeLayer = CAShapeLayer()

        private var points: [SpeedPoint] = []
        private var isActive: Bool = false
        private var windowDuration: TimeInterval = 32.0
        private let leadDelay: TimeInterval = 1.20

        private var renderTime: TimeInterval?
        private var lastFrameTime: TimeInterval?
        private var displayedMaxVal: Double = 1024.0 * 1.18
        private var hasInitializedMax: Bool = false
        nonisolated(unsafe) private var frameTimer: Timer?

        override var isFlipped: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            setupLayers()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            frameTimer?.invalidate()
            frameTimer = nil
        }

        func stopTimer() {
            frameTimer?.invalidate()
            frameTimer = nil
            lastFrameTime = nil
        }

        private func setupLayers() {
            guard let root = layer else { return }
            root.masksToBounds = true

            contentLayer.masksToBounds = true
            root.addSublayer(contentLayer)

            // Subtle left-edge dissolve mask composited directly on GPU
            leftFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            leftFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            leftFadeMask.colors = [
                NSColor.clear.cgColor,
                NSColor.black.cgColor,
                NSColor.black.cgColor
            ]
            leftFadeMask.locations = [0.0, 0.035, 1.0]
            contentLayer.mask = leftFadeMask

            midLineLayer.fillColor = nil
            midLineLayer.lineWidth = 0.6
            midLineLayer.lineDashPattern = [3, 4]
            contentLayer.addSublayer(midLineLayer)

            downFillGradient.startPoint = CGPoint(x: 0.5, y: 0)
            downFillGradient.endPoint = CGPoint(x: 0.5, y: 1)
            downFillGradient.mask = downFillMask
            contentLayer.addSublayer(downFillGradient)

            downStrokeLayer.fillColor = nil
            downStrokeLayer.lineWidth = 1.75
            downStrokeLayer.lineCap = .round
            downStrokeLayer.lineJoin = .round
            contentLayer.addSublayer(downStrokeLayer)

            upStrokeLayer.fillColor = nil
            upStrokeLayer.lineWidth = 1.25
            upStrokeLayer.lineCap = .round
            upStrokeLayer.lineJoin = .round
            contentLayer.addSublayer(upStrokeLayer)

            applyThemeColors()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyThemeColors()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncTimerState()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentLayer.frame = bounds
            leftFadeMask.frame = bounds
            downFillGradient.frame = bounds
            downFillMask.frame = bounds
            downStrokeLayer.frame = bounds
            upStrokeLayer.frame = bounds
            midLineLayer.frame = bounds

            let midPath = CGMutablePath()
            midPath.move(to: CGPoint(x: 0, y: bounds.height * 0.5))
            midPath.addLine(to: CGPoint(x: bounds.width, y: bounds.height * 0.5))
            midLineLayer.path = midPath
            CATransaction.commit()

            renderFrame(now: Date())
        }

        private func applyThemeColors() {
            let emerald = NSColor(AetherTheme.emerald)
            let sky = NSColor(AetherTheme.sky)
            let midColor = NSColor.labelColor.withAlphaComponent(0.06)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            midLineLayer.strokeColor = midColor.cgColor
            downStrokeLayer.strokeColor = emerald.cgColor
            upStrokeLayer.strokeColor = sky.withAlphaComponent(0.75).cgColor
            downFillGradient.colors = [
                emerald.withAlphaComponent(0.24).cgColor,
                emerald.withAlphaComponent(0.01).cgColor
            ]
            CATransaction.commit()
        }

        func update(points: [SpeedPoint], isActive: Bool, windowDuration: TimeInterval) {
            let pointsChanged = (self.points.count != points.count)
                || (self.points.last?.id != points.last?.id)
            let activeChanged = (self.isActive != isActive)
            let windowChanged = (self.windowDuration != windowDuration)

            self.points = points
            self.isActive = isActive
            self.windowDuration = windowDuration

            if pointsChanged || activeChanged || windowChanged {
                renderFrame(now: Date())
                syncTimerState()
            }
        }

        /// True when all buffered samples are flat 0 and Y-axis auto-scale has settled to floor,
        /// allowing the timer to sleep at 0% CPU until new non-zero traffic arrives.
        private var isVisuallyIdle: Bool {
            let floorMax = 1024.0 * 1.18
            guard abs(displayedMaxVal - floorMax) < 8.0 else { return false }
            return points.allSatisfy { $0.down <= 0.01 && $0.up <= 0.01 }
        }

        private func syncTimerState() {
            let shouldRun = isActive && window != nil && !isVisuallyIdle
            if shouldRun {
                if frameTimer == nil {
                    lastFrameTime = nil
                    // 30fps CoreAnimation path updates look silky smooth for a 32s chart (~10px/s)
                    // while keeping CPU < 1% and zero SwiftUI layout churn.
                    let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.tick()
                        }
                    }
                    timer.tolerance = 0.005
                    RunLoop.main.add(timer, forMode: .common)
                    frameTimer = timer
                }
            } else {
                frameTimer?.invalidate()
                frameTimer = nil
                lastFrameTime = nil
            }
        }

        private func tick() {
            guard isActive, window != nil else {
                syncTimerState()
                return
            }
            renderFrame(now: Date())
            if isVisuallyIdle {
                syncTimerState()
            }
        }

        private func renderFrame(now: Date) {
            let w = bounds.width
            let h = bounds.height
            guard w > 4, h > 4 else { return }

            let nowSec = now.timeIntervalSinceReferenceDate
            let rawDt = lastFrameTime.map { nowSec - $0 } ?? (1.0 / 30.0)
            lastFrameTime = nowSec
            let dt = min(max(rawDt, 0.0), 0.1)

            // Phase-locked monotonic right-edge playback time (~1.20s behind wall clock so incoming
            // 1Hz samples are already buffered ahead of x = w, yielding continuous flow with zero pops).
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

            // Smooth exponential Y-axis auto-scale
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
            let maxVal = max(1024.0, displayedMaxVal)

            // Collect visible samples plus 1 off-screen anchor on each side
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

            func buildSmoothCGPath(selector: ((t: TimeInterval, down: Double, up: Double)) -> Double) -> (stroke: CGMutablePath, first: CGPoint, last: CGPoint) {
                let path = CGMutablePath()
                var firstPt = CGPoint(x: 0, y: h - bottomPad)
                var prevPt = firstPt

                for (i, sample) in visible.enumerated() {
                    let x = w * CGFloat((sample.t - tLeft) / windowDuration)
                    let ratio = min(1.0, max(0.0, selector(sample) / maxVal))
                    let y = h - bottomPad - CGFloat(ratio) * usableH
                    let pt = CGPoint(x: x, y: y)
                    if i == 0 {
                        path.move(to: pt)
                        firstPt = pt
                    } else if visible.count == 2 {
                        path.addLine(to: pt)
                    } else {
                        let midX = (prevPt.x + pt.x) * 0.5
                        path.addCurve(
                            to: pt,
                            control1: CGPoint(x: midX, y: prevPt.y),
                            control2: CGPoint(x: midX, y: pt.y)
                        )
                    }
                    prevPt = pt
                }
                return (path, firstPt, prevPt)
            }

            let down = buildSmoothCGPath { $0.down }
            let fillPath = down.stroke.mutableCopy() ?? CGMutablePath()
            fillPath.addLine(to: CGPoint(x: down.last.x, y: h))
            fillPath.addLine(to: CGPoint(x: down.first.x, y: h))
            fillPath.closeSubpath()

            let up = buildSmoothCGPath { $0.up }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            downStrokeLayer.path = down.stroke
            downFillMask.path = fillPath
            upStrokeLayer.path = up.stroke
            CATransaction.commit()
        }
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
