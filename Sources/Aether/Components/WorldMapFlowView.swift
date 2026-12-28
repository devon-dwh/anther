import SwiftUI
import AppKit
import QuartzCore

// MARK: - Geographic Coordinate Resolver (City / IATA Colo / Country -> Lat/Lon)

struct GeoPoint: Equatable, Sendable {
    let lat: Double // -90...90
    let lon: Double // -180...180
    let label: String
}

enum GeoCoordinateResolver {
    static let localOrigin = GeoPoint(lat: 31.23, lon: 121.47, label: "CN")

    private static let coloCoords: [String: (Double, Double)] = [
        "LAX": (33.94, -118.41), "SJC": (37.36, -121.93), "SFO": (37.62, -122.38),
        "SEA": (47.45, -122.31), "PDX": (45.59, -122.60), "LAS": (36.08, -115.15),
        "PHX": (33.43, -112.01), "DEN": (39.86, -104.67), "SLC": (40.79, -111.98),
        "DFW": (32.90, -97.04), "IAH": (29.99, -95.34), "ORD": (41.97, -87.91),
        "MSP": (44.88, -93.22), "ATL": (33.64, -84.43), "MIA": (25.80, -80.29),
        "IAD": (38.95, -77.46), "DCA": (38.85, -77.04), "EWR": (40.69, -74.17),
        "JFK": (40.64, -73.78), "BOS": (42.36, -71.01),
        "YVR": (49.19, -123.18), "YYZ": (43.68, -79.63), "YUL": (45.47, -73.74),
        "NRT": (35.76, 140.39), "HND": (35.55, 139.78), "KIX": (34.43, 135.24),
        "HKG": (22.31, 113.91), "TPE": (25.08, 121.23), "SIN": (1.36, 103.99),
        "ICN": (37.46, 126.44), "SYD": (-33.95, 151.18), "MEL": (-37.67, 144.84),
        "MNL": (14.51, 121.02), "BKK": (13.69, 100.75), "KUL": (2.75, 101.71),
        "LHR": (51.47, -0.45), "FRA": (50.03, 8.57), "AMS": (52.31, 4.77),
        "CDG": (49.01, 2.55), "MAD": (40.49, -3.57), "ZRH": (47.46, 8.55),
        "ARN": (59.65, 17.92), "MXP": (45.63, 8.72), "DUB": (53.42, -6.27)
    ]

    private static let countryCoords: [String: (Double, Double)] = [
        "US": (37.50, -98.35), "CA": (45.42, -75.70), "MX": (19.43, -99.13),
        "JP": (35.68, 139.76), "SG": (1.35, 103.82), "HK": (22.32, 114.17),
        "TW": (25.03, 121.56), "KR": (37.57, 126.98), "AU": (-33.87, 151.21),
        "GB": (51.51, -0.13), "UK": (51.51, -0.13), "DE": (50.11, 8.68),
        "NL": (52.37, 4.90), "FR": (48.86, 2.35), "CH": (47.37, 8.54),
        "SE": (59.33, 18.07), "IE": (53.35, -6.26), "IN": (19.08, 72.88),
        "CN": (31.23, 121.47), "BR": (-23.55, -46.63)
    ]

    private static let cityKeywords: [(keyword: String, lat: Double, lon: Double, tag: String)] = [
        ("washington", 38.90, -77.04, "US-DC"),
        ("ashburn", 39.04, -77.49, "IAD"),
        ("los angeles", 34.05, -118.24, "LAX"),
        ("san jose", 37.34, -121.89, "SJC"),
        ("san francisco", 37.77, -122.42, "SFO"),
        ("seattle", 47.61, -122.33, "SEA"),
        ("new york", 40.71, -74.01, "NYC"),
        ("dallas", 32.78, -96.80, "DFW"),
        ("chicago", 41.88, -87.63, "ORD"),
        ("miami", 25.76, -80.19, "MIA"),
        ("tokyo", 35.68, 139.76, "TYO"),
        ("osaka", 34.69, 135.50, "OSA"),
        ("singapore", 1.35, 103.82, "SIN"),
        ("hong kong", 22.32, 114.17, "HKG"),
        ("taipei", 25.03, 121.56, "TPE"),
        ("seoul", 37.57, 126.98, "ICN"),
        ("london", 51.51, -0.13, "LHR"),
        ("frankfurt", 50.11, 8.68, "FRA"),
        ("amsterdam", 52.37, 4.90, "AMS"),
        ("sydney", -33.87, 151.21, "SYD")
    ]

