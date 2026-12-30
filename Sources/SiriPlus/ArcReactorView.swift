import UIKit

private final class WeakDisplayLinkProxy: NSObject {
    weak var target: ArcReactorView?
    init(target: ArcReactorView) { self.target = target }
    @objc func tick(_ link: CADisplayLink) {
        target?.onDisplayTick(link)
    }
}

enum ArcReactorState: Equatable {
    case idle
    case listening
    case thinking
    case speaking
}

/// High-detail Iron Man 3 (Mark XLII) Triangular Arc Reactor:
/// - Multi-beveled machined gunmetal-titanium circular housing
/// - 6 independent outer glowing wedge cells (3 twin pairs around the perimeter) + curved titanium bridge arches
/// - Bold double-beveled inverted triangle frame with signature Iron Man 3 midpoint clasps & corner notches
/// - Luminous cyan triangular plasma chamber + ice-white 3-blade Y-shaped energy core + hot nucleus
/// - 60 FPS CADisplayLink syllable-onset detector driving layered core flash, symmetric outer wedge surges,
///   rotating telemetry micro-arcs, and concentric outward cyan ripple rings on every spoken word/syllable.
final class ArcReactorView: UIView {
    // Base & glow layers
    private let auraGlowLayer = CAShapeLayer()
    private let outerChassisLayer = CAShapeLayer()
    private let outerBevelLayer = CAShapeLayer()
    private let innerGrooveLayer = CAShapeLayer()

    // 6 independent Iron Man 3 outer wedge light cells (3 twin pairs)
    private var outerWedgeLayers: [CAShapeLayer] = []
    private let bridgeArchesLayer = CAShapeLayer()

    // Inverted Iron Man 3 notched triangle frame & luminous plasma core
    private let triangleArmorLayer = CAShapeLayer()
    private let triangleClaspsLayer = CAShapeLayer()
    private let plasmaChamberLayer = CAShapeLayer()
    private let innerTriangleRailLayer = CAShapeLayer()
    private let triLobeCoreLayer = CAShapeLayer()
    private let centerNucleusLayer = CAShapeLayer()

    // Dynamic HUD overlays (rotating telemetry arcs + per-syllable shockwave ripple)
    private let telemetryArcLayer = CAShapeLayer()
    private let shockwaveLayer = CAShapeLayer()

    private(set) var reactorState: ArcReactorState = .idle
    private var displayLink: CADisplayLink?

    // Real-time 60 FPS voice envelope & syllable transient detection
    private var targetLevel: CGFloat = 0.0
    private var fastEnvelope: CGFloat = 0.0
    private var slowEnvelope: CGFloat = 0.0
    private var syllableFlash: CGFloat = 0.0
    private var lastRippleTime: CFTimeInterval = 0
    private var spinAngle: CGFloat = 0.0
    private var phaseClock: CGFloat = 0.0

