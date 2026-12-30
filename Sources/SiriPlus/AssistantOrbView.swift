import UIKit

enum AssistantOrbState: Equatable {
    case idle
    case listening
    case thinking
    case speaking
}

private final class WeakOrbDisplayProxy: NSObject {
    weak var target: AssistantOrbView?
    init(target: AssistantOrbView) { self.target = target }
    @objc func tick(_ link: CADisplayLink) {
        target?.onDisplayTick(link)
    }
}

/// Liquid Glass Prism Optical Sphere inspired by refracted crystal glass:
/// - Real frosted translucent glass body (`UIVisualEffectView`) blurring live wallpaper/content behind the sphere
/// - Physical Fresnel edge specular crescent + lower glass meniscus refraction + grounded offset drop shadow
/// - Multi-layer 60 FPS organic prismatic spectral caustic ribbon (sapphire -> ice cyan -> white core -> warm gold -> coral -> violet)
///   with counter-phase chromatic dispersion ghost, incandescent vocal core filament, and syllable refraction ripples.
final class AssistantOrbView: UIView {
    // Grounded shadow host & optical glass lens container
    private let shadowLayer = CAShapeLayer()
    private let lensContainer = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let depthGradient = CAGradientLayer()

    // Multi-layer prismatic caustic light inside the optical glass
    private let ambientCausticGlow = CAGradientLayer()
    private let ambientGlowMask = CAShapeLayer()

    private let dispersionGhostGradient = CAGradientLayer()
    private let dispersionGhostMask = CAShapeLayer()

    private let primaryPrismGradient = CAGradientLayer()
    private let primaryPrismMask = CAShapeLayer()

    private let coreFilamentLayer = CAShapeLayer()

    // Physical Fresnel glass rim & curved specular lens reflections
    private let upperSpecularArc = CAShapeLayer()
    private let lowerMeniscusArc = CAShapeLayer()
    private let fresnelRimGradient = CAGradientLayer()
    private let fresnelRimMask = CAShapeLayer()

    // Subtle outward specular pressure ripple fired on distinct spoken syllable peaks
    private let syllableRippleLayer = CAShapeLayer()

    private(set) var orbState: AssistantOrbState = .idle
    private var displayLink: CADisplayLink?

    // 60 FPS organic audio envelope & harmonic wave state
    private var targetLevel: CGFloat = 0.0
    private var fastEnv: CGFloat = 0.0
    private var slowEnv: CGFloat = 0.0
    private var syllableFlash: CGFloat = 0.0
    private var lastRippleTime: CFTimeInterval = 0
    private var phase: CGFloat = 0.0

    // Optical prism spectral palette (matching refracted Liquid Glass reference)
    private let prismSpeakingColors: [CGColor] = [
        UIColor(red: 0.14, green: 0.36, blue: 0.92, alpha: 0.0).cgColor,
        UIColor(red: 0.18, green: 0.68, blue: 1.00, alpha: 0.95).cgColor,
        UIColor(red: 0.94, green: 0.98, blue: 1.00, alpha: 1.00).cgColor,
        UIColor(red: 1.00, green: 0.86, blue: 0.48, alpha: 0.98).cgColor,
        UIColor(red: 0.98, green: 0.46, blue: 0.24, alpha: 0.92).cgColor,
        UIColor(red: 0.62, green: 0.34, blue: 0.95, alpha: 0.0).cgColor
    ]

    private let prismListeningColors: [CGColor] = [
        UIColor(red: 0.95, green: 0.42, blue: 0.12, alpha: 0.0).cgColor,
        UIColor(red: 1.00, green: 0.62, blue: 0.18, alpha: 0.95).cgColor,
        UIColor(red: 1.00, green: 0.97, blue: 0.88, alpha: 1.00).cgColor,
        UIColor(red: 1.00, green: 0.78, blue: 0.30, alpha: 0.96).cgColor,
        UIColor(red: 0.98, green: 0.40, blue: 0.28, alpha: 0.85).cgColor,
        UIColor(red: 0.95, green: 0.32, blue: 0.22, alpha: 0.0).cgColor
    ]

