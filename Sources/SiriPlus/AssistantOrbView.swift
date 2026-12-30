import UIKit
import Metal
import QuartzCore
import CoreMotion

enum AssistantOrbState: Equatable {
    case idle
    case listening
    case thinking
    case speaking
    case error
}

private final class WeakOrbDisplayProxy: NSObject {
    weak var target: AssistantOrbView?
    init(target: AssistantOrbView) { self.target = target }
    @objc func tick(_ link: CADisplayLink) {
        target?.onDisplayTick(link)
    }
}

// GPU uniform struct mirrored byte-for-byte in Metal shader (48 bytes, 16-byte aligned)
private struct OrbUniforms {
    var resolution: SIMD2<Float>
    var time: Float
    var audioLevel: Float
    var slowLevel: Float
    var flash: Float
    var mode: Float           // 0 = idle, 1 = listening, 2 = thinking, 3 = speaking, 4 = error
    var superellipseN: Float  // 2.0 = pure circle, ~2.55 = liquid glass superellipse
    var tilt: SIMD2<Float>    // CoreMotion specular glint offset
    var reduceMotion: Float
    var aspectScale: Float    // width / height
}

/// GPU Metal 3D Liquid Glass Optical Orb (iOS 14.0+ compatible via runtime-compiled Metal 2.0 shader):
/// - Soft grounded offset shadow (y +8pt, blur 24pt, opacity 0.30)
/// - Adaptive crystal glass backdrop (`UIVisualEffectView(.systemUltraThinMaterial)`) — stays clear on both light & dark UI
/// - Per-pixel GPU spherical normal z = sqrt(1 - r^2) with curved top obsidian dome fading into crystal transparency
/// - 4-layer additive sinusoidal + 2D Simplex-Noise spectral plasma waves (gold, orange-red, emerald, sapphire, violet -> white core)
/// - Per-pixel R/G/B edge chromatic dispersion + 1pt iridescent Fresnel glass rim (brighter at lower curved meniscus)
/// - CoreMotion gyroscope-driven crystal specular highlight (stopped automatically when idle for 0% battery draw)
final class AssistantOrbView: UIView {
    private let shadowLayer = CAShapeLayer()
    private let lensContainer = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let metalLayer = CAMetalLayer()

    // Fallback layer used only if Metal device/pipeline fails to initialize
    private let fallbackGradient = CAGradientLayer()

    private static var sharedDevice: MTLDevice?
    private static var sharedQueue: MTLCommandQueue?
    private static var sharedPipeline: MTLRenderPipelineState?
    private static var didAttemptMetalInit = false

    private(set) var orbState: AssistantOrbState = .idle
    private var displayLink: CADisplayLink?
    private let motionManager = CMMotionManager()
    private var tiltX: Float = 0.0
    private var tiltY: Float = 0.0