    static func resolve(
        colo: String?,
        city: String?,
        countryCode: String?,
        nodeName: String? = nil,
        preferCityOverColo: Bool = false,
        fallback: GeoPoint = GeoPoint(lat: 34.05, lon: -118.24, label: "US")
    ) -> GeoPoint {
        func matchCity() -> GeoPoint? {
            guard let cityStr = city?.lowercased(), !cityStr.isEmpty else { return nil }
            for item in cityKeywords where cityStr.contains(item.keyword) {
                return GeoPoint(lat: item.lat, lon: item.lon, label: item.tag)
            }
            return nil
        }

        func matchColo() -> GeoPoint? {
            guard let c = colo?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                  let coord = coloCoords[c] else { return nil }
            return GeoPoint(lat: coord.0, lon: coord.1, label: c)
        }

        if preferCityOverColo {
            if let hit = matchCity() { return hit }
            if let hit = matchColo() { return hit }
        } else {
            if let hit = matchColo() { return hit }
            if let hit = matchCity() { return hit }
        }

        if let cc = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           let coord = countryCoords[cc] {
            return GeoPoint(lat: coord.0, lon: coord.1, label: cc)
        }
        if let name = nodeName {
            let lower = name.lowercased()
            if lower.contains("美国") || lower.contains("us") || name.contains("🇺🇸") {
                return GeoPoint(lat: 34.05, lon: -118.24, label: "US")
            }
            if lower.contains("日本") || lower.contains("jp") || lower.contains("东京") || name.contains("🇯🇵") {
                return GeoPoint(lat: 35.68, lon: 139.76, label: "JP")
            }
            if lower.contains("新加坡") || lower.contains("sg") || lower.contains("狮城") || name.contains("🇸🇬") {
                return GeoPoint(lat: 1.35, lon: 103.82, label: "SG")
            }
            if lower.contains("香港") || lower.contains("hk") || name.contains("🇭🇰") {
                return GeoPoint(lat: 22.32, lon: 114.17, label: "HK")
            }
            if lower.contains("台湾") || lower.contains("tw") || name.contains("🇹🇼") {
                return GeoPoint(lat: 25.03, lon: 121.56, label: "TW")
            }
            if lower.contains("英国") || lower.contains("uk") || lower.contains("伦敦") || name.contains("🇬🇧") {
                return GeoPoint(lat: 51.51, lon: -0.13, label: "GB")
            }
            if lower.contains("德国") || lower.contains("de") || lower.contains("法兰克福") || name.contains("🇩🇪") {
                return GeoPoint(lat: 50.11, lon: 8.68, label: "DE")
            }
        }
        return fallback
    }
}

// MARK: - Minimal Flat Dotted World Map + Concentric Outward Ripple Waves (Pure GPU CoreAnimation)

struct WorldMapFlowView: View {
    let origin: GeoPoint
    let aiTarget: GeoPoint?
    let dailyTarget: GeoPoint?
    let isConnected: Bool
    let isDirectMode: Bool
    let isAnimating: Bool
    let hasAlert: Bool
    let isWarning: Bool

    var body: some View {
        CALayerWorldMapView(
            origin: origin,
            aiTarget: aiTarget,
            dailyTarget: dailyTarget,
            isConnected: isConnected,
            isDirectMode: isDirectMode,
            isAnimating: isAnimating,
            hasAlert: hasAlert,
            isWarning: isWarning
        )
    }
}

private struct CALayerWorldMapView: NSViewRepresentable {
    let origin: GeoPoint
    let aiTarget: GeoPoint?
    let dailyTarget: GeoPoint?
    let isConnected: Bool
    let isDirectMode: Bool
    let isAnimating: Bool
    let hasAlert: Bool
    let isWarning: Bool

    func makeNSView(context: Context) -> WorldMapHostView {
        WorldMapHostView()
    }

    func updateNSView(_ nsView: WorldMapHostView, context: Context) {
        nsView.configure(
            origin: origin,
            aiTarget: aiTarget,
            dailyTarget: dailyTarget,
            isConnected: isConnected,
            isDirectMode: isDirectMode,
            isAnimating: isAnimating,
            hasAlert: hasAlert,
            isWarning: isWarning
        )
    }