    private let ghostChromaticColors: [CGColor] = [
        UIColor(red: 0.05, green: 0.85, blue: 1.00, alpha: 0.0).cgColor,
        UIColor(red: 0.12, green: 0.88, blue: 1.00, alpha: 0.55).cgColor,
        UIColor(red: 0.98, green: 0.50, blue: 0.28, alpha: 0.50).cgColor,
        UIColor(red: 0.78, green: 0.32, blue: 0.98, alpha: 0.0).cgColor
    ]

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

        // 1. Grounded neutral offset shadow beneath the crystal lens
        shadowLayer.fillColor = UIColor(white: 0.05, alpha: 0.38).cgColor
        shadowLayer.shadowColor = UIColor.black.cgColor
        shadowLayer.shadowOpacity = 0.48
        shadowLayer.shadowRadius = 10.0
        shadowLayer.shadowOffset = CGSize(width: 0, height: 5)
        layer.addSublayer(shadowLayer)

        // 2. Outward specular ripple ring (outside clipped glass sphere)
        syllableRippleLayer.fillColor = UIColor.clear.cgColor
        syllableRippleLayer.strokeColor = UIColor.white.withAlphaComponent(0.65).cgColor
        syllableRippleLayer.opacity = 0.0
        layer.addSublayer(syllableRippleLayer)

        // 3. Circular frosted Liquid Glass lens container
        lensContainer.clipsToBounds = true
        lensContainer.backgroundColor = .clear
        lensContainer.isUserInteractionEnabled = false
        addSubview(lensContainer)

        blurView.isUserInteractionEnabled = false
        lensContainer.addSubview(blurView)