    // Organic audio envelope (40ms attack / 220ms release) & shader phase
    private var targetLevel: Float = 0.0
    private var fastEnv: Float = 0.0
    private var slowEnv: Float = 0.0
    private var syllableFlash: Float = 0.0
    private var superellipseN: Float = 2.0
    private var targetSuperellipseN: Float = 2.0
    private var phase: Float = 0.0
    private var lastPeakTime: CFTimeInterval = 0
    private var isCompactHeaderOrb: Bool = false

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
        stopMotion()
    }

    func configureAsHeaderBadge() {
        isCompactHeaderOrb = true
        shadowLayer.shadowOpacity = 0.18
        shadowLayer.shadowRadius = 6
        shadowLayer.shadowOffset = CGSize(width: 0, height: 2)
    }

    private func commonInit() {
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = false

        // Layer (a): Soft grounded drop shadow (offset down 8pt, blur 24pt, opacity 0.30)
        shadowLayer.fillColor = UIColor.black.withAlphaComponent(0.32).cgColor
        shadowLayer.shadowColor = UIColor.black.cgColor
        shadowLayer.shadowOpacity = 0.30
        shadowLayer.shadowRadius = 18.0
        shadowLayer.shadowOffset = CGSize(width: 0, height: 8)
        layer.addSublayer(shadowLayer)

        // Crystal glass container
        lensContainer.clipsToBounds = true
        lensContainer.backgroundColor = .clear
        lensContainer.isUserInteractionEnabled = false
        addSubview(lensContainer)

        // Adaptive translucent glass frost (never muddy dark gray on light backgrounds!)
        blurView.isUserInteractionEnabled = false
        blurView.alpha = UIAccessibility.isReduceTransparencyEnabled ? 1.0 : 0.72
        lensContainer.addSubview(blurView)

        Self.ensureMetalPipeline()

        if let device = Self.sharedDevice, Self.sharedPipeline != nil {
            metalLayer.device = device
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.isOpaque = false
            metalLayer.backgroundColor = UIColor.clear.cgColor
            metalLayer.framebufferOnly = true
            metalLayer.contentsScale = UIScreen.main.scale
            lensContainer.layer.addSublayer(metalLayer)
        } else {
            // Safe fallback gradient if GPU compilation unavailable
            fallbackGradient.colors = [
                UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 0.85).cgColor,
                UIColor(red: 0.18, green: 0.56, blue: 0.98, alpha: 0.35).cgColor,
                UIColor(red: 1.00, green: 0.75, blue: 0.30, alpha: 0.25).cgColor
            ]
            lensContainer.layer.addSublayer(fallbackGradient)
        }

        renderMetalFrame()
    }

    private static func ensureMetalPipeline() {
        guard !didAttemptMetalInit else { return }
        didAttemptMetalInit = true
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            NSLog("[SiriPlus] Metal device unavailable — using fallback orb")
            return
        }
        do {
            let library = try device.makeLibrary(source: Self.metalShaderSource, options: nil)
            guard let vert = library.makeFunction(name: "orbVertex"),
                  let frag = library.makeFunction(name: "orbFragment") else {
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vert
            desc.fragmentFunction = frag
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = false

            let pipeline = try device.makeRenderPipelineState(descriptor: desc)
            sharedDevice = device
            sharedQueue = queue
            sharedPipeline = pipeline
            NSLog("[SiriPlus] GPU Metal Liquid Glass shader compiled successfully")
        } catch {
            NSLog("[SiriPlus] Metal shader compile error: %@", error.localizedDescription)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
            stopMotion()
        } else {
            updateGeometry()
            renderMetalFrame()
            if orbState != .idle {
                startDisplayLink()
                startMotionIfNeeded()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateGeometry()
        renderMetalFrame()
    }

    private func updateGeometry() {
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 4 else { return }

        let corner = min(w, h) * (superellipseN > 2.2 ? 0.44 : 0.50)
        let roundedPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner)
        shadowLayer.frame = bounds
        shadowLayer.path = roundedPath.cgPath

        lensContainer.frame = bounds
        lensContainer.layer.cornerRadius = corner
        lensContainer.layer.cornerCurve = .continuous

        blurView.frame = lensContainer.bounds
        blurView.alpha = UIAccessibility.isReduceTransparencyEnabled ? 1.0 : 0.72

        let scale = UIScreen.main.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = lensContainer.bounds
        metalLayer.drawableSize = CGSize(width: max(2, w * scale), height: max(2, h * scale))
        fallbackGradient.frame = lensContainer.bounds
        CATransaction.commit()
    }

    func setState(_ newState: AssistantOrbState) {
        guard orbState != newState else { return }
        orbState = newState
        targetSuperellipseN = (newState == .idle || isCompactHeaderOrb) ? 2.0 : 2.55

        if newState == .idle {
            targetLevel = 0
            fastEnv = 0
            slowEnv = 0
            syllableFlash = 0
            superellipseN = 2.0
            lensContainer.transform = .identity
            stopDisplayLink()
            stopMotion()
            updateGeometry()
            renderMetalFrame()
        } else {
            if newState != .listening && lensContainer.transform != .identity {
                lensContainer.transform = .identity
            }
            startDisplayLink()
            startMotionIfNeeded()
            if newState == .error {
                playErrorShakeAnimation()
            }
        }
    }

    func updateAudioLevel(_ raw: Float) {
        targetLevel = min(1.0, max(0.0, raw))
        if orbState != .idle && displayLink == nil {
            startDisplayLink()
        }
    }

    private func playErrorShakeAnimation() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -10, 10, -7, 7, -3.5, 3.5, 0]
        shake.keyTimes = [0, 0.14, 0.30, 0.46, 0.62, 0.76, 0.90, 1.0]
        shake.duration = 0.42
        shake.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(shake, forKey: "errorShake")
    }

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let proxy = WeakOrbDisplayProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(WeakOrbDisplayProxy.tick(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func startMotionIfNeeded() {
        guard !isCompactHeaderOrb, !UIAccessibility.isReduceMotionEnabled else { return }
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self = self, let g = motion?.gravity else { return }
            let tx = Float(max(-1.0, min(1.0, g.x)))
            let ty = Float(max(-1.0, min(1.0, g.y + 0.55)))
            self.tiltX += (tx - self.tiltX) * 0.16
            self.tiltY += (ty - self.tiltY) * 0.16
        }
    }

    private func stopMotion() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        tiltX = 0
        tiltY = 0
    }

    fileprivate func onDisplayTick(_ link: CADisplayLink) {
        let dt = Float(min(0.05, max(0.008, link.targetTimestamp - link.timestamp)))
        phase += dt
        superellipseN += (targetSuperellipseN - superellipseN) * min(1.0, dt * 10.0)

        switch orbState {
        case .idle:
            stopDisplayLink()
            return

        case .thinking:
            let wave = 0.30 + 0.14 * sinf(phase * 2.8)
            fastEnv += (wave - fastEnv) * min(1.0, dt * 8.0)
            slowEnv += (wave - slowEnv) * min(1.0, dt * 4.0)
            syllableFlash = max(0.0, syllableFlash - dt * 3.0)

        case .listening, .speaking:
            // Authentic 40ms attack / 220ms release envelope (1 - exp(-dt / tau))
            let attackAlpha = 1.0 - expf(-dt / 0.040)
            let releaseAlpha = 1.0 - expf(-dt / 0.220)
            let alpha = (targetLevel > fastEnv) ? attackAlpha : releaseAlpha
            fastEnv += (targetLevel - fastEnv) * alpha
            slowEnv += (targetLevel - slowEnv) * (1.0 - expf(-dt / 0.340))

            // Peak transient detector for crisp incandescent syllable flares + listening peak ticks
            let transient = fastEnv - slowEnv
            let now = CACurrentMediaTime()
            if transient > 0.06 && fastEnv > 0.16 && (now - lastPeakTime) > 0.14 {
                syllableFlash = min(1.0, 0.52 + fastEnv * 0.55)
                lastPeakTime = now
                if orbState == .listening && !isCompactHeaderOrb {
                    OrbHapticsManager.shared.playListeningPeak(level: fastEnv)
                }
            } else {
                syllableFlash = max(0.0, syllableFlash - dt * 3.6)
            }

            // Gentle 1.8s breathing scale 1.0 -> 1.025 while listening (if Reduce Motion is off)
            if orbState == .listening && !isCompactHeaderOrb && !UIAccessibility.isReduceMotionEnabled {
                let breath = CGFloat(1.0 + 0.025 * (0.5 + 0.5 * sinf(phase * Float.pi * 2.0 / 1.8)))
                lensContainer.transform = CGAffineTransform(scaleX: breath, y: breath)
            } else if lensContainer.transform != .identity {
                lensContainer.transform = .identity
            }

        case .error:
            fastEnv = max(0.0, fastEnv - dt * 2.5)
            syllableFlash = max(0.0, syllableFlash - dt * 2.5)
        }

        renderMetalFrame()
    }

    private func renderMetalFrame() {
        guard let pipeline = Self.sharedPipeline,
              let queue = Self.sharedQueue,
              bounds.width > 4, bounds.height > 4,
              metalLayer.drawableSize.width >= 2,
              metalLayer.drawableSize.height >= 2,
              let drawable = metalLayer.nextDrawable() else {
            return
        }

        let modeVal: Float
        switch orbState {
        case .idle: modeVal = 0.0
        case .listening: modeVal = 1.0
        case .thinking: modeVal = 2.0
        case .speaking: modeVal = 3.0
        case .error: modeVal = 4.0
        }

        var uniforms = OrbUniforms(
            resolution: SIMD2<Float>(Float(metalLayer.drawableSize.width), Float(metalLayer.drawableSize.height)),
            time: phase,
            audioLevel: fastEnv,
            slowLevel: slowEnv,
            flash: syllableFlash,
            mode: modeVal,
            superellipseN: superellipseN,
            tilt: SIMD2<Float>(tiltX, tiltY),
            reduceMotion: UIAccessibility.isReduceMotionEnabled ? 1.0 : 0.0,
            aspectScale: Float(bounds.width / max(1.0, bounds.height))
        )

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - Runtime-Compiled Metal 2.0 Liquid Glass & Additive Simplex-Noise Plasma Shader

    private static let metalShaderSource: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct OrbUniforms {
        float2 resolution;
        float time;
        float audioLevel;
        float slowLevel;
        float flash;
        float mode;
        float superellipseN;
        float2 tilt;
        float reduceMotion;
        float aspectScale;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    // Full-screen single-triangle vertex shader (zero vertex buffer overhead)
    vertex VertexOut orbVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = pos[vid] * 0.5 + 0.5;
        return out;
    }

    // Fast GPU 2D Simplex Noise (Ashima Arts)
    static inline float3 mod289_3(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
    static inline float2 mod289_2(float2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
    static inline float3 permute3(float3 x) { return mod289_3(((x * 34.0) + 1.0) * x); }

    static float snoise(float2 v) {
        const float4 C = float4(0.211324865405187, 0.366025403784439, -0.577350269189626, 0.024390243902439);
        float2 i = floor(v + dot(v, C.yy));
        float2 x0 = v - i + dot(i, C.xx);
        float2 i1 = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
        float4 x12 = x0.xyxy + C.xxzz;
        x12.xy -= i1;
        i = mod289_2(i);
        float3 p = permute3(permute3(i.y + float3(0.0, i1.y, 1.0)) + i.x + float3(0.0, i1.x, 1.0));
        float3 m = max(0.5 - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
        m = m * m;
        m = m * m;
        float3 x = 2.0 * fract(p * C.www) - 1.0;
        float3 h = abs(x) - 0.5;
        float3 ox = floor(x + 0.5);
        float3 a0 = x - ox;
        m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
        float3 g;
        g.x = a0.x * x0.x + h.x * x0.y;
        g.yz = a0.yz * x12.xz + h.yz * x12.yw;
        return 130.0 * dot(m, g);
    }

    static inline float superRadius(float2 p, float n) {
        float2 ap = max(abs(p), float2(1e-5));
        return pow(pow(ap.x, n) + pow(ap.y, n), 1.0 / n);
    }

    fragment float4 orbFragment(VertexOut in [[stage_in]], constant OrbUniforms &u [[buffer(0)]]) {
        // p in [-1, 1], with p.y = -1 at TOP of orb and p.y = +1 at BOTTOM of orb
        float2 p = in.uv * 2.0 - 1.0;
        p.y = -p.y;

        float n = clamp(u.superellipseN, 2.0, 2.8);
        float r = superRadius(p, n);
        float aa = 2.5 / max(min(u.resolution.x, u.resolution.y), 1.0);
        float mask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, r);
        if (mask <= 0.001) {
            return float4(0.0);
        }

        // True spherical lens height z = sqrt(1 - r^2) and 3D surface normal
        float rClamped = clamp(r, 0.0, 0.999);
        float z = sqrt(max(0.0, 1.0 - rClamped * rClamped));
        float3 N = normalize(float3(p.x, p.y, max(0.06, z)));

        // Layer (d): Top 1/3 optical dark dome (#000) fading seamlessly into crystal-clear lower glass
        float topDome = 1.0 - smoothstep(-0.84, 0.24, p.y);
        float domeAlpha = topDome * (0.86 - 0.12 * z) + (1.0 - topDome) * 0.08;
        float3 glassColor = float3(0.015, 0.018, 0.026) * (0.4 + 0.6 * topDome);

        // Layer (b): Lower 20% thick crystal meniscus caustic & refractive edge darkening
        float lowerArc = smoothstep(0.45, 0.98, p.y) * smoothstep(0.55, 0.98, r);
        float meniscusGlow = pow(max(0.0, 1.0 - abs(r - 0.88) / 0.14), 2.5) * smoothstep(0.22, 0.88, p.y);
        glassColor += float3(0.76, 0.88, 1.0) * (meniscusGlow * 0.28 + lowerArc * 0.14);

        // Layer (e): 4-Layer Additive Sinusoidal + Simplex-Noise Spectral Plasma Waves
        float t = (u.reduceMotion > 0.5) ? (u.time * 0.25) : u.time;
        float energy = clamp(u.audioLevel, 0.0, 1.0);
        float flash = clamp(u.flash, 0.0, 1.0);

        float3 plasma = float3(0.0);
        float waveBacking = 0.0;

        // Horizontal taper smoothly to pinpoint ends inside curved glass sphere
        float edgeFade = pow(clamp(1.0 - p.x * p.x * 1.06, 0.0, 1.0), 1.45);
        // Natural spherical horizon curve (arches gently upward across sphere center, like reference photo)
        float sphereHorizon = -0.11 - 0.12 * z + 0.05 * p.x * p.x;

        if (u.mode > 1.5 && u.mode < 2.5) {
            // THINKING: Waves contract into a slow, luminous swirling chromatic vortex
            float2 q = p - float2(0.0, -0.06);
            float qr = length(q);
            float ang = atan2(q.y, q.x);
            float swirl = ang + qr * 3.4 - t * 2.1;
            float ringDist = abs(qr - (0.34 + 0.05 * sin(swirl * 2.0 + t)));
            float n1 = snoise(float2(cos(swirl) * 1.8 + t * 0.6, sin(swirl) * 1.8 - t * 0.5));
            float glow1 = exp(-pow((ringDist + n1 * 0.07) / 0.14, 2.0));
            float glow2 = exp(-pow((ringDist - n1 * 0.06) / 0.10, 2.0));
            float coreSpot = exp(-pow(qr / 0.28, 2.0)) * (0.45 + 0.20 * sin(t * 3.0));

            float hueShift = fract(ang / 6.283185 + t * 0.28);
            float3 cGold = float3(1.00, 0.82, 0.25);
            float3 cCoral = float3(1.00, 0.34, 0.20);
            float3 cEmerald = float3(0.18, 0.92, 0.68);
            float3 cBlue = float3(0.18, 0.58, 1.00);
            float3 cViolet = float3(0.68, 0.34, 1.00);

            float3 cA = mix(cBlue, cEmerald, smoothstep(0.0, 0.33, hueShift));
            cA = mix(cA, cGold, smoothstep(0.33, 0.62, hueShift));
            cA = mix(cA, cCoral, smoothstep(0.62, 0.82, hueShift));
            cA = mix(cA, cViolet, smoothstep(0.82, 1.0, hueShift));

            plasma += cA * glow1 * 0.95;
            plasma += mix(cEmerald, cViolet, 0.5 + 0.5 * sin(swirl)) * glow2 * 0.65;
            plasma += float3(0.95, 0.98, 1.0) * coreSpot * 0.72;
            waveBacking = clamp((glow1 + coreSpot) * 0.42, 0.0, 0.55);
        } else {
            // IDLE (0), LISTENING (1), SPEAKING (3), ERROR (4)
            float isIdle = (u.mode < 0.5) ? 1.0 : 0.0;
            float isListen = (u.mode > 0.5 && u.mode < 1.5) ? 1.0 : 0.0;
            float isError = (u.mode > 3.5) ? 1.0 : 0.0;

            float amp = mix(0.015, 0.055 + 0.24 * energy + 0.05 * flash, 1.0 - isIdle);
            float baseThick = mix(0.075, 0.095 + 0.14 * energy + 0.04 * flash, 1.0 - isIdle);
            float speed = mix(0.45, 2.2 + 1.4 * energy, 1.0 - isIdle);

            // 5-color optical spectrum along x (Gold, Orange-Red, Emerald, Sapphire Blue, Violet)
            float uNorm = clamp(p.x * 0.5 + 0.5, 0.0, 1.0);
            float3 colGold = float3(1.00, 0.84, 0.26);
            float3 colCoral = float3(1.00, 0.34, 0.18);
            float3 colEmerald = float3(0.16, 0.92, 0.66);
            float3 colBlue = float3(0.18, 0.56, 1.00);
            float3 colViolet = float3(0.68, 0.34, 1.00);

            // 4 additive wave ribbons with distinct harmonic frequencies & Simplex noise fields
            float w1Offset = (sin(p.x * 3.1 + t * speed * 1.15) * 0.55 + snoise(float2(p.x * 1.8 + t * 0.75, 0.4)) * 0.60) * amp * edgeFade;
            float w2Offset = (sin(p.x * 4.4 - t * speed * 1.45 + 1.1) * 0.50 + snoise(float2(p.x * 2.2 - t * 0.90, 2.1)) * 0.55) * amp * 1.15 * edgeFade;
            float w3Offset = (cos(p.x * 2.6 + t * speed * 0.95 + 2.3) * 0.50 + snoise(float2(p.x * 1.5 + t * 0.60, 4.7)) * 0.55) * amp * 0.90 * edgeFade;
            float w4Offset = (sin(p.x * 5.6 + t * speed * 1.80 + 0.5) * 0.40 + snoise(float2(p.x * 2.8 + t * 1.10, 7.3)) * 0.45) * amp * 0.75 * edgeFade;

            float d1 = abs(p.y - (sphereHorizon + w1Offset));
            float d2 = abs(p.y - (sphereHorizon + 0.025 + w2Offset));
            float d3 = abs(p.y - (sphereHorizon - 0.020 + w3Offset));
            float d4 = abs(p.y - (sphereHorizon + w4Offset));

            float g1 = exp(-pow(d1 / (baseThick * 1.15), 2.0)) * edgeFade;
            float g2 = exp(-pow(d2 / (baseThick * 0.95), 2.0)) * edgeFade;
            float g3 = exp(-pow(d3 / (baseThick * 1.05), 2.0)) * edgeFade;
            float g4 = exp(-pow(d4 / (baseThick * 0.58), 2.0)) * edgeFade;

            // Spatial prismatic gradients across each wave ribbon
            float3 c1 = mix(colBlue, mix(colGold, colCoral, smoothstep(0.45, 0.85, uNorm)), smoothstep(0.18, 0.65, uNorm));
            float3 c2 = mix(colEmerald, colViolet, smoothstep(0.15, 0.88, uNorm));
            float3 c3 = mix(colCoral, colBlue, smoothstep(0.10, 0.85, uNorm));
            float3 c4 = mix(colGold, colEmerald, smoothstep(0.20, 0.80, uNorm));

            // Listening shifts gently warmer gold/amber while preserving optical crystal spectrum
            if (isListen > 0.5) {
                c1 = mix(c1, colGold, 0.52);
                c2 = mix(c2, colCoral, 0.42);
                c3 = mix(c3, float3(1.0, 0.74, 0.28), 0.45);
            }
            if (isError > 0.5) {
                c1 = float3(1.0, 0.24, 0.22);
                c2 = float3(1.0, 0.48, 0.20);
                c3 = float3(0.95, 0.20, 0.35);
            }

            float gain = mix(0.74, 0.82 + 0.48 * energy + 0.32 * flash, 1.0 - isIdle);
            plasma += c1 * g1 * (0.95 * gain);
            plasma += c2 * g2 * (0.68 * gain);
            plasma += c3 * g3 * (0.62 * gain);
            plasma += c4 * g4 * (0.55 * gain);

            // Incandescent white-hot optical core along central wave intersection
            float coreIntensity = exp(-pow(d1 / (baseThick * 0.34), 2.0)) * edgeFade * (0.72 + 0.55 * energy + 0.45 * flash);
            plasma += float3(1.0, 0.99, 0.96) * coreIntensity;

            // Soft optical dark halo right behind the wave ribbon so bright colors stay jewel-rich on white iOS screens
            float wideGlow = exp(-pow((p.y - sphereHorizon) / (baseThick * 2.4), 2.0)) * edgeFade;
            waveBacking = wideGlow * mix(0.36, 0.48 + 0.16 * energy, 1.0 - isIdle);
        }

        // Layer (c) + (f): 1pt Physical Fresnel Glass Rim + R/G/B Chromatic Dispersion at outer edge
        float fresnel = pow(1.0 - z, 3.6);
        float edgeBand = smoothstep(0.68, 0.995, r);
        float rimR = smoothstep(0.84, 0.985, superRadius(p * 1.028, n)) * (1.0 - smoothstep(0.985, 1.02, superRadius(p * 1.028, n)));
        float rimG = smoothstep(0.86, 0.990, r) * (1.0 - smoothstep(0.990, 1.01, r));
        float rimB = smoothstep(0.84, 0.985, superRadius(p * 0.972, n)) * (1.0 - smoothstep(0.985, 1.015, superRadius(p * 0.972, n)));

        float bottomBoost = 0.52 + 0.85 * smoothstep(-0.15, 0.92, p.y);
        float3 dispersionRim = float3(rimR * 1.05, rimG * 1.00, rimB * 1.15) * bottomBoost;
        // Subtle iridescent hue along the Fresnel glass rim
        float rimAngle = atan2(p.y, p.x);
        float3 rimIridescence = 0.82 + 0.18 * cos(rimAngle * 2.0 + float3(0.0, 2.1, 4.2) + t * 0.7);
        float3 fresnelColor = (dispersionRim * 0.65 + rimIridescence * fresnel * bottomBoost * 0.58) * edgeBand;

        // Layer (g): CoreMotion Gyroscope-Driven Crystal Specular Glint
        float3 V = float3(0.0, 0.0, 1.0);
        float3 L = normalize(float3(-0.30 + u.tilt.x * 0.45, -0.58 + u.tilt.y * 0.45, 0.76));
        float3 H = normalize(L + V);
        float specSharp = pow(max(0.0, dot(N, H)), 42.0) * 0.48;
        float specSoft = pow(max(0.0, dot(N, H)), 10.0) * 0.12;
        float3 specular = float3(0.96, 0.98, 1.0) * (specSharp + specSoft);

        // Soft filmic HDR rolloff so overlapping additive plasma glows smoothly into pure white without harsh banding
        float3 hdrPlasma = plasma / (1.0 + plasma * 0.38);

        // Combine optical glass body + additive plasma + Fresnel rim + specular glint (premultiplied alpha)
        float baseAlpha = clamp(domeAlpha + waveBacking + fresnel * 0.35 + meniscusGlow * 0.22, 0.0, 0.94);
        float plasmaLuma = max(hdrPlasma.r, max(hdrPlasma.g, hdrPlasma.b));
        float rimLuma = max(fresnelColor.r, max(fresnelColor.g, fresnelColor.b));

        float3 composedRGB = glassColor * baseAlpha + hdrPlasma + fresnelColor + specular;
        float finalAlpha = clamp(baseAlpha + plasmaLuma * 0.82 + rimLuma * 0.68 + specSharp * 0.75, 0.0, 1.0);

        // Ensure valid premultiplied alpha bounds (rgb <= alpha) for clean Metal compositing on white & dark wallpapers
        composedRGB = min(composedRGB, float3(finalAlpha));
        return float4(composedRGB * mask, finalAlpha * mask);
    }
    """
}
