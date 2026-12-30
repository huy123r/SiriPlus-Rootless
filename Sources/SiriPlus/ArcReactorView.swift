import UIKit

enum ArcReactorState: Equatable {
    case idle
    case listening
    case thinking
    case speaking
}

/// Custom CoreGraphics/CoreAnimation Mark VI Triangular Arc Reactor matching Iron Man's chest reactor:
/// dark titanium circular housing, 3 curved outer light-arc segments, inverted cyan triangle chamber,
/// 3 radial inner struts, and bright ice-white triangular core that pulses live with J.A.R.V.I.S. voice amplitude.
final class ArcReactorView: UIView {
    private let housingLayer = CAShapeLayer()
    private let outerRingBezelLayer = CAShapeLayer()
    private let telemetrySpinLayer = CAShapeLayer()
    private let outerArcsLayer = CAShapeLayer()
    private let mainTriangleGlowLayer = CAShapeLayer()
    private let strutsLayer = CAShapeLayer()
    private let innerCoreLayer = CAShapeLayer()
    private let innerCoreBorderLayer = CAShapeLayer()

    private(set) var reactorState: ArcReactorState = .idle
    private var smoothedLevel: CGFloat = 0.0

    private let cyanAccent = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 1.0)      // #00E5FF
    private let iceCore = UIColor(red: 0.91, green: 0.99, blue: 1.0, alpha: 1.0)         // #E8FCFF
    private let listenAmber = UIColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)    // #F59E0B
    private let housingDark = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0)    // #080D14
    private let titaniumStrut = UIColor(red: 0.07, green: 0.11, blue: 0.16, alpha: 1.0)  // #121C29

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .clear
        isUserInteractionEnabled = false

        for sub in [
            housingLayer,
            outerArcsLayer,
            mainTriangleGlowLayer,
            strutsLayer,
            innerCoreBorderLayer,
            innerCoreLayer,
            telemetrySpinLayer,
            outerRingBezelLayer
        ] {
            layer.addSublayer(sub)
        }

        applyVisualState(level: 0.0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildGeometry()
    }

    func setState(_ newState: ArcReactorState) {
        guard reactorState != newState else { return }
        reactorState = newState

        if newState == .thinking {
            startThinkingSpin()
        } else {
            stopThinkingSpin()
        }
        applyVisualState(level: newState == .idle ? 0.0 : smoothedLevel)
    }

    func updateAudioLevel(_ rawLevel: Float) {
        let clamped = CGFloat(min(1.0, max(0.0, rawLevel)))
        // Smooth attack / gentle release so reactor light breathes organically with speech
        let alpha: CGFloat = (clamped > smoothedLevel) ? 0.55 : 0.28
        smoothedLevel = smoothedLevel + alpha * (clamped - smoothedLevel)
        applyVisualState(level: smoothedLevel)
    }

    // MARK: - Mark VI Geometry

    private func rebuildGeometry() {
        let side = min(bounds.width, bounds.height)
        guard side > 4 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = side * 0.5

        for l in [housingLayer, outerArcsLayer, mainTriangleGlowLayer, strutsLayer, innerCoreBorderLayer, innerCoreLayer, telemetrySpinLayer, outerRingBezelLayer] {
            l.frame = bounds
        }

        // 1. Dark obsidian circular housing
        let circlePath = UIBezierPath(arcCenter: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        housingLayer.path = circlePath.cgPath
        housingLayer.fillColor = housingDark.cgColor
        housingLayer.shadowColor = UIColor.black.cgColor
        housingLayer.shadowOpacity = 0.55
        housingLayer.shadowRadius = side * 0.12
        housingLayer.shadowOffset = CGSize(width: 0, height: 3)

        // 2. Machined titanium outer bezel rim
        let bezelPath = UIBezierPath(arcCenter: center, radius: r - 1.0, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        outerRingBezelLayer.path = bezelPath.cgPath
        outerRingBezelLayer.fillColor = UIColor.clear.cgColor
        outerRingBezelLayer.strokeColor = UIColor(red: 0.20, green: 0.36, blue: 0.48, alpha: 0.85).cgColor
        outerRingBezelLayer.lineWidth = max(1.2, side * 0.032)

        // 3. Subtle rotating telemetry ring (visible only during .thinking)
        let spinPath = UIBezierPath(arcCenter: center, radius: r - 2.4, startAngle: -.pi * 0.2, endAngle: .pi * 0.45, clockwise: true)
        telemetrySpinLayer.path = spinPath.cgPath
        telemetrySpinLayer.fillColor = UIColor.clear.cgColor
        telemetrySpinLayer.strokeColor = cyanAccent.cgColor
        telemetrySpinLayer.lineWidth = max(1.4, side * 0.036)
        telemetrySpinLayer.lineCap = .round
        telemetrySpinLayer.opacity = (reactorState == .thinking) ? 0.95 : 0.0

        // 4. Three curved outer luminous arc segments (top, bottom-right, bottom-left) separated by 3 dark struts
        let outerArcPath = UIBezierPath()
        let arcR = r * 0.80
        let arcThickness = r * 0.19
        let segmentCentersDeg: [CGFloat] = [-90, 30, 150]
        let halfSpanDeg: CGFloat = 44
        for midDeg in segmentCentersDeg {
            let a1 = (midDeg - halfSpanDeg) * .pi / 180
            let a2 = (midDeg + halfSpanDeg) * .pi / 180
            let seg = UIBezierPath(arcCenter: center, radius: arcR, startAngle: a1, endAngle: a2, clockwise: true)
            outerArcPath.append(seg)
        }
        outerArcsLayer.path = outerArcPath.cgPath
        outerArcsLayer.fillColor = UIColor.clear.cgColor
        outerArcsLayer.strokeColor = cyanAccent.cgColor
        outerArcsLayer.lineWidth = arcThickness
        outerArcsLayer.lineCap = .butt

        // 5. Inverted equilateral triangle light chamber (pointing DOWN, matching the Mark VI photo)
        let outerTriRadius = r * 0.72
        let pTopLeft = point(center: center, radius: outerTriRadius, angleDeg: -150)
        let pTopRight = point(center: center, radius: outerTriRadius, angleDeg: -30)
        let pBottom = point(center: center, radius: outerTriRadius, angleDeg: 90)

        let mainTri = roundedTrianglePath(points: [pTopLeft, pTopRight, pBottom], cornerRadius: r * 0.10)
        mainTriangleGlowLayer.path = mainTri.cgPath
        mainTriangleGlowLayer.fillColor = cyanAccent.cgColor
        mainTriangleGlowLayer.strokeColor = titaniumStrut.cgColor
        mainTriangleGlowLayer.lineWidth = max(1.8, r * 0.10)

        // 6. Three radial titanium struts connecting outer triangle corners to inner core hub
        let innerHubRadius = r * 0.34
        let hTopLeft = point(center: center, radius: innerHubRadius, angleDeg: -150)
        let hTopRight = point(center: center, radius: innerHubRadius, angleDeg: -30)
        let hBottom = point(center: center, radius: innerHubRadius, angleDeg: 90)

        let strutPath = UIBezierPath()
        strutPath.move(to: pTopLeft); strutPath.addLine(to: hTopLeft)
        strutPath.move(to: pTopRight); strutPath.addLine(to: hTopRight)
        strutPath.move(to: pBottom); strutPath.addLine(to: hBottom)
        strutsLayer.path = strutPath.cgPath
        strutsLayer.strokeColor = titaniumStrut.cgColor
        strutsLayer.lineWidth = max(1.8, r * 0.095)
        strutsLayer.lineCap = .round

        // 7. Inner dark-rimmed hub triangle
        let hubTri = roundedTrianglePath(points: [hTopLeft, hTopRight, hBottom], cornerRadius: r * 0.06)
        innerCoreBorderLayer.path = hubTri.cgPath
        innerCoreBorderLayer.fillColor = titaniumStrut.cgColor
        innerCoreBorderLayer.strokeColor = titaniumStrut.cgColor
        innerCoreBorderLayer.lineWidth = max(1.0, r * 0.05)

        // 8. Brightest ice-white triangular inner core
        let coreRadius = r * 0.22
        let cTopLeft = point(center: center, radius: coreRadius, angleDeg: -150)
        let cTopRight = point(center: center, radius: coreRadius, angleDeg: -30)
        let cBottom = point(center: center, radius: coreRadius, angleDeg: 90)
        let coreTri = roundedTrianglePath(points: [cTopLeft, cTopRight, cBottom], cornerRadius: r * 0.04)
        innerCoreLayer.path = coreTri.cgPath
        innerCoreLayer.fillColor = iceCore.cgColor
        innerCoreLayer.shadowColor = cyanAccent.cgColor
        innerCoreLayer.shadowOffset = .zero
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

    // MARK: - Live Luminous State Modulation

    private func applyVisualState(level: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let activeColor: UIColor
        let arcOpacity: Float
        let triOpacity: Float
        let coreShadowRadius: CGFloat
        let coreShadowOpacity: Float
        let coreScale: CGFloat

        switch reactorState {
        case .idle:
            activeColor = cyanAccent
            arcOpacity = 0.72
            triOpacity = 0.78
            coreShadowRadius = 4.0
            coreShadowOpacity = 0.65
            coreScale = 1.0
        case .listening:
            activeColor = listenAmber
            arcOpacity = Float(0.55 + 0.45 * level)
            triOpacity = Float(0.65 + 0.35 * level)
            coreShadowRadius = 5.0 + 8.0 * level
            coreShadowOpacity = Float(0.65 + 0.35 * level)
            coreScale = 1.0 + 0.08 * level
        case .thinking:
            activeColor = cyanAccent
            arcOpacity = 0.58
            triOpacity = 0.70
            coreShadowRadius = 6.0
            coreShadowOpacity = 0.75
            coreScale = 1.0
        case .speaking:
            activeColor = cyanAccent
            arcOpacity = Float(0.45 + 0.55 * level)
            triOpacity = Float(0.55 + 0.45 * level)
            coreShadowRadius = 5.0 + 12.0 * level
            coreShadowOpacity = Float(0.65 + 0.35 * level)
            coreScale = 1.0 + 0.14 * level
        }

        outerArcsLayer.strokeColor = activeColor.cgColor
        outerArcsLayer.opacity = arcOpacity
        mainTriangleGlowLayer.fillColor = activeColor.cgColor
        mainTriangleGlowLayer.opacity = triOpacity

        innerCoreLayer.shadowColor = activeColor.cgColor
        innerCoreLayer.shadowRadius = coreShadowRadius
        innerCoreLayer.shadowOpacity = coreShadowOpacity
        innerCoreLayer.transform = CATransform3DMakeScale(coreScale, coreScale, 1.0)
        telemetrySpinLayer.opacity = (reactorState == .thinking) ? 0.95 : 0.0

        CATransaction.commit()
    }

    private func startThinkingSpin() {
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0
        anim.toValue = CGFloat.pi * 2
        anim.duration = 1.5
        anim.repeatCount = .infinity
        telemetrySpinLayer.add(anim, forKey: "jarvisSpin")
    }

    private func stopThinkingSpin() {
        telemetrySpinLayer.removeAnimation(forKey: "jarvisSpin")
    }
}