        // Subtle curved optical lens depth shading (darker glass top edge like Dynamic Island reflection, luminous lower lens)
        depthGradient.colors = [
            UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 0.68).cgColor,
            UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 0.32).cgColor,
            UIColor(red: 0.18, green: 0.21, blue: 0.26, alpha: 0.18).cgColor,
            UIColor(red: 0.85, green: 0.90, blue: 0.96, alpha: 0.16).cgColor
        ]
        depthGradient.locations = [0.0, 0.38, 0.72, 1.0]
        depthGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        depthGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        lensContainer.layer.addSublayer(depthGradient)

        // 4. Soft wide ambient caustic bloom inside glass
        ambientCausticGlow.colors = prismSpeakingColors
        ambientCausticGlow.startPoint = CGPoint(x: 0.05, y: 0.45)
        ambientCausticGlow.endPoint = CGPoint(x: 0.95, y: 0.55)
        ambientCausticGlow.mask = ambientGlowMask
        ambientGlowMask.fillColor = UIColor.white.cgColor
        lensContainer.layer.addSublayer(ambientCausticGlow)

        // 5. Secondary chromatic dispersion ghost wave (slightly phase-shifted optical refraction)
        dispersionGhostGradient.colors = ghostChromaticColors
        dispersionGhostGradient.startPoint = CGPoint(x: 0.0, y: 0.5)
        dispersionGhostGradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        dispersionGhostGradient.mask = dispersionGhostMask
        dispersionGhostMask.fillColor = UIColor.white.cgColor
        lensContainer.layer.addSublayer(dispersionGhostGradient)

        // 6. Primary curved prismatic light horizon band
        primaryPrismGradient.colors = prismSpeakingColors
        primaryPrismGradient.startPoint = CGPoint(x: 0.04, y: 0.42)
        primaryPrismGradient.endPoint = CGPoint(x: 0.96, y: 0.58)
        primaryPrismGradient.mask = primaryPrismMask
        primaryPrismMask.fillColor = UIColor.white.cgColor
        lensContainer.layer.addSublayer(primaryPrismGradient)

        // 7. Incandescent white caustic core filament running along the wave spine
        coreFilamentLayer.fillColor = UIColor.white.cgColor
        coreFilamentLayer.shadowColor = UIColor.white.cgColor
        coreFilamentLayer.shadowOffset = .zero
        lensContainer.layer.addSublayer(coreFilamentLayer)

        // 8. Curved upper specular glass reflection & lower glass meniscus caustic
        upperSpecularArc.fillColor = UIColor.clear.cgColor
        upperSpecularArc.strokeColor = UIColor.white.withAlphaComponent(0.32).cgColor
        upperSpecularArc.lineCap = .round
        lensContainer.layer.addSublayer(upperSpecularArc)

        lowerMeniscusArc.fillColor = UIColor.clear.cgColor
        lowerMeniscusArc.strokeColor = UIColor.white.withAlphaComponent(0.45).cgColor
        lowerMeniscusArc.lineCap = .round
        lensContainer.layer.addSublayer(lowerMeniscusArc)

        // 9. Physical Fresnel crystal edge rim (bright top-left & bottom-right glass refraction)
        fresnelRimGradient.colors = [
            UIColor.white.withAlphaComponent(0.62).cgColor,
            UIColor.white.withAlphaComponent(0.14).cgColor,
            UIColor(red: 0.72, green: 0.88, blue: 1.0, alpha: 0.44).cgColor,
            UIColor.white.withAlphaComponent(0.55).cgColor
        ]
        fresnelRimGradient.startPoint = CGPoint(x: 0.15, y: 0.0)
        fresnelRimGradient.endPoint = CGPoint(x: 0.85, y: 1.0)
        fresnelRimGradient.mask = fresnelRimMask
        fresnelRimMask.fillColor = UIColor.clear.cgColor
        fresnelRimMask.strokeColor = UIColor.white.cgColor
        lensContainer.layer.addSublayer(fresnelRimGradient)

        renderOpticalFrame(fast: 0, slow: 0, flash: 0)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else if orbState != .idle {
            startDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildStaticGlassGeometry()
        renderOpticalFrame(fast: fastEnv, slow: slowEnv, flash: syllableFlash)
    }

    func setState(_ newState: AssistantOrbState) {
        guard orbState != newState else { return }
        orbState = newState

        let activeColors = (newState == .listening) ? prismListeningColors : prismSpeakingColors
        primaryPrismGradient.colors = activeColors
        ambientCausticGlow.colors = activeColors

        if newState == .idle {
            targetLevel = 0
            fastEnv = 0
            slowEnv = 0
            syllableFlash = 0
            stopDisplayLink()
            renderOpticalFrame(fast: 0, slow: 0, flash: 0)
        } else {
            startDisplayLink()
            renderOpticalFrame(fast: fastEnv, slow: slowEnv, flash: syllableFlash)
        }
    }

    func updateAudioLevel(_ raw: Float) {
        targetLevel = CGFloat(min(1.0, max(0.0, raw)))
        if orbState != .idle && displayLink == nil {
            startDisplayLink()
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let proxy = WeakOrbDisplayProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(WeakOrbDisplayProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func onDisplayTick(_ link: CADisplayLink) {
        let dt = CGFloat(min(0.05, max(0.008, link.targetTimestamp - link.timestamp)))
        phase += dt

        switch orbState {
        case .idle:
            stopDisplayLink()
            return

        case .thinking:
            // Graceful optical prism sweep while waiting for AI response
            let glide = 0.28 + 0.16 * sin(phase * 3.2)
            fastEnv = glide
            slowEnv = glide
            syllableFlash = 0
            renderOpticalFrame(fast: fastEnv, slow: slowEnv, flash: 0)

        case .listening, .speaking:
            // Organic attack/release envelopes mirror natural Vietnamese syllable cadence
            let attack: CGFloat = (targetLevel > fastEnv) ? 0.66 : 0.24
            fastEnv += (targetLevel - fastEnv) * attack
            slowEnv += (targetLevel - slowEnv) * 0.10

            // Syllable onset transient detector fires crisp core shimmer + subtle glass refraction ripple
            let transient = fastEnv - slowEnv
            let now = CACurrentMediaTime()
            if transient > 0.055 && fastEnv > 0.14 && (now - lastRippleTime) > 0.15 {
                syllableFlash = min(1.0, 0.50 + fastEnv * 0.55)
                lastRippleTime = now
                fireGlassRipple(intensity: fastEnv)
            } else {
                syllableFlash = max(0.0, syllableFlash - dt * 4.0)
            }

            renderOpticalFrame(fast: fastEnv, slow: slowEnv, flash: syllableFlash)
        }
    }

    private func fireGlassRipple(intensity: CGFloat) {
        let isListen = (orbState == .listening)
        let stroke = isListen
            ? UIColor(red: 1.0, green: 0.78, blue: 0.36, alpha: 0.72)
            : UIColor(red: 0.88, green: 0.95, blue: 1.0, alpha: 0.70)

        syllableRippleLayer.removeAllAnimations()
        syllableRippleLayer.strokeColor = stroke.cgColor

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.96
        scale.toValue = 1.32 + 0.12 * intensity

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = Float(min(0.68, 0.28 + 0.42 * intensity))
        fade.toValue = 0.0

        let width = CABasicAnimation(keyPath: "lineWidth")
        width.fromValue = max(1.4, min(bounds.width, bounds.height) * 0.028)
        width.toValue = 0.35

        let group = CAAnimationGroup()
        group.animations = [scale, fade, width]
        group.duration = 0.36
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        group.isRemovedOnCompletion = true
        syllableRippleLayer.add(group, forKey: "glassRipple")
    }

    private func rebuildStaticGlassGeometry() {
        let side = min(bounds.width, bounds.height)
        guard side > 6 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = side * 0.5

        shadowLayer.bounds = bounds
        shadowLayer.position = center
        shadowLayer.path = UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: side, height: side)).cgPath

        syllableRippleLayer.bounds = bounds
        syllableRippleLayer.position = center
        syllableRippleLayer.path = UIBezierPath(arcCenter: center, radius: r * 0.98, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath

        lensContainer.frame = CGRect(x: center.x - r, y: center.y - r, width: side, height: side)
        lensContainer.layer.cornerRadius = r
        blurView.frame = lensContainer.bounds

        let lb = lensContainer.bounds
        let lc = CGPoint(x: lb.midX, y: lb.midY)
        depthGradient.frame = lb
        ambientCausticGlow.frame = lb
        ambientGlowMask.frame = lb
        dispersionGhostGradient.frame = lb
        dispersionGhostMask.frame = lb
        primaryPrismGradient.frame = lb
        primaryPrismMask.frame = lb
        coreFilamentLayer.frame = lb
        fresnelRimGradient.frame = lb
        fresnelRimMask.frame = lb

        fresnelRimMask.path = UIBezierPath(arcCenter: lc, radius: r - 0.75, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        fresnelRimMask.lineWidth = max(1.1, side * 0.022)

        // Subtle curved top-left optical specular glint
        let topArc = UIBezierPath(arcCenter: lc, radius: r * 0.84, startAngle: -.pi * 0.82, endAngle: -.pi * 0.18, clockwise: true)
        upperSpecularArc.frame = lb
        upperSpecularArc.path = topArc.cgPath
        upperSpecularArc.lineWidth = max(1.0, side * 0.018)

        // Curved lower internal caustic meniscus arc (signature Liquid Glass bottom lens bounce)
        let botArc = UIBezierPath(arcCenter: lc, radius: r * 0.88, startAngle: .pi * 0.16, endAngle: .pi * 0.84, clockwise: true)
        lowerMeniscusArc.frame = lb
        lowerMeniscusArc.path = botArc.cgPath
        lowerMeniscusArc.lineWidth = max(1.2, side * 0.024)
    }

    // Builds an organic lens-curved caustic wave ribbon whose thickness, vertical arch, and multi-harmonic ripple
    // respond continuously to live voice amplitude (authentic refracted optical light inside crystal glass).
    private func buildCausticRibbonPath(
        in rect: CGRect,
        centerYFraction: CGFloat,
        archLift: CGFloat,
        halfThickness: CGFloat,
        waveAmp: CGFloat,
        phaseShift: CGFloat
    ) -> CGPath {
        let w = rect.width
        let h = rect.height
        let steps = 28
        var topPts: [CGPoint] = []
        var botPts: [CGPoint] = []
        topPts.reserveCapacity(steps + 1)
        botPts.reserveCapacity(steps + 1)

        let baseY = h * centerYFraction
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps) // 0 ... 1
            let x = w * (0.04 + 0.92 * t)
            // Taper smoothly to pinpoint optical tips at glass edges (sin^1.35 envelope)
            let edgeEnv = pow(max(0.0, sin(t * .pi)), 1.35)
            // Convex lens horizon curve (arches gently upward in center like reference photo!)
            let lensCurve = -archLift * sin(t * .pi)
            // Smooth 3-harmonic liquid wave driven by speech amplitude
            let h1 = sin(t * .pi * 2.4 + phase * 6.8 + phaseShift)
            let h2 = 0.52 * sin(t * .pi * 4.6 - phase * 10.2 + phaseShift * 1.6)
            let h3 = 0.25 * cos(t * .pi * 6.8 + phase * 14.0)
            let dy = (h1 + h2 + h3) * waveAmp * edgeEnv

            let localThick = max(0.6, halfThickness * edgeEnv * (0.82 + 0.28 * abs(h1)))
            let yMid = baseY + lensCurve + dy
            topPts.append(CGPoint(x: x, y: yMid - localThick))
            botPts.append(CGPoint(x: x, y: yMid + localThick))
        }

        let path = UIBezierPath()
        guard let first = topPts.first else { return path.cgPath }
        path.move(to: first)
        for p in topPts.dropFirst() {
            path.addLine(to: p)
        }
        for p in botPts.reversed() {
            path.addLine(to: p)
        }
        path.close()
        return path.cgPath
    }

    private func renderOpticalFrame(fast: CGFloat, slow: CGFloat, flash: CGFloat) {
        let lb = lensContainer.bounds
        let side = min(lb.width, lb.height)
        guard side > 6 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let energy = min(1.0, max(fast, flash))

        switch orbState {
        case .idle:
            // Calm, refined Liquid Glass crystal horizon (zero idle pulsing or visual noise)
            let ribbon = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.44,
                archLift: side * 0.085,
                halfThickness: side * 0.068,
                waveAmp: 0.0,
                phaseShift: 0.0
            )
            let glow = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.45,
                archLift: side * 0.085,
                halfThickness: side * 0.145,
                waveAmp: 0.0,
                phaseShift: 0.0
            )
            let core = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.44,
                archLift: side * 0.085,
                halfThickness: side * 0.024,
                waveAmp: 0.0,
                phaseShift: 0.0
            )

            primaryPrismMask.path = ribbon
            ambientGlowMask.path = glow
            dispersionGhostMask.path = ribbon
            coreFilamentLayer.path = core

            primaryPrismGradient.opacity = 0.92
            ambientCausticGlow.opacity = 0.34
            dispersionGhostGradient.opacity = 0.0
            coreFilamentLayer.opacity = 0.88
            coreFilamentLayer.shadowRadius = 4.0
            coreFilamentLayer.shadowOpacity = 0.65
            fresnelRimGradient.opacity = 0.85
            lowerMeniscusArc.opacity = 0.48
            primaryPrismGradient.startPoint = CGPoint(x: 0.05, y: 0.42)
            primaryPrismGradient.endPoint = CGPoint(x: 0.95, y: 0.58)

        case .thinking:
            // Smooth spectral light panning across the glass meridian
            let drift = 0.14 * sin(phase * 2.4)
            let ribbon = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.45,
                archLift: side * 0.095,
                halfThickness: side * (0.075 + 0.03 * fast),
                waveAmp: side * 0.035,
                phaseShift: 0.0
            )
            let ghost = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.47,
                archLift: side * 0.075,
                halfThickness: side * 0.058,
                waveAmp: side * 0.042,
                phaseShift: 1.3
            )
            let glow = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.45,
                archLift: side * 0.095,
                halfThickness: side * 0.18,
                waveAmp: side * 0.02,
                phaseShift: 0.0
            )
            let core = buildCausticRibbonPath(
                in: lb,
                centerYFraction: 0.45,
                archLift: side * 0.095,
                halfThickness: side * 0.026,
                waveAmp: side * 0.032,
                phaseShift: 0.0
            )

            primaryPrismMask.path = ribbon
            dispersionGhostMask.path = ghost
            ambientGlowMask.path = glow
            coreFilamentLayer.path = core

            primaryPrismGradient.startPoint = CGPoint(x: 0.05 + drift, y: 0.36)
            primaryPrismGradient.endPoint = CGPoint(x: 0.95 + drift, y: 0.64)
            primaryPrismGradient.opacity = 0.96
            ambientCausticGlow.opacity = Float(0.42 + 0.24 * fast)
            dispersionGhostGradient.opacity = 0.55
            coreFilamentLayer.opacity = 0.92
            coreFilamentLayer.shadowRadius = 6.0
            coreFilamentLayer.shadowOpacity = 0.78
            fresnelRimGradient.opacity = 0.95
            lowerMeniscusArc.opacity = 0.62

        case .listening, .speaking:
            // Authentic living optical caustic: thickens, undulates, and disperses chromatically on every word/syllable!
            let shiftX = 0.10 * sin(phase * 3.1)
            let yCenter: CGFloat = 0.46 - 0.035 * slow
            let arch = side * (0.08 + 0.045 * energy)
            let primaryThick = side * (0.055 + 0.115 * fast + 0.035 * flash)
            let waveAmp = side * (0.012 + 0.095 * fast + 0.025 * flash)

            let primaryPath = buildCausticRibbonPath(
                in: lb,
                centerYFraction: yCenter,
                archLift: arch,
                halfThickness: primaryThick,
                waveAmp: waveAmp,
                phaseShift: 0.0
            )
            let ghostPath = buildCausticRibbonPath(
                in: lb,
                centerYFraction: yCenter + 0.035,
                archLift: arch * 0.80,
                halfThickness: primaryThick * 0.82,
                waveAmp: waveAmp * 1.18,
                phaseShift: 0.95
            )
            let glowPath = buildCausticRibbonPath(
                in: lb,
                centerYFraction: yCenter,
                archLift: arch,
                halfThickness: side * (0.14 + 0.20 * energy),
                waveAmp: waveAmp * 0.45,
                phaseShift: 0.0
            )
            let corePath = buildCausticRibbonPath(
                in: lb,
                centerYFraction: yCenter,
                archLift: arch,
                halfThickness: side * (0.018 + 0.046 * fast + 0.024 * flash),
                waveAmp: waveAmp * 0.92,
                phaseShift: 0.0
            )

            primaryPrismMask.path = primaryPath
            dispersionGhostMask.path = ghostPath
            ambientGlowMask.path = glowPath
            coreFilamentLayer.path = corePath

            primaryPrismGradient.startPoint = CGPoint(x: 0.02 + shiftX, y: 0.35)
            primaryPrismGradient.endPoint = CGPoint(x: 0.98 + shiftX, y: 0.65)
            primaryPrismGradient.opacity = Float(0.70 + 0.30 * energy)
            ambientCausticGlow.opacity = Float(0.28 + 0.54 * energy)
            dispersionGhostGradient.opacity = Float(0.25 + 0.62 * energy)

            coreFilamentLayer.opacity = Float(0.45 + 0.55 * energy)
            coreFilamentLayer.shadowRadius = 4.0 + 9.0 * energy
            coreFilamentLayer.shadowOpacity = Float(0.45 + 0.55 * energy)

            // Fresnel glass rim & bottom meniscus catch internal bounce light on every syllable
            fresnelRimGradient.opacity = Float(0.78 + 0.22 * energy)
            lowerMeniscusArc.opacity = Float(0.40 + 0.55 * energy)
        }

        CATransaction.commit()
    }
}
