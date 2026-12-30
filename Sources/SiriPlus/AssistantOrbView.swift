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

/// Modern SiriPlus AI floating orb with 60 FPS voice-reactive fluid gradient ring and syllable ripples.
final class AssistantOrbView: UIView {
    private let haloLayer = CAShapeLayer()
    private let bodyLayer = CAShapeLayer()
    private let gradientRing = CAGradientLayer()
    private let gradientMask = CAShapeLayer()
    private let innerCoreLayer = CAShapeLayer()
    private let coreHighlightLayer = CAShapeLayer()
    private let waveBarContainer = CALayer()
    private var voiceBars: [CALayer] = []
    private let rippleLayer = CAShapeLayer()

    private(set) var orbState: AssistantOrbState = .idle
    private var displayLink: CADisplayLink?
    private var targetLevel: CGFloat = 0.0
    private var fastEnv: CGFloat = 0.0
    private var slowEnv: CGFloat = 0.0
    private var flashPulse: CGFloat = 0.0
    private var lastRippleTime: CFTimeInterval = 0
    private var phase: CGFloat = 0.0

    private let accentCyan = UIColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 1.0)
    private let accentViolet = UIColor(red: 0.56, green: 0.42, blue: 0.98, alpha: 1.0)
    private let accentRose = UIColor(red: 0.95, green: 0.45, blue: 0.72, alpha: 1.0)
    private let listenAmber = UIColor(red: 0.98, green: 0.65, blue: 0.14, alpha: 1.0)
    private let glassDark = UIColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 0.94)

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

        layer.addSublayer(haloLayer)
        layer.addSublayer(bodyLayer)

        gradientRing.type = .conic
        gradientRing.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradientRing.endPoint = CGPoint(x: 0.5, y: 0.0)
        gradientRing.colors = [
            accentCyan.cgColor,
            accentViolet.cgColor,
            accentRose.cgColor,
            accentCyan.cgColor
        ]
        gradientRing.mask = gradientMask
        layer.addSublayer(gradientRing)

        layer.addSublayer(innerCoreLayer)
        layer.addSublayer(coreHighlightLayer)
        layer.addSublayer(waveBarContainer)

        for _ in 0..<5 {
            let bar = CALayer()
            bar.backgroundColor = UIColor.white.cgColor
            bar.cornerRadius = 1.5
            waveBarContainer.addSublayer(bar)
            voiceBars.append(bar)
        }

        rippleLayer.opacity = 0
        layer.addSublayer(rippleLayer)
        applyVisualFrame(fast: 0, flash: 0)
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
        rebuildGeometry()
        applyVisualFrame(fast: fastEnv, flash: flashPulse)
    }

    func setState(_ newState: AssistantOrbState) {
        guard orbState != newState else { return }
        orbState = newState
        if newState == .idle {
            targetLevel = 0
            fastEnv = 0
            slowEnv = 0
            flashPulse = 0
            stopDisplayLink()
            applyVisualFrame(fast: 0, flash: 0)
        } else {
            startDisplayLink()
            applyVisualFrame(fast: fastEnv, flash: flashPulse)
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
            let wave = 0.30 + 0.20 * sin(phase * 4.5)
            fastEnv = wave
            flashPulse = 0
            applyVisualFrame(fast: fastEnv, flash: 0)
        case .listening, .speaking:
            let attack: CGFloat = (targetLevel > fastEnv) ? 0.68 : 0.28
            fastEnv += (targetLevel - fastEnv) * attack
            slowEnv += (targetLevel - slowEnv) * 0.12
            let transient = fastEnv - slowEnv
            let now = CACurrentMediaTime()
            if transient > 0.06 && fastEnv > 0.15 && (now - lastRippleTime) > 0.16 {
                flashPulse = min(1.0, 0.5 + fastEnv * 0.5)
                lastRippleTime = now
                fireRipple(intensity: fastEnv)
            } else {
                flashPulse = max(0, flashPulse - dt * 4.2)
            }
            applyVisualFrame(fast: fastEnv, flash: flashPulse)
        }
    }

    private func fireRipple(intensity: CGFloat) {
        let color = (orbState == .listening) ? listenAmber : accentViolet
        rippleLayer.removeAllAnimations()
        rippleLayer.strokeColor = color.cgColor

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.88
        scale.toValue = 1.30 + 0.10 * intensity

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = Float(min(0.75, 0.35 + 0.45 * intensity))
        fade.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.32
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true
        rippleLayer.add(group, forKey: "voiceRipple")
    }

    private func rebuildGeometry() {
        let side = min(bounds.width, bounds.height)
        guard side > 6 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = side * 0.5

        for l in [haloLayer, bodyLayer, innerCoreLayer, coreHighlightLayer, rippleLayer] {
            l.bounds = bounds
            l.position = center
        }
        gradientRing.frame = bounds
        gradientMask.frame = bounds
        waveBarContainer.frame = bounds

        haloLayer.path = UIBezierPath(arcCenter: center, radius: r * 0.94, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        haloLayer.fillColor = UIColor.clear.cgColor
        haloLayer.strokeColor = accentViolet.cgColor
        haloLayer.lineWidth = max(1.5, side * 0.04)
        haloLayer.shadowColor = accentViolet.cgColor
        haloLayer.shadowOffset = .zero

        bodyLayer.path = UIBezierPath(arcCenter: center, radius: r * 0.95, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        bodyLayer.fillColor = glassDark.cgColor
        bodyLayer.shadowColor = UIColor.black.cgColor
        bodyLayer.shadowOpacity = 0.45
        bodyLayer.shadowRadius = side * 0.12
        bodyLayer.shadowOffset = CGSize(width: 0, height: 3)

        gradientMask.path = UIBezierPath(arcCenter: center, radius: r * 0.87, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        gradientMask.fillColor = UIColor.clear.cgColor
        gradientMask.strokeColor = UIColor.white.cgColor
        gradientMask.lineWidth = max(2.2, side * 0.075)

        innerCoreLayer.path = UIBezierPath(arcCenter: center, radius: r * 0.74, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        innerCoreLayer.fillColor = UIColor(red: 0.12, green: 0.13, blue: 0.21, alpha: 0.92).cgColor

        coreHighlightLayer.path = UIBezierPath(arcCenter: CGPoint(x: center.x, y: center.y - r * 0.26), radius: r * 0.34, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        coreHighlightLayer.fillColor = UIColor.white.withAlphaComponent(0.08).cgColor

        rippleLayer.path = UIBezierPath(arcCenter: center, radius: r * 0.92, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        rippleLayer.fillColor = UIColor.clear.cgColor
        rippleLayer.lineWidth = max(1.4, side * 0.032)
    }

    private func applyVisualFrame(fast: CGFloat, flash: CGFloat) {
        let side = min(bounds.width, bounds.height)
        guard side > 6 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let energy = min(1.0, max(fast, flash))
        let isListen = (orbState == .listening)
        let activeColor = isListen ? listenAmber : accentCyan

        haloLayer.strokeColor = (isListen ? listenAmber : accentViolet).cgColor
        haloLayer.shadowColor = (isListen ? listenAmber : accentViolet).cgColor
        haloLayer.opacity = (orbState == .idle) ? 0.28 : Float(0.32 + 0.68 * energy)
        haloLayer.shadowRadius = (orbState == .idle) ? 4.0 : (5.0 + 11.0 * energy)
        haloLayer.shadowOpacity = (orbState == .idle) ? 0.45 : Float(0.40 + 0.60 * energy)

        let rotAngle: CGFloat = (orbState == .idle) ? 0 : (phase * (orbState == .thinking ? 3.5 : (1.2 + energy * 3.0)))
        gradientRing.transform = CATransform3DMakeRotation(rotAngle, 0, 0, 1)

        // 5 centered smooth voice bars inside the orb
        let barW = max(2.2, side * 0.058)
        let gap = max(2.0, side * 0.052)
        let totalW = CGFloat(voiceBars.count) * barW + CGFloat(voiceBars.count - 1) * gap
        let startX = (bounds.width - totalW) * 0.5
        let maxBarH = side * 0.44
        let weights: [CGFloat] = [0.52, 0.84, 1.0, 0.84, 0.52]

        for (i, bar) in voiceBars.enumerated() {
            let norm: CGFloat
            switch orbState {
            case .idle:
                norm = 0.24 * weights[i] + 0.08
            case .thinking:
                let wave = 0.5 + 0.5 * sin(phase * 6.0 - CGFloat(i) * 0.7)
                norm = 0.22 + 0.52 * wave * weights[i]
            case .listening, .speaking:
                let mod = 0.78 + 0.22 * sin(phase * 15.0 + CGFloat(i) * 1.3)
                norm = min(1.0, max(0.16, (0.16 + 0.84 * energy) * weights[i] * mod))
            }
            let h = max(barW, maxBarH * norm)
            let x = startX + CGFloat(i) * (barW + gap)
            let y = (bounds.height - h) * 0.5
            bar.frame = CGRect(x: x, y: y, width: barW, height: h)
            bar.cornerRadius = barW * 0.5
            bar.backgroundColor = (orbState == .idle ? UIColor.white.withAlphaComponent(0.88) : (i == 2 ? UIColor.white : activeColor)).cgColor
        }

        CATransaction.commit()
    }
}