    // Iron Man 3 steel-blue titanium & electric arc cyan palette
    private let arcCyan = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 1.0)         // #00E5FF
    private let plasmaBlue = UIColor(red: 0.08, green: 0.68, blue: 0.98, alpha: 1.0)     // #14ADFA
    private let iceWhite = UIColor(red: 0.94, green: 0.996, blue: 1.0, alpha: 1.0)       // #F0FEFF
    private let listenAmber = UIColor(red: 0.98, green: 0.66, blue: 0.08, alpha: 1.0)    // #FAA814
    private let listenWarmCore = UIColor(red: 1.0, green: 0.96, blue: 0.82, alpha: 1.0)
    private let chassisDark = UIColor(red: 0.035, green: 0.062, blue: 0.102, alpha: 1.0) // #09101A
    private let steelBevel = UIColor(red: 0.34, green: 0.50, blue: 0.66, alpha: 1.0)     // #5780A8
    private let steelRimHighlight = UIColor(red: 0.56, green: 0.76, blue: 0.92, alpha: 0.85)
    private let armorTitanium = UIColor(red: 0.11, green: 0.18, blue: 0.27, alpha: 1.0)  // #1C2E45
    private let armorEdge = UIColor(red: 0.42, green: 0.62, blue: 0.78, alpha: 0.90)

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        stopDisplayLink()
    }

    private func commonInit() {
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = false

        layer.addSublayer(auraGlowLayer)
        layer.addSublayer(outerChassisLayer)
        layer.addSublayer(innerGrooveLayer)

        for _ in 0..<6 {
            let cell = CAShapeLayer()
            layer.addSublayer(cell)
            outerWedgeLayers.append(cell)
        }

        for sub in [
            bridgeArchesLayer,
            triangleArmorLayer,
            plasmaChamberLayer,
            innerTriangleRailLayer,
            triLobeCoreLayer,
            centerNucleusLayer,
            triangleClaspsLayer,
            outerBevelLayer,
            telemetryArcLayer,
            shockwaveLayer
        ] {
            layer.addSublayer(sub)
        }

        shockwaveLayer.opacity = 0.0
        applyVisualFrame(fast: 0.0, flash: 0.0)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else if reactorState != .idle {
            startDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildIronMan3Geometry()
        applyVisualFrame(fast: fastEnvelope, flash: syllableFlash)
    }

    func setState(_ newState: ArcReactorState) {
        guard reactorState != newState else { return }
        reactorState = newState

        if newState == .idle {
            targetLevel = 0.0
            fastEnvelope = 0.0
            slowEnvelope = 0.0
            syllableFlash = 0.0
            stopDisplayLink()
            applyVisualFrame(fast: 0.0, flash: 0.0)
        } else {
            startDisplayLink()
            applyVisualFrame(fast: fastEnvelope, flash: syllableFlash)
        }
    }

    func updateAudioLevel(_ rawLevel: Float) {
        let clamped = CGFloat(min(1.0, max(0.0, rawLevel)))
        targetLevel = clamped
        if reactorState != .idle && displayLink == nil {
            startDisplayLink()
        }
    }

    // MARK: - 60 FPS Voice-Reactive Loop & Syllable Onset Detector

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let proxy = WeakDisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(WeakDisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func onDisplayTick(_ link: CADisplayLink) {
        let dt = CGFloat(min(0.05, max(0.008, link.targetTimestamp - link.timestamp)))
        phaseClock += dt

        switch reactorState {
        case .idle:
            stopDisplayLink()
            return

        case .thinking:
            spinAngle += dt * 4.2
            let breathe = 0.28 + 0.18 * sin(phaseClock * 4.5)
            fastEnvelope = breathe
            syllableFlash = 0.0
            applyVisualFrame(fast: fastEnvelope, flash: 0.0)

        case .speaking, .listening:
            // Fast envelope tracks crisp word/syllable attacks & inter-word dips
            let attack: CGFloat = (targetLevel > fastEnvelope) ? 0.72 : 0.30
            fastEnvelope += (targetLevel - fastEnvelope) * attack
            slowEnvelope += (targetLevel - slowEnvelope) * 0.11

            // Detect distinct syllable / word onset transients
            let transient = fastEnvelope - slowEnvelope
            let now = CACurrentMediaTime()
            if transient > 0.065 && fastEnvelope > 0.14 && (now - lastRippleTime) > 0.115 {
                syllableFlash = min(1.0, 0.55 + fastEnvelope * 0.55)
                lastRippleTime = now
                fireSyllableShockwave(intensity: fastEnvelope)
            } else {
                syllableFlash = max(0.0, syllableFlash - dt * 4.8)
            }

            // Smooth telemetry rim rotation accelerates slightly with vocal cadence
            let speed: CGFloat = (reactorState == .speaking) ? (1.1 + fastEnvelope * 3.6) : (1.5 + fastEnvelope * 2.5)
            spinAngle += dt * speed
            applyVisualFrame(fast: fastEnvelope, flash: syllableFlash)
        }
    }

    private func fireSyllableShockwave(intensity: CGFloat) {
        let isListen = (reactorState == .listening)
        let ringColor = isListen ? listenAmber : arcCyan

        shockwaveLayer.removeAllAnimations()
        shockwaveLayer.strokeColor = ringColor.cgColor

        let scaleAnim = CABasicAnimation(keyPath: "transform.scale")
        scaleAnim.fromValue = 0.48
        scaleAnim.toValue = 1.24 + 0.10 * intensity

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = Float(min(0.92, 0.45 + 0.50 * intensity))
        fadeAnim.toValue = 0.0

        let widthAnim = CABasicAnimation(keyPath: "lineWidth")
        widthAnim.fromValue = max(1.6, min(bounds.width, bounds.height) * 0.045)
        widthAnim.toValue = 0.4

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, fadeAnim, widthAnim]
        group.duration = 0.25
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true
        shockwaveLayer.add(group, forKey: "syllableRipple")
    }

    // MARK: - Iron Man 3 (Mark XLII) Exact Geometry

    private func rebuildIronMan3Geometry() {
        let side = min(bounds.width, bounds.height)
        guard side > 6 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = side * 0.5

        let allLayers: [CAShapeLayer] = [
            auraGlowLayer, outerChassisLayer, innerGrooveLayer,
            bridgeArchesLayer, triangleArmorLayer, triangleClaspsLayer,
            plasmaChamberLayer, innerTriangleRailLayer, triLobeCoreLayer,
            centerNucleusLayer, outerBevelLayer, telemetryArcLayer, shockwaveLayer
        ] + outerWedgeLayers

        for l in allLayers {
            l.bounds = bounds
            l.position = center
        }

        // 1. Outward ambient halo behind the circular chassis
        let haloPath = UIBezierPath(arcCenter: center, radius: r * 0.96, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        auraGlowLayer.path = haloPath.cgPath
        auraGlowLayer.fillColor = UIColor.clear.cgColor
        auraGlowLayer.strokeColor = arcCyan.cgColor
        auraGlowLayer.lineWidth = max(1.5, side * 0.03)
        auraGlowLayer.shadowColor = arcCyan.cgColor
        auraGlowLayer.shadowOffset = .zero

        // 2. Dark machined gunmetal-titanium circular housing + deep drop shadow
        let bodyPath = UIBezierPath(arcCenter: center, radius: r * 0.98, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        outerChassisLayer.path = bodyPath.cgPath
        outerChassisLayer.fillColor = chassisDark.cgColor
        outerChassisLayer.shadowColor = UIColor.black.cgColor
        outerChassisLayer.shadowOpacity = 0.65
        outerChassisLayer.shadowRadius = side * 0.12
        outerChassisLayer.shadowOffset = CGSize(width: 0, height: 3)

        // 3. Recessed circular dark track where the 6 outer wedge cells sit
        let groovePath = UIBezierPath(arcCenter: center, radius: r * 0.88, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        innerGrooveLayer.path = groovePath.cgPath
        innerGrooveLayer.fillColor = UIColor(red: 0.02, green: 0.04, blue: 0.07, alpha: 1.0).cgColor
        innerGrooveLayer.strokeColor = steelBevel.withAlphaComponent(0.55).cgColor
        innerGrooveLayer.lineWidth = max(0.8, side * 0.018)

        // 4. Outer metallic double-bevel rim (Iron Man 3 brushed silver-steel look)
        let rimPath = UIBezierPath(arcCenter: center, radius: r * 0.955, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        outerBevelLayer.path = rimPath.cgPath
        outerBevelLayer.fillColor = UIColor.clear.cgColor
        outerBevelLayer.strokeColor = steelRimHighlight.cgColor
        outerBevelLayer.lineWidth = max(1.6, side * 0.038)

        // 5. SIX independent Iron Man 3 outer curved-trapezoid wedge light cells
        // Positioned in 3 twin pairs centered at -90° (top), +30° (bottom-right), +150° (bottom-left)
        let pairCentersDeg: [CGFloat] = [-90, 30, 150]
        let cellSpecs: [(CGFloat, CGFloat)] = [(-40, -6), (6, 40)] // twin cells separated by center rib
        let rInnerWedge = r * 0.68
        let rOuterWedge = r * 0.86
        var cellIndex = 0
        for midDeg in pairCentersDeg {
            for (dStart, dEnd) in cellSpecs {
                let a1 = (midDeg + dStart) * .pi / 180
                let a2 = (midDeg + dEnd) * .pi / 180
                let wedge = annularWedgePath(center: center, innerRadius: rInnerWedge, outerRadius: rOuterWedge, startAngle: a1, endAngle: a2)
                let cellLayer = outerWedgeLayers[cellIndex]
                cellLayer.path = wedge.cgPath
                cellLayer.fillColor = plasmaBlue.cgColor
                cellLayer.strokeColor = iceWhite.withAlphaComponent(0.55).cgColor
                cellLayer.lineWidth = max(0.5, side * 0.010)
                cellIndex += 1
            }
        }

        // 6. Three curved metallic bridge arches framing the 3 outer zones (Iron Man 3 signature detail)
        let archPath = UIBezierPath()
        for midDeg in pairCentersDeg {
            let a1 = (midDeg - 44) * .pi / 180
            let a2 = (midDeg + 44) * .pi / 180
            let outerArch = UIBezierPath(arcCenter: center, radius: r * 0.895, startAngle: a1, endAngle: a2, clockwise: true)
            archPath.append(outerArch)
            // Center radial rib splitting each twin wedge pair
            let ribRad = midDeg * .pi / 180
            archPath.move(to: CGPoint(x: center.x + cos(ribRad) * (r * 0.64), y: center.y + sin(ribRad) * (r * 0.64)))
            archPath.addLine(to: CGPoint(x: center.x + cos(ribRad) * (r * 0.91), y: center.y + sin(ribRad) * (r * 0.91)))
        }
        bridgeArchesLayer.path = archPath.cgPath
        bridgeArchesLayer.fillColor = UIColor.clear.cgColor
        bridgeArchesLayer.strokeColor = steelBevel.cgColor
        bridgeArchesLayer.lineWidth = max(1.4, side * 0.032)
        bridgeArchesLayer.lineCap = .round

        // 7. Bold Iron Man 3 Inverted Triangle Armor Housing (pointing DOWN)
        let armorTriR = r * 0.78
        let aTL = point(center: center, radius: armorTriR, angleDeg: -150)
        let aTR = point(center: center, radius: armorTriR, angleDeg: -30)
        let aBT = point(center: center, radius: armorTriR, angleDeg: 90)

        let armorTri = roundedTrianglePath(points: [aTL, aTR, aBT], cornerRadius: r * 0.11)
        triangleArmorLayer.path = armorTri.cgPath
        triangleArmorLayer.fillColor = armorTitanium.cgColor
        triangleArmorLayer.strokeColor = armorEdge.cgColor
        triangleArmorLayer.lineWidth = max(1.4, side * 0.030)

        // 8. Luminous Cyan Triangular Plasma Chamber inside the armor frame
        let chamberR = r * 0.60
        let pTL = point(center: center, radius: chamberR, angleDeg: -150)
        let pTR = point(center: center, radius: chamberR, angleDeg: -30)
        let pBT = point(center: center, radius: chamberR, angleDeg: 90)
        let chamberPath = roundedTrianglePath(points: [pTL, pTR, pBT], cornerRadius: r * 0.06)
        plasmaChamberLayer.path = chamberPath.cgPath
        plasmaChamberLayer.fillColor = plasmaBlue.cgColor
        plasmaChamberLayer.strokeColor = arcCyan.cgColor
        plasmaChamberLayer.lineWidth = max(1.0, side * 0.022)

        // 9. Inner Bright Cyan Triangular Rail Frame (double-frame look of Iron Man 3)
        let railR = r * 0.51
        let rTL = point(center: center, radius: railR, angleDeg: -150)
        let rTR = point(center: center, radius: railR, angleDeg: -30)
        let rBT = point(center: center, radius: railR, angleDeg: 90)
        let railPath = roundedTrianglePath(points: [rTL, rTR, rBT], cornerRadius: r * 0.05)
        innerTriangleRailLayer.path = railPath.cgPath
        innerTriangleRailLayer.fillColor = arcCyan.withAlphaComponent(0.32).cgColor
        innerTriangleRailLayer.strokeColor = iceWhite.withAlphaComponent(0.88).cgColor
        innerTriangleRailLayer.lineWidth = max(1.2, side * 0.026)

        // 10. Signature Iron Man 3 Tri-Lobe / Y-Shaped White-Cyan Energy Core inside the triangle
        let lobePath = UIBezierPath()
        let lobeAngles: [CGFloat] = [-150, -30, 90]
        let lobeTipR = r * 0.44
        let lobeShoulderR = r * 0.16
        for ang in lobeAngles {
            let tip = point(center: center, radius: lobeTipR, angleDeg: ang)
            let leftS = point(center: center, radius: lobeShoulderR, angleDeg: ang - 48)
            let rightS = point(center: center, radius: lobeShoulderR, angleDeg: ang + 48)
            lobePath.move(to: center)
            lobePath.addLine(to: leftS)
            lobePath.addLine(to: tip)
            lobePath.addLine(to: rightS)
            lobePath.close()
        }
        triLobeCoreLayer.path = lobePath.cgPath
        triLobeCoreLayer.fillColor = iceWhite.cgColor
        triLobeCoreLayer.shadowColor = arcCyan.cgColor
        triLobeCoreLayer.shadowOffset = .zero

        // 11. Incandescent Center Triangular Nucleus (hottest point that snaps brightest per syllable)
        let nucR = r * 0.21
        let nTL = point(center: center, radius: nucR, angleDeg: -150)
        let nTR = point(center: center, radius: nucR, angleDeg: -30)
        let nBT = point(center: center, radius: nucR, angleDeg: 90)
        centerNucleusLayer.path = roundedTrianglePath(points: [nTL, nTR, nBT], cornerRadius: r * 0.04).cgPath
        centerNucleusLayer.fillColor = UIColor.white.cgColor
        centerNucleusLayer.shadowColor = arcCyan.cgColor
        centerNucleusLayer.shadowOffset = .zero

        // 12. Signature Iron Man 3 Midpoint Metallic Clasps clamping inward onto the 3 triangle sides
        let claspPath = UIBezierPath()
        let sideMidAngles: [CGFloat] = [-90, 30, 150]
        for midDeg in sideMidAngles {
            let outerPt = point(center: center, radius: r * 0.56, angleDeg: midDeg)
            let innerPt = point(center: center, radius: r * 0.34, angleDeg: midDeg)
            let perpRad = (midDeg + 90) * .pi / 180
            let halfW = r * 0.055
            let dx = cos(perpRad) * halfW
            let dy = sin(perpRad) * halfW
            claspPath.move(to: CGPoint(x: outerPt.x - dx, y: outerPt.y - dy))
            claspPath.addLine(to: CGPoint(x: outerPt.x + dx, y: outerPt.y + dy))
            claspPath.addLine(to: CGPoint(x: innerPt.x + dx * 0.55, y: innerPt.y + dy * 0.55))
            claspPath.addLine(to: CGPoint(x: innerPt.x - dx * 0.55, y: innerPt.y - dy * 0.55))
            claspPath.close()
        }
        triangleClaspsLayer.path = claspPath.cgPath
        triangleClaspsLayer.fillColor = armorTitanium.cgColor
        triangleClaspsLayer.strokeColor = steelRimHighlight.cgColor
        triangleClaspsLayer.lineWidth = max(0.7, side * 0.015)

        // 13. Dual Opposing Rotating Precision Telemetry Micro-Arcs around outer bezel
        let telPath = UIBezierPath()
        let telR = r * 0.995
        telPath.append(UIBezierPath(arcCenter: center, radius: telR, startAngle: -0.35, endAngle: 0.35, clockwise: true))
        telPath.append(UIBezierPath(arcCenter: center, radius: telR, startAngle: .pi - 0.35, endAngle: .pi + 0.35, clockwise: true))
        telemetryArcLayer.path = telPath.cgPath
        telemetryArcLayer.fillColor = UIColor.clear.cgColor
        telemetryArcLayer.strokeColor = arcCyan.cgColor
        telemetryArcLayer.lineWidth = max(1.6, side * 0.030)
        telemetryArcLayer.lineCap = .round

        // 14. Concentric Per-Syllable Shockwave Ripple Ring
        let wavePath = UIBezierPath(arcCenter: center, radius: r * 0.92, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        shockwaveLayer.path = wavePath.cgPath
        shockwaveLayer.fillColor = UIColor.clear.cgColor
        shockwaveLayer.strokeColor = arcCyan.cgColor
        shockwaveLayer.lineWidth = max(1.5, side * 0.035)
    }

    private func annularWedgePath(center: CGPoint, innerRadius: CGFloat, outerRadius: CGFloat, startAngle: CGFloat, endAngle: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.addArc(withCenter: center, radius: outerRadius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        path.addArc(withCenter: center, radius: innerRadius, startAngle: endAngle, endAngle: startAngle, clockwise: false)
        path.close()
        return path
    }

    private func point(center: CGPoint, radius: CGFloat, angleDeg: CGFloat) -> CGPoint {
        let rad = angleDeg * .pi / 180.0
        return CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
    }

    private func roundedTrianglePath(points: [CGPoint], cornerRadius: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        guard points.count == 3 else { return path }
        for i in 0..<3 {
            let prev = points[(i + 2) % 3]
            let curr = points[i]
            let next = points[(i + 1) % 3]

            let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let len1 = max(0.001, hypot(v1.x, v1.y))
            let len2 = max(0.001, hypot(v2.x, v2.y))
            let cr = min(cornerRadius, min(len1, len2) * 0.35)

            let start = CGPoint(x: curr.x + v1.x / len1 * cr, y: curr.y + v1.y / len1 * cr)
            let end = CGPoint(x: curr.x + v2.x / len2 * cr, y: curr.y + v2.y / len2 * cr)

            if i == 0 {
                path.move(to: start)
            } else {
                path.addLine(to: start)
            }
            path.addQuadCurve(to: end, controlPoint: curr)
        }
        path.close()
        return path
    }

    // MARK: - Layered Per-Syllable Visual Modulation

    private func applyVisualFrame(fast: CGFloat, flash: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let energy = min(1.0, max(fast, flash))
        let isListen = (reactorState == .listening)
        let primaryColor = isListen ? listenAmber : arcCyan
        let chamberColor = isListen ? listenAmber : plasmaBlue
        let hotCoreColor = isListen ? listenWarmCore : iceWhite

        switch reactorState {
        case .idle:
            // Dignified steady Mark XLII reactor glow (zero noisy idle flickering)
            auraGlowLayer.opacity = 0.22
            auraGlowLayer.shadowRadius = 4.0
            auraGlowLayer.shadowOpacity = 0.45
            auraGlowLayer.strokeColor = arcCyan.cgColor
            auraGlowLayer.shadowColor = arcCyan.cgColor

            plasmaChamberLayer.fillColor = plasmaBlue.cgColor
            plasmaChamberLayer.opacity = 0.72
            innerTriangleRailLayer.strokeColor = iceWhite.withAlphaComponent(0.75).cgColor
            innerTriangleRailLayer.opacity = 0.78

            triLobeCoreLayer.fillColor = iceWhite.cgColor
            triLobeCoreLayer.opacity = 0.80
            triLobeCoreLayer.shadowRadius = 4.0
            triLobeCoreLayer.shadowOpacity = 0.65
            triLobeCoreLayer.transform = CATransform3DIdentity

            centerNucleusLayer.fillColor = UIColor.white.cgColor
            centerNucleusLayer.opacity = 0.86
            centerNucleusLayer.shadowRadius = 5.0
            centerNucleusLayer.shadowOpacity = 0.75
            centerNucleusLayer.transform = CATransform3DIdentity

            for cell in outerWedgeLayers {
                cell.fillColor = plasmaBlue.cgColor
                cell.opacity = 0.68
            }

            telemetryArcLayer.opacity = 0.0

        case .thinking:
            auraGlowLayer.opacity = Float(0.28 + 0.30 * fast)
            auraGlowLayer.strokeColor = arcCyan.cgColor
            auraGlowLayer.shadowColor = arcCyan.cgColor
            auraGlowLayer.shadowRadius = 7.0
            auraGlowLayer.shadowOpacity = 0.65

            plasmaChamberLayer.fillColor = plasmaBlue.cgColor
            plasmaChamberLayer.opacity = Float(0.55 + 0.35 * fast)
            innerTriangleRailLayer.opacity = Float(0.65 + 0.30 * fast)

            triLobeCoreLayer.fillColor = iceWhite.cgColor
            triLobeCoreLayer.opacity = Float(0.65 + 0.35 * fast)
            triLobeCoreLayer.transform = CATransform3DMakeScale(0.96 + 0.08 * fast, 0.96 + 0.08 * fast, 1.0)

            centerNucleusLayer.opacity = Float(0.72 + 0.28 * fast)
            centerNucleusLayer.transform = CATransform3DMakeScale(0.95 + 0.10 * fast, 0.95 + 0.10 * fast, 1.0)

            // Rotating scan highlight across the 6 outer wedge cells
            for i in 0..<outerWedgeLayers.count {
                let wave = 0.5 + 0.5 * sin(phaseClock * 6.0 - CGFloat(i) * (.pi / 3.0))
                outerWedgeLayers[i].fillColor = arcCyan.cgColor
                outerWedgeLayers[i].opacity = Float(0.32 + 0.60 * wave)
            }

            telemetryArcLayer.strokeColor = arcCyan.cgColor
            telemetryArcLayer.opacity = 0.95
            telemetryArcLayer.transform = CATransform3DMakeRotation(spinAngle, 0, 0, 1)

        case .speaking, .listening:
            // High-contrast per-syllable luminous modulation: dims cleanly in micro-pauses, flashes ice-bright on every word!
            auraGlowLayer.strokeColor = primaryColor.cgColor
            auraGlowLayer.shadowColor = primaryColor.cgColor
            auraGlowLayer.opacity = Float(0.18 + 0.82 * energy)
            auraGlowLayer.shadowRadius = 4.0 + 14.0 * energy
            auraGlowLayer.shadowOpacity = Float(0.30 + 0.70 * energy)

            plasmaChamberLayer.fillColor = chamberColor.cgColor
            plasmaChamberLayer.strokeColor = primaryColor.cgColor
            plasmaChamberLayer.opacity = Float(0.34 + 0.66 * fast)

            innerTriangleRailLayer.strokeColor = hotCoreColor.cgColor
            innerTriangleRailLayer.opacity = Float(0.38 + 0.62 * energy)

            // Y-Core surges outward on every spoken syllable
            let lobeScale = 0.92 + 0.14 * fast + 0.06 * flash
            triLobeCoreLayer.fillColor = hotCoreColor.cgColor
            triLobeCoreLayer.shadowColor = primaryColor.cgColor
            triLobeCoreLayer.opacity = Float(0.42 + 0.58 * energy)
            triLobeCoreLayer.shadowRadius = 4.0 + 10.0 * energy
            triLobeCoreLayer.shadowOpacity = Float(0.45 + 0.55 * energy)
            triLobeCoreLayer.transform = CATransform3DMakeScale(lobeScale, lobeScale, 1.0)

            // Hot white nucleus flashes crisp & bright on syllable onset
            let nucScale = 0.90 + 0.18 * fast + 0.10 * flash
            centerNucleusLayer.fillColor = UIColor.white.cgColor
            centerNucleusLayer.shadowColor = primaryColor.cgColor
            centerNucleusLayer.opacity = Float(0.48 + 0.52 * energy)
            centerNucleusLayer.shadowRadius = 5.0 + 12.0 * energy
            centerNucleusLayer.shadowOpacity = Float(0.55 + 0.45 * energy)
            centerNucleusLayer.transform = CATransform3DMakeScale(nucScale, nucScale, 1.0)

            // 6 outer Iron Man 3 wedge cells illuminate progressively with speech energy & subtle symmetric wave
            for i in 0..<outerWedgeLayers.count {
                let isPrimaryInPair = (i % 2 == 0)
                let threshold: CGFloat = isPrimaryInPair ? 0.10 : 0.24
                let cellEnergy = max(0.0, min(1.0, (energy - threshold) / (1.0 - threshold)))
                let rippleBoost = 0.08 * sin(phaseClock * 14.0 + CGFloat(i) * 1.05) * energy
                let finalCellOp = min(1.0, max(0.22, 0.22 + 0.78 * cellEnergy + rippleBoost))

                outerWedgeLayers[i].fillColor = (cellEnergy > 0.65 ? hotCoreColor : primaryColor).cgColor
                outerWedgeLayers[i].opacity = Float(finalCellOp)
            }

            // Precision dual telemetry arcs rotate smoothly with vocal energy
            telemetryArcLayer.strokeColor = primaryColor.cgColor
            telemetryArcLayer.opacity = Float(0.40 + 0.60 * energy)
            telemetryArcLayer.transform = CATransform3DMakeRotation(spinAngle, 0, 0, 1)
        }

        CATransaction.commit()
    }
}
