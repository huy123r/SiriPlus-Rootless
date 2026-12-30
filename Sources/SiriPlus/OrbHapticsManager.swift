import Foundation
import UIKit
import CoreHaptics

/// Synchronized Core Haptics choreographer for SiriPlus Liquid Glass Orb.
/// Safely degrades to UIImpactFeedbackGenerator on older devices without a Taptic CoreHaptics engine (e.g. iPhone 6s/SE1)
/// and gracefully recovers across SpringBoard backgrounding / audio session resets.
final class OrbHapticsManager {
    static let shared = OrbHapticsManager()

    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool
    private var thinkingTimer: Timer?
    private var lastListenPeakTime: CFTimeInterval = 0

    // Pre-built patterns for near-zero latency (<1 frame sync with spring animation t0)
    private var openingPattern: CHHapticPattern?
    private var thinkingBeatPattern: CHHapticPattern?
    private var speakingStartPattern: CHHapticPattern?
    private var closingPattern: CHHapticPattern?
    private var errorPattern: CHHapticPattern?

    private init() {
        self.supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngineIfSupported()
    }

    private func prepareEngineIfSupported() {
        guard supportsHaptics else { return }
        do {
            let eng = try CHHapticEngine()
            eng.playsHapticsOnly = true
            eng.isAutoShutdownEnabled = true
            eng.stoppedHandler = { [weak self] _ in
                self?.restartEngineAsync()
            }
            eng.resetHandler = { [weak self] in
                self?.restartEngineAsync()
            }
            self.engine = eng
            try eng.start()
            buildPatterns()
        } catch {
            NSLog("[SiriPlus] CoreHaptics init skipped: %@", error.localizedDescription)
        }
    }

    private func restartEngineAsync() {
        DispatchQueue.main.async {
            do {
                try self.engine?.start()
            } catch {
                NSLog("[SiriPlus] CoreHaptics restart failed: %@", error.localizedDescription)
            }
        }
    }

    private func buildPatterns() {
        // opening:
        // 0.00 transient (0.45, 0.70)
        // 0.09 continuous 0.16s intensity ramp 0.20 -> 0.50 (sharpness 0.20)
        // 0.26 transient (0.90, 0.50) at full bloom peak
        // 0.36 transient (0.35, 0.30) on spring settle
        let openEvents: [CHHapticEvent] = [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.70)
            ], relativeTime: 0.00),
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.20)
            ], relativeTime: 0.09, duration: 0.16),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.90),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.50)
            ], relativeTime: 0.26),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.30)
            ], relativeTime: 0.36)
        ]
        let openCurve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.09, value: 0.20),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.25, value: 0.50)
            ],
            relativeTime: 0.0
        )
        openingPattern = try? CHHapticPattern(events: openEvents, parameterCurves: [openCurve])

        // thinking heartbeat (repeated every 1.2s): 0.00 (0.35, 0.20), 0.14 (0.22, 0.20)
        let thinkEvents: [CHHapticEvent] = [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.20)
            ], relativeTime: 0.00),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.22),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.20)
            ], relativeTime: 0.14)
        ]
        thinkingBeatPattern = try? CHHapticPattern(events: thinkEvents, parameterCurves: [])

        // speaking start: 0.00 (0.60, 0.60), 0.08 (0.40, 0.80)
        let speakEvents: [CHHapticEvent] = [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.60),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.60)
            ], relativeTime: 0.00),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.40),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.80)
            ], relativeTime: 0.08)
        ]
        speakingStartPattern = try? CHHapticPattern(events: speakEvents, parameterCurves: [])

        // closing: 0.00 continuous 0.12s ramp 0.40 -> 0.05 (sharpness 0.30), 0.28 transient (0.50, 0.90)
        let closeEvents: [CHHapticEvent] = [
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.30)
            ], relativeTime: 0.00, duration: 0.12),
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.50),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90)
            ], relativeTime: 0.28)
        ]
        let closeCurve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.00, value: 0.40),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.12, value: 0.05)
            ],
            relativeTime: 0.0
        )
        closingPattern = try? CHHapticPattern(events: closeEvents, parameterCurves: [closeCurve])

        // error: triple crisp transient (0.70, 0.90) at 0.00, 0.10, 0.20
        let errEvents: [CHHapticEvent] = [0.00, 0.10, 0.20].map { t in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.70),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90)
            ], relativeTime: t)
        }
        errorPattern = try? CHHapticPattern(events: errEvents, parameterCurves: [])
    }

    private func play(_ pattern: CHHapticPattern?, fallbackStyle: UIImpactFeedbackGenerator.FeedbackStyle) {
        if supportsHaptics, let eng = engine, let pat = pattern {
            do {
                try eng.start()
                let player = try eng.makePlayer(with: pat)
                try player.start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                // Fall back silently if audio session temporarily preempts CoreHaptics
            }
        }
        UIImpactFeedbackGenerator(style: fallbackStyle).impactOccurred()
    }

    func playOpening() {
        stopThinkingPulse()
        play(openingPattern, fallbackStyle: .medium)
    }

    func playClosing() {
        stopThinkingPulse()
        play(closingPattern, fallbackStyle: .light)
    }

    func playSpeakingStart() {
        stopThinkingPulse()
        play(speakingStartPattern, fallbackStyle: .medium)
    }

    func playError() {
        stopThinkingPulse()
        play(errorPattern, fallbackStyle: .heavy)
    }

    func playDragSnap() {
        if supportsHaptics, let eng = engine {
            let ev = CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.28),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65)
            ], relativeTime: 0)
            if let pat = try? CHHapticPattern(events: [ev], parameterCurves: []) {
                try? eng.start()
                try? eng.makePlayer(with: pat).start(atTime: CHHapticTimeImmediate)
                return
            }
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Listening peak tick: intensity 0.15–0.35 scaled by voice amplitude, sharpness 0.80, min 120ms spacing.
    func playListeningPeak(level: Float) {
        let now = CACurrentMediaTime()
        guard now - lastListenPeakTime >= 0.12 else { return }
        lastListenPeakTime = now

        guard supportsHaptics, let eng = engine else { return }
        let intensity = min(0.35, max(0.15, 0.15 + level * 0.20))
        let ev = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.80)
        ], relativeTime: 0)
        if let pat = try? CHHapticPattern(events: [ev], parameterCurves: []) {
            try? eng.start()
            try? eng.makePlayer(with: pat).start(atTime: CHHapticTimeImmediate)
        }
    }

    func startThinkingPulse() {
        stopThinkingPulse()
        play(thinkingBeatPattern, fallbackStyle: .light)
        let t = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.supportsHaptics, let eng = self.engine, let pat = self.thinkingBeatPattern {
                try? eng.start()
                try? eng.makePlayer(with: pat).start(atTime: CHHapticTimeImmediate)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        thinkingTimer = t
    }

    func stopThinkingPulse() {
        thinkingTimer?.invalidate()
        thinkingTimer = nil
    }
}