    static func dismantleNSView(_ nsView: WorldMapHostView, coordinator: ()) {
        nsView.stopAnimations()
    }
}

/// Pacific-centered flat dot-matrix world map (Vercel / Cloudflare Radar aesthetic)
/// with smooth concentric outward-expanding ripple waves at active nodes (zero lines, 0% idle CPU).
private final class WorldMapHostView: NSView {
    private struct ConfigState: Equatable {
        var origin: GeoPoint
        var aiTarget: GeoPoint?
        var dailyTarget: GeoPoint?
        var isConnected: Bool
        var isDirectMode: Bool
        var isAnimating: Bool
        var hasAlert: Bool
        var isWarning: Bool
    }

    private struct BeaconNodeLayers {
        let softAura = CAGradientLayer()
        let ripples: [CAShapeLayer]
        let coreDot = CAShapeLayer()
        let tagBg = CAShapeLayer()
        let tagText = CATextLayer()

        init(rippleCount: Int = 3) {
            self.ripples = (0..<rippleCount).map { _ in CAShapeLayer() }
        }
    }

    // Pacific-centered map container with soft edge feathering
    private let mapContainer = CALayer()
    private let edgeFadeMask = CAGradientLayer()
    private let landDotsLayer = CAShapeLayer()
    private let accentDotsLayer = CAShapeLayer()
    private let gridLinesLayer = CAShapeLayer()

    // 3 Beacon clusters with multi-ring outward ripples
    private let originBeacon = BeaconNodeLayers(rippleCount: 2)
    private let dailyBeacon = BeaconNodeLayers(rippleCount: 3)
    private let aiBeacon = BeaconNodeLayers(rippleCount: 3)

    private static let landPolygons: [[(Double, Double)]] = WorldMapHostView.makeContinentPolygons()
    private static let staticMapDots: [(u: Double, v: Double, isHubRegion: Bool)] = WorldMapHostView.buildUniformMapGrid()

    // Pacific-centered projection window: lon [-8° ... 352°], lat [74°N ... -56°S]
    private static let minLon: Double = -8.0
    private static let lonSpan: Double = 360.0
    private static let maxLat: Double = 74.0
    private static let minLat: Double = -56.0

    private var config: ConfigState?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stopAnimations() {
        for beacon in [originBeacon, dailyBeacon, aiBeacon] {
            for r in beacon.ripples {
                r.removeAllAnimations()
                r.opacity = 0
            }
        }
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.masksToBounds = false

        // Soft edge-feathered flat map container
        mapContainer.masksToBounds = false
        edgeFadeMask.type = .radial
        edgeFadeMask.startPoint = CGPoint(x: 0.5, y: 0.5)
        edgeFadeMask.endPoint = CGPoint(x: 1.0, y: 1.0)
        edgeFadeMask.colors = [
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.black.withAlphaComponent(0.65).cgColor,
            NSColor.clear.cgColor
        ]
        edgeFadeMask.locations = [0.0, 0.58, 0.85, 1.0]
        mapContainer.mask = edgeFadeMask
        root.addSublayer(mapContainer)

        gridLinesLayer.fillColor = nil
        gridLinesLayer.lineWidth = 0.55
        gridLinesLayer.lineDashPattern = [2, 6]
        mapContainer.addSublayer(gridLinesLayer)

        landDotsLayer.lineWidth = 0
        mapContainer.addSublayer(landDotsLayer)

        accentDotsLayer.lineWidth = 0
        mapContainer.addSublayer(accentDotsLayer)

        // Setup all 3 beacon clusters (soft glow + concentric outward ripples + glowing core dot + clean pill tag)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .bold)

        for beacon in [originBeacon, dailyBeacon, aiBeacon] {
            beacon.softAura.type = .radial
            beacon.softAura.startPoint = CGPoint(x: 0.5, y: 0.5)
            beacon.softAura.endPoint = CGPoint(x: 1.0, y: 1.0)
            beacon.softAura.isHidden = true
            root.addSublayer(beacon.softAura)

            for ring in beacon.ripples {
                ring.lineWidth = 1.25
                ring.opacity = 0
                ring.isHidden = true
                root.addSublayer(ring)
            }

            beacon.coreDot.isHidden = true
            root.addSublayer(beacon.coreDot)

            beacon.tagBg.lineWidth = 0.65
            beacon.tagBg.isHidden = true
            root.addSublayer(beacon.tagBg)

            beacon.tagText.contentsScale = scale
            beacon.tagText.font = font
            beacon.tagText.fontSize = 9.5
            beacon.tagText.alignmentMode = .center
            beacon.tagText.isWrapped = false
            beacon.tagText.isHidden = true
            root.addSublayer(beacon.tagText)
        }

        applyThemeColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for b in [originBeacon, dailyBeacon, aiBeacon] {
            b.tagText.contentsScale = scale
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyThemeColors()
        rebuild()
    }

    override func layout() {
        super.layout()
        rebuild()
    }

    func configure(
        origin: GeoPoint,
        aiTarget: GeoPoint?,
        dailyTarget: GeoPoint?,
        isConnected: Bool,
        isDirectMode: Bool,
        isAnimating: Bool,
        hasAlert: Bool,
        isWarning: Bool
    ) {
        let next = ConfigState(
            origin: origin,
            aiTarget: aiTarget,
            dailyTarget: dailyTarget,
            isConnected: isConnected,
            isDirectMode: isDirectMode,
            isAnimating: isAnimating,
            hasAlert: hasAlert,
            isWarning: isWarning
        )
        guard config != next else { return }
        config = next
        applyThemeColors()
        rebuild()
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private var aiAccentNSColor: NSColor {
        guard let cfg = config else { return NSColor(AetherTheme.emerald) }
        if cfg.hasAlert { return NSColor(AetherTheme.coral) }
        if cfg.isWarning { return NSColor(AetherTheme.amber) }
        return NSColor(AetherTheme.emerald)
    }

    private func styleBeacon(_ beacon: BeaconNodeLayers, color: NSColor, dark: Bool) {
        beacon.softAura.colors = [
            color.withAlphaComponent(dark ? 0.28 : 0.22).cgColor,
            color.withAlphaComponent(dark ? 0.08 : 0.06).cgColor,
            NSColor.clear.cgColor
        ]
        beacon.softAura.locations = [0.0, 0.55, 1.0]

        for ring in beacon.ripples {
            ring.strokeColor = color.withAlphaComponent(dark ? 0.72 : 0.62).cgColor
            ring.fillColor = color.withAlphaComponent(dark ? 0.14 : 0.10).cgColor
        }

        beacon.coreDot.fillColor = color.cgColor
        beacon.coreDot.shadowColor = color.cgColor
        beacon.coreDot.shadowOpacity = 0.75
        beacon.coreDot.shadowRadius = 5.0
        beacon.coreDot.shadowOffset = .zero

        let pillBg = (dark
            ? NSColor(calibratedWhite: 0.12, alpha: 0.80)
            : NSColor(calibratedWhite: 1.0, alpha: 0.84)).cgColor
        beacon.tagBg.fillColor = pillBg
        beacon.tagBg.strokeColor = color.withAlphaComponent(0.38).cgColor
        beacon.tagText.foregroundColor = color.cgColor
    }

    private func applyThemeColors() {
        let dark = isDarkAppearance
        let aiColor = aiAccentNSColor
        let skyColor = NSColor(AetherTheme.sky)
        let isDirect = config?.isDirectMode ?? false

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if dark {
            gridLinesLayer.strokeColor = NSColor.white.withAlphaComponent(0.05).cgColor
            landDotsLayer.fillColor = NSColor(calibratedRed: 0.56, green: 0.78, blue: 0.78, alpha: 0.24).cgColor
            accentDotsLayer.fillColor = NSColor(calibratedRed: 0.44, green: 0.86, blue: 0.78, alpha: 0.40).cgColor
        } else {
            gridLinesLayer.strokeColor = NSColor(calibratedRed: 0.08, green: 0.30, blue: 0.36, alpha: 0.06).cgColor
            landDotsLayer.fillColor = NSColor(calibratedRed: 0.10, green: 0.40, blue: 0.44, alpha: 0.22).cgColor
            accentDotsLayer.fillColor = NSColor(calibratedRed: 0.06, green: 0.54, blue: 0.48, alpha: 0.36).cgColor
        }

        let originColor = isDirect
            ? NSColor(AetherTheme.emerald)
            : (dark ? NSColor(calibratedWhite: 0.88, alpha: 0.92) : NSColor(calibratedRed: 0.16, green: 0.36, blue: 0.44, alpha: 0.90))

        styleBeacon(originBeacon, color: originColor, dark: dark)
        styleBeacon(aiBeacon, color: aiColor, dark: dark)
        styleBeacon(dailyBeacon, color: skyColor, dark: dark)

        CATransaction.commit()
    }

    // MARK: - Map Projection Helpers

    private static func normalizedUV(lat: Double, lon: Double) -> (u: Double, v: Double) {
        var shifted = lon
        if shifted < minLon { shifted += 360.0 }
        let u = (shifted - minLon) / lonSpan
        let clampedLat = min(maxLat, max(minLat, lat))
        let v = (maxLat - clampedLat) / (maxLat - minLat)
        return (u, v)
    }

    private func mapFrame(in bounds: CGRect) -> CGRect {
        let padX: CGFloat = 10
        let padY: CGFloat = 6
        let availW = max(10, bounds.width - padX * 2)
        let availH = max(10, bounds.height - padY * 2)
        let targetAspect: CGFloat = 2.05
        let w: CGFloat
        let h: CGFloat
        if availW / availH > targetAspect {
            h = availH
            w = h * targetAspect
        } else {
            w = availW
            h = w / targetAspect
        }
        return CGRect(
            x: bounds.midX - w * 0.5,
            y: bounds.midY - h * 0.5 + 8,
            width: w,
            height: h
        )
    }

    private func project(_ geo: GeoPoint, in rect: CGRect) -> CGPoint {
        let uv = Self.normalizedUV(lat: geo.lat, lon: geo.lon)
        return CGPoint(
            x: rect.minX + CGFloat(uv.u) * rect.width,
            y: rect.minY + CGFloat(uv.v) * rect.height
        )
    }

    private func placeBeaconNode(
        _ beacon: BeaconNodeLayers,
        at pt: CGPoint,
        label: String,
        dotRadius: CGFloat,
        maxRippleRadius: CGFloat,
        tagOffsetY: CGFloat,
        visible: Bool
    ) {
        beacon.softAura.isHidden = !visible
        beacon.coreDot.isHidden = !visible
        beacon.tagBg.isHidden = !visible
        beacon.tagText.isHidden = !visible
        for ring in beacon.ripples {
            ring.isHidden = !visible
        }
        guard visible else { return }

        let auraR = maxRippleRadius * 0.62
        beacon.softAura.frame = CGRect(x: pt.x - auraR, y: pt.y - auraR, width: auraR * 2, height: auraR * 2)

        beacon.coreDot.bounds = CGRect(x: 0, y: 0, width: dotRadius * 2, height: dotRadius * 2)
        beacon.coreDot.position = pt
        beacon.coreDot.path = CGPath(ellipseIn: beacon.coreDot.bounds, transform: nil)

        for ring in beacon.ripples {
            ring.bounds = CGRect(x: 0, y: 0, width: maxRippleRadius * 2, height: maxRippleRadius * 2)
            ring.position = pt
            ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
        }

        beacon.tagText.string = label
        let pillW: CGFloat = max(32, CGFloat(label.count) * 6.4 + 14)
        let pillH: CGFloat = 17
        let rect = CGRect(x: pt.x - pillW * 0.5, y: pt.y + tagOffsetY - pillH * 0.5, width: pillW, height: pillH)
        beacon.tagBg.frame = bounds
        beacon.tagBg.path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        beacon.tagText.frame = CGRect(x: rect.minX, y: rect.minY + 2.5, width: rect.width, height: rect.height - 2)
    }

    private func startOutwardRipples(on beacon: BeaconNodeLayers, duration: CFTimeInterval, phaseShift: CFTimeInterval = 0) {
        let count = beacon.ripples.count
        guard count > 0 else { return }
        let strideSec = duration / Double(count)

        for (i, ring) in beacon.ripples.enumerated() {
            guard !ring.isHidden else { continue }
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.14
            scale.toValue = 1.0

            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.82, 0.36, 0.0]
            opacity.keyTimes = [0.0, 0.14, 0.62, 1.0]

            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = duration
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.timeOffset = phaseShift + Double(i) * strideSec
            group.isRemovedOnCompletion = false
            ring.add(group, forKey: "aether.map.ripple")
        }
    }

    private func rebuild() {
        let w = bounds.width
        let h = bounds.height
        guard w > 40, h > 40 else { return }

        let rect = mapFrame(in: bounds)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        mapContainer.frame = bounds
        edgeFadeMask.frame = bounds.insetBy(dx: -12, dy: -12)

        // Subtle latitude reference hairlines
        let gridPath = CGMutablePath()
        for lat in [-30.0, 0.0, 30.0, 60.0] {
            let y = rect.minY + CGFloat((Self.maxLat - lat) / (Self.maxLat - Self.minLat)) * rect.height
            gridPath.move(to: CGPoint(x: rect.minX, y: y))
            gridPath.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        gridLinesLayer.frame = bounds
        gridLinesLayer.path = gridPath

        // Uniform crisp dot-matrix world map
        let baseDots = CGMutablePath()
        let hubDots = CGMutablePath()
        let rBase: CGFloat = max(1.05, min(1.55, rect.width * 0.0021))
        let rHub: CGFloat = rBase * 1.12
        for d in Self.staticMapDots {
            let x = rect.minX + CGFloat(d.u) * rect.width
            let y = rect.minY + CGFloat(d.v) * rect.height
            if d.isHubRegion {
                hubDots.addEllipse(in: CGRect(x: x - rHub, y: y - rHub, width: rHub * 2, height: rHub * 2))
            } else {
                baseDots.addEllipse(in: CGRect(x: x - rBase, y: y - rBase, width: rBase * 2, height: rBase * 2))
            }
        }
        landDotsLayer.frame = bounds
        landDotsLayer.path = baseDots
        accentDotsLayer.frame = bounds
        accentDotsLayer.path = hubDots

        guard let cfg = config else {
            CATransaction.commit()
            return
        }

        let pOrigin = project(cfg.origin, in: rect)
        let showProxyNodes = cfg.isConnected && !cfg.isDirectMode

        placeBeaconNode(
            originBeacon,
            at: pOrigin,
            label: cfg.origin.label,
            dotRadius: 4.0,
            maxRippleRadius: cfg.isDirectMode ? 36.0 : 28.0,
            tagOffsetY: 18,
            visible: true
        )

        let sameSpot: Bool = {
            guard let a = cfg.aiTarget, let d = cfg.dailyTarget else { return false }
            return abs(a.lat - d.lat) < 4.0 && abs(a.lon - d.lon) < 4.0
        }()

        if let aiTarget = cfg.aiTarget {
            let pAI = project(aiTarget, in: rect)
            placeBeaconNode(
                aiBeacon,
                at: pAI,
                label: "AI · \(aiTarget.label)",
                dotRadius: 4.6,
                maxRippleRadius: 44.0,
                tagOffsetY: -20,
                visible: showProxyNodes
            )
        } else {
            placeBeaconNode(aiBeacon, at: .zero, label: "", dotRadius: 0, maxRippleRadius: 0, tagOffsetY: 0, visible: false)
        }

        if let dailyTarget = cfg.dailyTarget {
            let rawDaily = project(dailyTarget, in: rect)
            let pDaily = sameSpot ? CGPoint(x: rawDaily.x + 8, y: rawDaily.y + 8) : rawDaily
            placeBeaconNode(
                dailyBeacon,
                at: pDaily,
                label: dailyTarget.label,
                dotRadius: 4.0,
                maxRippleRadius: 36.0,
                tagOffsetY: 18,
                visible: showProxyNodes
            )
        } else {
            placeBeaconNode(dailyBeacon, at: .zero, label: "", dotRadius: 0, maxRippleRadius: 0, tagOffsetY: 0, visible: false)
        }

        CATransaction.commit()

        // GPU Concentric Outward Ripples (0% CPU when hidden/occluded)
        stopAnimations()
        guard cfg.isAnimating, cfg.isConnected else { return }

        startOutwardRipples(on: originBeacon, duration: cfg.isDirectMode ? 3.2 : 3.8, phaseShift: 0.2)
        if showProxyNodes {
            startOutwardRipples(on: aiBeacon, duration: 3.3, phaseShift: 0.0)
            startOutwardRipples(on: dailyBeacon, duration: 3.7, phaseShift: 1.1)
        }
    }

    // MARK: - Clean Continent Polygons & Screen-Uniform Dot Matrix

    private static func makeContinentPolygons() -> [[(Double, Double)]] {
        [
            // North America
            [(70, -162), (71, -135), (68, -95), (60, -64), (47, -53), (42, -70), (35, -75),
             (25, -80), (29, -85), (29, -95), (21, -97), (15, -88), (8, -79), (15, -93),
             (20, -105), (32, -117), (40, -124), (49, -125), (60, -148), (64, -165)],
            // Greenland
            [(74, -42), (73, -20), (65, -36), (60, -44), (68, -54), (74, -64)],
            // South America
            [(10, -75), (10, -62), (0, -50), (-6, -35), (-18, -39), (-34, -53),
             (-53, -68), (-54, -72), (-38, -73), (-18, -71), (-4, -81), (5, -77)],
            // Eurasia
            [(36, -8), (43, -8), (48, -4), (51, 2), (54, 9), (58, 5), (69, 18), (71, 28),
             (68, 42), (72, 72), (73, 105), (70, 140), (66, 172), (60, 165), (52, 141),
             (43, 134), (39, 128), (35, 129), (38, 121), (31, 122), (22, 114), (20, 106),
             (12, 109), (9, 105), (14, 100), (2, 103), (7, 98), (16, 97), (22, 91),
             (15, 80), (8, 77), (22, 69), (25, 62), (26, 56), (13, 45), (29, 34),
             (36, 36), (36, 27), (40, 26), (41, 19), (45, 13), (40, 15), (44, 8), (36, -5)],
            // UK & Ireland
            [(58, -5), (58, -1), (51, 1), (50, -5), (54, -6)],
            // Japan
            [(44, 145), (42, 141), (36, 140), (33, 135), (31, 130), (35, 133), (40, 140)],
            // Taiwan & Philippines
            [(25.2, 121.8), (22, 121), (22.5, 120.2), (25.2, 121)],
            [(18, 121), (14, 123), (7, 126), (8, 122), (14, 120)],
            // Indonesia
            [(5, 96), (-5, 105), (-8, 115), (-6, 106), (2, 99)],
            [(6, 117), (1, 118), (-3, 115), (-2, 110), (3, 112)],
            // Africa
            [(36, -5), (37, 10), (32, 15), (31, 32), (22, 37), (12, 44), (11, 51),
             (-2, 41), (-15, 40), (-26, 33), (-34, 24), (-34, 18), (-18, 12),
             (-6, 12), (4, 9), (5, -4), (11, -7), (21, -7), (32, -7)],
            // Madagascar
            [(-12, 49), (-16, 50), (-25, 47), (-25, 44), (-16, 45)],
            // Australia & New Zealand
            [(-12, 131), (-12, 136), (-16, 145), (-26, 153), (-38, 148), (-37, 140),
             (-34, 115), (-22, 114), (-16, 124)],
            [(-35, 174), (-41, 175), (-46, 168), (-42, 171)]
        ]
    }

    private static func buildUniformMapGrid() -> [(u: Double, v: Double, isHubRegion: Bool)] {
        let cols = 96
        let rows = 46
        var out: [(Double, Double, Bool)] = []
        out.reserveCapacity(1400)

        for r in 0..<rows {
            let v = (Double(r) + 0.5) / Double(rows)
            let lat = maxLat - v * (maxLat - minLat)
            for c in 0..<cols {
                let u = (Double(c) + 0.5) / Double(cols)
                var lon = minLon + u * lonSpan
                if lon > 180.0 { lon -= 360.0 }
                if landPolygons.contains(where: { pointInPolygon(lat: lat, lon: lon, poly: $0) }) {
                    let isEastAsia = (lat >= 18 && lat <= 44 && lon >= 102 && lon <= 146)
                    let isNorthAmerica = (lat >= 25 && lat <= 50 && lon >= -126 && lon <= -70)
                    out.append((u, v, isEastAsia || isNorthAmerica))
                }
            }
        }
        return out
    }

    private static func pointInPolygon(lat: Double, lon: Double, poly: [(Double, Double)]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let yi = poly[i].0, xi = poly[i].1
            let yj = poly[j].0, xj = poly[j].1
            let intersects = ((yi > lat) != (yj > lat))
                && (lon < (xj - xi) * (lat - yi) / ((yj - yi) + 1e-12) + xi)
            if intersects { inside.toggle() }
            j = i
        }
        return inside
    }
}
