import Foundation
import UIKit
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Pass-through Floating Window inside SpringBoard

private final class SiriPlusPassThroughWindow: UIWindow {
    weak var floatingOrb: UIView?
    weak var floatingStatusPill: UIView?
    var isPanelPresented: Bool = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if isPanelPresented {
            return hit
        }
        if let orb = floatingOrb, !orb.isHidden, orb.alpha > 0.01, (hit === orb || hit.isDescendant(of: orb)) {
            return hit
        }
        if let pill = floatingStatusPill, !pill.isHidden, pill.alpha > 0.01, (hit === pill || hit.isDescendant(of: pill)) {
            return hit
        }
        return nil
    }
}

// MARK: - Minimal Optical Audio Telemetry Strip (Header Voice Indicator)

private final class VoiceWaveformView: UIView {
    private var barLayers: [CALayer] = []
    private let barCount = 9
    private var currentColor = UIColor(red: 0.94, green: 0.96, blue: 0.99, alpha: 1.0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for _ in 0..<barCount {
            let l = CALayer()
            l.backgroundColor = currentColor.withAlphaComponent(0.24).cgColor
            l.cornerRadius = 1.25
            layer.addSublayer(l)
            barLayers.append(l)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        update(level: 0.0, active: false, color: currentColor)
    }

    func update(level: Float, active: Bool, color: UIColor) {
        currentColor = color
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        let barWidth: CGFloat = 2.5
        let spacing = (w - CGFloat(barCount) * barWidth) / CGFloat(max(1, barCount - 1))
        let mid = CGFloat(barCount - 1) / 2.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<barCount {
            let dist = abs(CGFloat(i) - mid) / max(1.0, mid)
            let envelope = 1.0 - dist * 0.55
            let jitter: CGFloat = active ? CGFloat.random(in: 0.75...1.06) : 1.0
            let norm = active ? min(1.0, max(0.16, CGFloat(level) * envelope * jitter + 0.12)) : 0.16
            let barH = max(2.5, h * norm)
            let x = CGFloat(i) * (barWidth + spacing)
            let y = (h - barH) * 0.5
            barLayers[i].frame = CGRect(x: x, y: y, width: barWidth, height: barH)
            barLayers[i].backgroundColor = color.withAlphaComponent(active ? 0.90 : 0.22).cgColor
        }
        CATransaction.commit()
    }
}

// MARK: - Overlay Manager

final class SiriPlusOverlayManager {
    static let shared = SiriPlusOverlayManager()

    private var overlayWindow: SiriPlusPassThroughWindow?
    private var rootVC: SiriPlusHostController?

    private init() {}

    func installIfNeeded() {
        let work = {
            guard self.overlayWindow == nil else {
                self.refreshVisibility()
                return
            }
            guard let windowScene = self.activeWindowScene() else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.installIfNeeded()
                }
                return
            }

            let window = SiriPlusPassThroughWindow(windowScene: windowScene)
            window.windowLevel = UIWindow.Level(rawValue: 1050)
            window.backgroundColor = .clear

            let hostVC = SiriPlusHostController()
            hostVC.ownerWindow = window
            window.rootViewController = hostVC
            window.isHidden = false

            self.overlayWindow = window
            self.rootVC = hostVC
            self.refreshVisibility()
            NSLog("[SiriPlus] Liquid Glass floating overlay installed")
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func refreshVisibility() {
        DispatchQueue.main.async {
            let prefs = PreferenceManager.shared.preferences
            let shouldShowOrb = prefs.tweakEnabled && prefs.showFloatingButton
            if shouldShowOrb && self.overlayWindow == nil && Bundle.main.bundleIdentifier == "com.apple.springboard" {
                self.installIfNeeded()
                return
            }
            self.rootVC?.setOrbVisible(shouldShowOrb)
        }
    }

    func openAssistantPanel(initialTab: Int = 0) {
        DispatchQueue.main.async {
            if self.overlayWindow == nil {
                self.installIfNeeded()
            }
            self.rootVC?.showPanel(initialTab: initialTab)
        }
    }

    func startHandsFreeVietnameseListening(autoStopOnSilence: Bool, sourceLabel: String) {
        DispatchQueue.main.async {
            if self.overlayWindow == nil {
                self.installIfNeeded()
            }
            self.rootVC?.beginFloatingOrbVoiceSession(autoStopOnSilence: autoStopOnSilence, sourceLabel: sourceLabel)
        }
    }

    func dismissPanelIfOpen() {
        DispatchQueue.main.async {
            self.rootVC?.hidePanel()
        }
    }

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }
}

// MARK: - SiriPlus Liquid Glass & Quiet Obsidian Sheet Controller

private final class SiriPlusHostController: UIViewController, UITextFieldDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UITableViewDataSource, UITableViewDelegate {
    weak var ownerWindow: SiriPlusPassThroughWindow?

    // Unslop + Impeccable Quiet Obsidian Neutral Ramp (zero neon borders, zero purple chrome)
    private let bgSheet = UIColor(red: 0.063, green: 0.067, blue: 0.082, alpha: 0.90)      // #101115
    private let bgSurface = UIColor(red: 0.098, green: 0.104, blue: 0.125, alpha: 0.94)    // #191B20
    private let bgControl = UIColor(red: 0.133, green: 0.141, blue: 0.169, alpha: 0.96)    // #22242B
    private let hairline = UIColor.white.withAlphaComponent(0.09)
    private let textPrimary = UIColor(red: 0.957, green: 0.961, blue: 0.973, alpha: 1.0)   // #F4F5F8
    private let textSecondary = UIColor(red: 0.608, green: 0.631, blue: 0.675, alpha: 1.0) // #9BA1AC
    private let textMuted = UIColor(red: 0.420, green: 0.443, blue: 0.486, alpha: 1.0)     // #6B717C
    private let accentIce = UIColor(red: 0.40, green: 0.74, blue: 1.0, alpha: 1.0)         // Restrained optical accent
    private let listenAmber = UIColor(red: 0.96, green: 0.66, blue: 0.20, alpha: 1.0)
    private let recordRed = UIColor(red: 0.90, green: 0.28, blue: 0.28, alpha: 1.0)

    // Floating Liquid Glass Prism Orb + Compact Floating Status Pill (for Hold-to-Speak & Hey Siri)
    private let orbContainer = UIView()
    private let floatingOrb = AssistantOrbView()
    private var orbLongPressGesture: UILongPressGestureRecognizer?
    private var isOrbExpanded = false
    private let orbIdleSize = CGSize(width: 58, height: 58)
    private let orbActiveSize = CGSize(width: 104, height: 84)
    private let orbStatusPill = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
    private let orbStatusDot = UIView()
    private let orbStatusLabel = UILabel()

    // Sheet Panel Chrome
    private let backdropView = UIView()
    private let panelContainer = UIView()
    private let panelBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
    private let grabberView = UIView()

    // Header
    private let headerOrb = AssistantOrbView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let waveformView = VoiceWaveformView()
    private let speakToggleButton = UIButton(type: .system)

    // 2-Tab Switcher
    private let tabControl = UISegmentedControl(items: ["Trò chuyện", "Kho dữ liệu"])

    // Tab 0: Chat View
    private let chatContainer = UIView()
    private let chatTextView = UITextView()
    private let attachmentBar = UIView()
    private let attachmentLabel = UILabel()
    private let inputField = UITextField()
    private let micButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)

    // Tab 1: Personal Brain Data Hub
    private let dataHubContainer = UIView()
    private let dataTableView = UITableView(frame: .zero, style: .plain)
    private let dataEmptyLabel = UILabel()

    private var panelBottomConstraint: NSLayoutConstraint?
    private var pickerSavesToHub = false

    // Voice capture & hands-free orb state
    private var audioRecorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var isRecording = false
    private var isBusy = false
    private var isOrbHandsFreeSession = false
    private var autoStopOnSilence = false
    private var heardSpeechInSession = false
    private var silenceStartTime: Date?
    private var voiceSourceLabel = ""
    private var recordingMeterTimer: Timer?
    private var recordingStartTime: Date?
    private var pillDismissWorkItem: DispatchWorkItem?

    private var attachedImageData: Data?
    private var attachedImageName: String?
    private var attachedFile: (name: String, content: String)?
    private var lastReplyText: String = ""
    private let transcriptLog = NSMutableAttributedString()
    private var savedDocuments: [SavedDocumentItem] = []
    private var savedNotes: [PersonalNoteItem] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupFloatingOrb()
        setupPanelUI()
        setupKeyboardObservers()
        bindSpeakerTelemetry()
        loadPersistedConversationPreview()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clampOrbInsideVisibleBounds()
    }

    private func clampOrbInsideVisibleBounds() {
        let b = view.bounds
        guard b.width > 80, b.height > 80 else { return }
        let halfW = orbContainer.bounds.width * 0.5
        let halfH = orbContainer.bounds.height * 0.5
        let minX = halfW + 12
        let maxX = max(minX, b.width - halfW - 12)
        let minY = max(view.safeAreaInsets.top + halfH + 10, halfH + 24)
        let maxY = max(minY, b.height - view.safeAreaInsets.bottom - halfH - 16)

        var c = orbContainer.center
        let clampedX = min(max(c.x, minX), maxX)
        let clampedY = min(max(c.y, minY), maxY)
        if abs(c.x - clampedX) > 1.0 || abs(c.y - clampedY) > 1.0 {
            c.x = clampedX
            c.y = clampedY
            orbContainer.center = c
            if !orbStatusPill.isHidden {
                repositionOrbStatusPill()
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setOrbVisible(_ visible: Bool) {
        let keepOrbForVoice = isRecording || isBusy || VietnameseSpeaker.shared.isCurrentlySpeaking
        orbContainer.isHidden = (!visible && !keepOrbForVoice) || (ownerWindow?.isPanelPresented == true)
    }

    private func bindSpeakerTelemetry() {
        VietnameseSpeaker.shared.onSpeakingStateChanged = { [weak self] speaking in
            guard let self = self else { return }
            if speaking {
                OrbHapticsManager.shared.playSpeakingStart()
                self.floatingOrb.setState(.speaking)
                self.headerOrb.setState(.speaking)
                if self.ownerWindow?.isPanelPresented == false {
                    self.setOrbExpanded(true, withHaptic: false)
                }
                self.speakToggleButton.setImage(UIImage(systemName: "speaker.slash"), for: .normal)
                self.speakToggleButton.tintColor = self.textPrimary
                if !self.isRecording && !self.isBusy {
                    self.statusLabel.text = "Đang trả lời"
                    if self.ownerWindow?.isPanelPresented == false {
                        self.showOrbStatusPill(text: "Đang trả lời · Chạm để dừng", dotColor: self.accentIce, autoHideAfter: nil)
                    }
                }
            } else {
                if !self.isRecording && !self.isBusy {
                    OrbHapticsManager.shared.stopThinkingPulse()
                    self.floatingOrb.setState(.idle)
                    self.headerOrb.setState(.idle)
                    self.setOrbExpanded(false, withHaptic: self.isOrbExpanded)
                    self.waveformView.update(level: 0.0, active: false, color: self.textPrimary)
                    self.statusLabel.text = self.idleStatusText()
                    self.hideOrbStatusPill(after: 0.7)
                    self.isOrbHandsFreeSession = false
                    let prefs = PreferenceManager.shared.preferences
                    self.setOrbVisible(prefs.tweakEnabled && prefs.showFloatingButton)
                }
                self.speakToggleButton.setImage(UIImage(systemName: "speaker.wave.2"), for: .normal)
                self.speakToggleButton.tintColor = self.textSecondary
            }
        }

        VietnameseSpeaker.shared.onAudioLevelChanged = { [weak self] level in
            guard let self = self else { return }
            guard !self.isRecording else { return }
            self.floatingOrb.updateAudioLevel(level)
            self.headerOrb.updateAudioLevel(level)
            self.waveformView.update(level: level, active: level > 0.02, color: self.accentIce)
        }

        VietnameseSpeaker.shared.onTTSStatusChanged = { [weak self] status in
            guard let self = self else { return }
            if !self.isRecording && !self.isBusy {
                self.statusLabel.text = status
            }
        }
    }

    private func idleStatusText() -> String {
        let model = PreferenceManager.shared.preferences.getModel()
        let docs = PersonalDataStore.shared.documentsSnapshot.count
        let notes = PersonalDataStore.shared.notesSnapshot.count
        return "\(model) · \(docs) tài liệu · \(notes) ghi chú"
    }

    // MARK: - Floating Liquid Glass Prism Orb (Tap = Panel / Stop, Hold = Start Speaking, Tap Again = Send)

    private func setupFloatingOrb() {
        let w = orbIdleSize.width
        let h = orbIdleSize.height
        orbContainer.frame = CGRect(x: UIScreen.main.bounds.width - w - 14, y: 180, width: w, height: h)
        orbContainer.backgroundColor = .clear
        orbContainer.clipsToBounds = false

        floatingOrb.frame = orbContainer.bounds
        floatingOrb.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        orbContainer.addSubview(floatingOrb)

        let tap = UITapGestureRecognizer(target: self, action: #selector(orbTapped))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleOrbLongPress(_:)))
        hold.minimumPressDuration = 0.36
        hold.allowableMovement = 14
        self.orbLongPressGesture = hold
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleOrbPan(_:)))

        orbContainer.addGestureRecognizer(tap)
        orbContainer.addGestureRecognizer(hold)
        orbContainer.addGestureRecognizer(pan)

        view.addSubview(orbContainer)
        ownerWindow?.floatingOrb = orbContainer

        // Compact frosted status pill shown beside/above the floating orb during hands-free voice turns
        orbStatusPill.layer.cornerRadius = 16
        orbStatusPill.layer.cornerCurve = .continuous
        orbStatusPill.clipsToBounds = true
        orbStatusPill.layer.borderWidth = 1.0
        orbStatusPill.layer.borderColor = hairline.cgColor
        orbStatusPill.isHidden = true
        orbStatusPill.alpha = 0

        orbStatusDot.layer.cornerRadius = 3.5
        orbStatusDot.backgroundColor = accentIce
        orbStatusDot.translatesAutoresizingMaskIntoConstraints = false

        orbStatusLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        orbStatusLabel.textColor = textPrimary
        orbStatusLabel.lineBreakMode = .byTruncatingTail
        orbStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        orbStatusPill.contentView.addSubview(orbStatusDot)
        orbStatusPill.contentView.addSubview(orbStatusLabel)

        NSLayoutConstraint.activate([
            orbStatusDot.leadingAnchor.constraint(equalTo: orbStatusPill.contentView.leadingAnchor, constant: 12),
            orbStatusDot.centerYAnchor.constraint(equalTo: orbStatusPill.contentView.centerYAnchor),
            orbStatusDot.widthAnchor.constraint(equalToConstant: 7),
            orbStatusDot.heightAnchor.constraint(equalToConstant: 7),

            orbStatusLabel.leadingAnchor.constraint(equalTo: orbStatusDot.trailingAnchor, constant: 8),
            orbStatusLabel.trailingAnchor.constraint(equalTo: orbStatusPill.contentView.trailingAnchor, constant: -12),
            orbStatusLabel.centerYAnchor.constraint(equalTo: orbStatusPill.contentView.centerYAnchor)
        ])

        let pillTap = UITapGestureRecognizer(target: self, action: #selector(orbPillTapped))
        orbStatusPill.addGestureRecognizer(pillTap)

        view.addSubview(orbStatusPill)
        ownerWindow?.floatingStatusPill = orbStatusPill
    }

    private func repositionOrbStatusPill() {
        let labelSize = orbStatusLabel.sizeThatFits(CGSize(width: 220, height: 24))
        let pillW = min(view.bounds.width - 32, max(124, labelSize.width + 42))
        let pillH: CGFloat = 32
        let orbFrame = orbContainer.frame

        var x = orbFrame.midX - pillW * 0.5
        x = max(16, min(view.bounds.width - pillW - 16, x))
        var y = orbFrame.minY - pillH - 10
        if y < view.safeAreaInsets.top + 8 {
            y = orbFrame.maxY + 10
        }
        orbStatusPill.frame = CGRect(x: x, y: y, width: pillW, height: pillH)
    }

    private func showOrbStatusPill(text: String, dotColor: UIColor, autoHideAfter: TimeInterval?) {
        pillDismissWorkItem?.cancel()
        orbStatusLabel.text = text
        orbStatusDot.backgroundColor = dotColor
        repositionOrbStatusPill()
        orbStatusPill.isHidden = false
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            self.orbStatusPill.alpha = 1.0
        }
        if let delay = autoHideAfter {
            hideOrbStatusPill(after: delay)
        }
    }

    private func hideOrbStatusPill(after delay: TimeInterval = 0) {
        pillDismissWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UIView.animate(withDuration: 0.18, animations: {
                self.orbStatusPill.alpha = 0
            }) { _ in
                if self.orbStatusPill.alpha == 0 {
                    self.orbStatusPill.isHidden = true
                }
            }
        }
        pillDismissWorkItem = work
        if delay <= 0 {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    @objc private func orbPillTapped() {
        if isRecording {
            stopAndSendRecording()
        } else {
            showPanel(initialTab: 0)
        }
    }

    @objc private func handleOrbLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        guard !isRecording && !isBusy else { return }
        beginFloatingOrbVoiceSession(autoStopOnSilence: false, sourceLabel: "")
    }

    func beginFloatingOrbVoiceSession(autoStopOnSilence: Bool, sourceLabel: String) {
        guard !isRecording && !isBusy else { return }
        if ownerWindow?.isPanelPresented == true {
            hidePanel()
        }
        orbContainer.isHidden = false
        isOrbHandsFreeSession = true
        self.autoStopOnSilence = autoStopOnSilence
        self.voiceSourceLabel = sourceLabel
        self.heardSpeechInSession = false
        self.silenceStartTime = nil

        setOrbExpanded(true, withHaptic: true)

        let initialHint = sourceLabel.isEmpty
            ? "Đang nghe 0:00 · Chạm nút để gửi"
            : "\(sourceLabel) · Đang nghe"
        showOrbStatusPill(text: initialHint, dotColor: listenAmber, autoHideAfter: nil)
        startRecording(handsFreeOrb: true)
    }

    private func setOrbExpanded(_ expanded: Bool, withHaptic: Bool) {
        guard isOrbExpanded != expanded else { return }
        isOrbExpanded = expanded
        let targetSize = expanded ? orbActiveSize : orbIdleSize
        let boundsW = max(view.bounds.width, UIScreen.main.bounds.width)
        let boundsH = max(view.bounds.height, UIScreen.main.bounds.height)

        var center = orbContainer.center
        let marginX = targetSize.width * 0.5 + 14
        let onLeft = center.x < boundsW * 0.5
        center.x = onLeft ? marginX : (boundsW - marginX)
        center.y = min(max(center.y, 88), boundsH - 110)

        if withHaptic {
            if expanded {
                OrbHapticsManager.shared.playOpening()
            } else {
                OrbHapticsManager.shared.playClosing()
            }
        }

        if UIAccessibility.isReduceMotionEnabled {
            orbContainer.bounds = CGRect(origin: .zero, size: targetSize)
            orbContainer.center = center
            orbContainer.transform = .identity
            floatingOrb.setNeedsLayout()
            if !orbStatusPill.isHidden { repositionOrbStatusPill() }
            return
        }

        if expanded {
            // Droplet bloom stretch (1.08 vertical -> spring settle 1.0, response 0.45, damping 0.72)
            orbContainer.transform = CGAffineTransform(scaleX: 0.94, y: 1.08)
            UIView.animate(
                withDuration: 0.46,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.55,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.orbContainer.bounds = CGRect(origin: .zero, size: targetSize)
                self.orbContainer.center = center
                self.orbContainer.transform = .identity
                self.floatingOrb.frame = self.orbContainer.bounds
                if !self.orbStatusPill.isHidden {
                    self.repositionOrbStatusPill()
                }
            }
        } else {
            // Crisp spring contraction back to compact crystal jewel (response 0.35, damping 0.86)
            UIView.animate(
                withDuration: 0.35,
                delay: 0,
                usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0.25,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.orbContainer.bounds = CGRect(origin: .zero, size: targetSize)
                self.orbContainer.center = center
                self.orbContainer.transform = .identity
                self.floatingOrb.frame = self.orbContainer.bounds
                if !self.orbStatusPill.isHidden {
                    self.repositionOrbStatusPill()
                }
            }
        }
    }

    private func triggerOrbErrorFeedback(pillMessage: String) {
        OrbHapticsManager.shared.playError()
        floatingOrb.setState(.error)
        if ownerWindow?.isPanelPresented == false {
            showOrbStatusPill(text: pillMessage, dotColor: recordRed, autoHideAfter: 2.2)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self = self else { return }
            if !self.isRecording && !self.isBusy && !VietnameseSpeaker.shared.isCurrentlySpeaking {
                self.floatingOrb.setState(.idle)
                self.setOrbExpanded(false, withHaptic: false)
                self.isOrbHandsFreeSession = false
                let prefs = PreferenceManager.shared.preferences
                self.setOrbVisible(prefs.tweakEnabled && prefs.showFloatingButton)
            }
        }
    }

    @objc private func handleOrbPan(_ gesture: UIPanGestureRecognizer) {
        if let holdState = orbLongPressGesture?.state, holdState == .began || holdState == .changed {
            gesture.setTranslation(.zero, in: view)
            return
        }
        let translation = gesture.translation(in: view)
        var center = orbContainer.center
        center.x += translation.x
        center.y += translation.y
        orbContainer.center = center
        gesture.setTranslation(.zero, in: view)

        // Elastic liquid squish following drag velocity
        if gesture.state == .changed && !UIAccessibility.isReduceMotionEnabled {
            let vel = gesture.velocity(in: view)
            let stretchX = min(0.08, max(-0.08, (abs(vel.x) - abs(vel.y)) / 4200.0))
            orbContainer.transform = CGAffineTransform(scaleX: 1.0 + stretchX, y: 1.0 - stretchX)
        }

        if !orbStatusPill.isHidden {
            repositionOrbStatusPill()
        }

        if gesture.state == .ended || gesture.state == .cancelled {
            let bounds = view.bounds
            let halfW = orbContainer.bounds.width * 0.5
            let halfH = orbContainer.bounds.height * 0.5
            let snapX: CGFloat = (center.x < bounds.midX) ? (halfW + 14) : (bounds.width - halfW - 14)
            let minY = max(view.safeAreaInsets.top + halfH + 10, halfH + 24)
            let maxY = max(minY, bounds.height - view.safeAreaInsets.bottom - halfH - 16)
            let clampedY = min(max(center.y, minY), maxY)
            OrbHapticsManager.shared.playDragSnap()
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction]
            ) {
                self.orbContainer.center = CGPoint(x: snapX, y: clampedY)
                self.orbContainer.transform = .identity
                if !self.orbStatusPill.isHidden {
                    self.repositionOrbStatusPill()
                }
            }
        }
    }

    @objc private func orbTapped() {
        // 1. If recording via Hold-to-Speak or Hey Siri, 1 tap finishes and sends question to AI!
        if isRecording {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            stopAndSendRecording()
            return
        }
        // 2. If currently speaking aloud on the floating orb, 1 tap stops playback cleanly
        if VietnameseSpeaker.shared.isCurrentlySpeaking {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            VietnameseSpeaker.shared.stop()
            return
        }
        // 3. Ignore accidental taps while AI is thinking
        if isBusy {
            return
        }
        // 4. Otherwise open the full SiriPlus sheet
        showPanel(initialTab: 0)
    }

    // MARK: - Quiet Obsidian Native Sheet Layout (4px Grid, Nested Radii, Zero Slop)

    private func setupPanelUI() {
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.46)
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isHidden = true
        let tapOut = UITapGestureRecognizer(target: self, action: #selector(hidePanel))
        backdropView.addGestureRecognizer(tapOut)
        view.addSubview(backdropView)

        panelContainer.backgroundColor = bgSheet
        panelContainer.layer.cornerRadius = 24
        panelContainer.layer.cornerCurve = .continuous
        panelContainer.layer.borderWidth = 1.0
        panelContainer.layer.borderColor = hairline.cgColor
        panelContainer.clipsToBounds = true
        panelContainer.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.isHidden = true
        view.addSubview(panelContainer)

        panelBlur.translatesAutoresizingMaskIntoConstraints = false
        panelBlur.alpha = 0.55
        panelContainer.addSubview(panelBlur)

        // Native top sheet grabber
        grabberView.backgroundColor = UIColor.white.withAlphaComponent(0.22)
        grabberView.layer.cornerRadius = 2
        grabberView.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.addSubview(grabberView)

        headerOrb.translatesAutoresizingMaskIntoConstraints = false
        headerOrb.configureAsHeaderBadge()

        titleLabel.text = "SiriPlus"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = idleStatusText()
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        statusLabel.textColor = textSecondary
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        waveformView.translatesAutoresizingMaskIntoConstraints = false

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        speakToggleButton.setImage(UIImage(systemName: "speaker.wave.2", withConfiguration: iconCfg), for: .normal)
        speakToggleButton.tintColor = textSecondary
        speakToggleButton.addTarget(self, action: #selector(replayOrStopSpeech), for: .touchUpInside)

        let resetButton = UIButton(type: .system)
        resetButton.setImage(UIImage(systemName: "arrow.counterclockwise", withConfiguration: iconCfg), for: .normal)
        resetButton.tintColor = textSecondary
        resetButton.addTarget(self, action: #selector(resetConversation), for: .touchUpInside)

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: iconCfg), for: .normal)
        closeButton.tintColor = textSecondary
        closeButton.addTarget(self, action: #selector(hidePanel), for: .touchUpInside)

        for b in [speakToggleButton, resetButton, closeButton] {
            b.widthAnchor.constraint(equalToConstant: 32).isActive = true
            b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }

        let headerActions = UIStackView(arrangedSubviews: [speakToggleButton, resetButton, closeButton])
        headerActions.axis = .horizontal
        headerActions.spacing = 4
        headerActions.translatesAutoresizingMaskIntoConstraints = false

        let divider = UIView()
        divider.backgroundColor = hairline
        divider.translatesAutoresizingMaskIntoConstraints = false

        tabControl.selectedSegmentIndex = 0
        tabControl.backgroundColor = bgSurface
        tabControl.selectedSegmentTintColor = bgControl
        tabControl.setTitleTextAttributes([.foregroundColor: textSecondary, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
        tabControl.setTitleTextAttributes([.foregroundColor: textPrimary, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .selected)
        tabControl.addTarget(self, action: #selector(tabChanged), for: .valueChanged)
        tabControl.translatesAutoresizingMaskIntoConstraints = false

        panelContainer.addSubview(headerOrb)
        panelContainer.addSubview(titleLabel)
        panelContainer.addSubview(statusLabel)
        panelContainer.addSubview(waveformView)
        panelContainer.addSubview(headerActions)
        panelContainer.addSubview(divider)
        panelContainer.addSubview(tabControl)

        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.addSubview(chatContainer)
        setupChatTab()

        dataHubContainer.translatesAutoresizingMaskIntoConstraints = false
        dataHubContainer.isHidden = true
        panelContainer.addSubview(dataHubContainer)
        setupDataHubTab()

        let bottomConstraint = panelContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        self.panelBottomConstraint = bottomConstraint

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            panelContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            panelContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            bottomConstraint,
            panelContainer.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.64),

            panelBlur.topAnchor.constraint(equalTo: panelContainer.topAnchor),
            panelBlur.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor),
            panelBlur.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor),
            panelBlur.bottomAnchor.constraint(equalTo: panelContainer.bottomAnchor),

            grabberView.topAnchor.constraint(equalTo: panelContainer.topAnchor, constant: 8),
            grabberView.centerXAnchor.constraint(equalTo: panelContainer.centerXAnchor),
            grabberView.widthAnchor.constraint(equalToConstant: 36),
            grabberView.heightAnchor.constraint(equalToConstant: 4),

            headerOrb.topAnchor.constraint(equalTo: grabberView.bottomAnchor, constant: 12),
            headerOrb.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor, constant: 16),
            headerOrb.widthAnchor.constraint(equalToConstant: 36),
            headerOrb.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.topAnchor.constraint(equalTo: headerOrb.topAnchor, constant: -1),
            titleLabel.leadingAnchor.constraint(equalTo: headerOrb.trailingAnchor, constant: 12),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: waveformView.leadingAnchor, constant: -8),

            waveformView.centerYAnchor.constraint(equalTo: headerOrb.centerYAnchor),
            waveformView.trailingAnchor.constraint(equalTo: headerActions.leadingAnchor, constant: -8),
            waveformView.widthAnchor.constraint(equalToConstant: 44),
            waveformView.heightAnchor.constraint(equalToConstant: 16),

            headerActions.centerYAnchor.constraint(equalTo: headerOrb.centerYAnchor),
            headerActions.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor, constant: -12),

            divider.topAnchor.constraint(equalTo: headerOrb.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            tabControl.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            tabControl.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor, constant: 16),
            tabControl.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor, constant: -16),
            tabControl.heightAnchor.constraint(equalToConstant: 32),

            chatContainer.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 12),
            chatContainer.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor, constant: 16),
            chatContainer.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor, constant: -16),
            chatContainer.bottomAnchor.constraint(equalTo: panelContainer.bottomAnchor, constant: -16),

            dataHubContainer.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 12),
            dataHubContainer.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor, constant: 16),
            dataHubContainer.trailingAnchor.constraint(equalTo: panelContainer.trailingAnchor, constant: -16),
            dataHubContainer.bottomAnchor.constraint(equalTo: panelContainer.bottomAnchor, constant: -16)
        ])
    }

    private func setupChatTab() {
        chatTextView.backgroundColor = bgSurface
        chatTextView.layer.cornerRadius = 16
        chatTextView.layer.cornerCurve = .continuous
        chatTextView.layer.borderWidth = 1.0
        chatTextView.layer.borderColor = hairline.cgColor
        chatTextView.isEditable = false
        chatTextView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        chatTextView.indicatorStyle = .white
        chatTextView.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.backgroundColor = bgControl
        attachmentBar.layer.cornerRadius = 10
        attachmentBar.layer.cornerCurve = .continuous
        attachmentBar.layer.borderWidth = 1.0
        attachmentBar.layer.borderColor = hairline.cgColor
        attachmentBar.isHidden = true
        attachmentBar.translatesAutoresizingMaskIntoConstraints = false

        attachmentLabel.font = .systemFont(ofSize: 12, weight: .medium)
        attachmentLabel.textColor = textPrimary
        attachmentLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearAttachBtn = UIButton(type: .system)
        clearAttachBtn.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)), for: .normal)
        clearAttachBtn.tintColor = textSecondary
        clearAttachBtn.addTarget(self, action: #selector(clearAttachments), for: .touchUpInside)
        clearAttachBtn.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.addSubview(attachmentLabel)
        attachmentBar.addSubview(clearAttachBtn)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        let photoBtn = UIButton(type: .system)
        photoBtn.setImage(UIImage(systemName: "photo", withConfiguration: iconCfg), for: .normal)
        photoBtn.tintColor = textSecondary
        photoBtn.addTarget(self, action: #selector(attachPhotoTapped), for: .touchUpInside)

        let fileBtn = UIButton(type: .system)
        fileBtn.setImage(UIImage(systemName: "doc.text", withConfiguration: iconCfg), for: .normal)
        fileBtn.tintColor = textSecondary
        fileBtn.addTarget(self, action: #selector(attachFileTapped), for: .touchUpInside)

        inputField.backgroundColor = bgSurface
        inputField.textColor = textPrimary
        inputField.tintColor = textPrimary
        inputField.layer.cornerRadius = 12
        inputField.layer.cornerCurve = .continuous
        inputField.layer.borderWidth = 1.0
        inputField.layer.borderColor = hairline.cgColor
        inputField.font = .systemFont(ofSize: 14, weight: .regular)
        inputField.attributedPlaceholder = NSAttributedString(
            string: "Nhập câu hỏi",
            attributes: [.foregroundColor: textMuted]
        )
        let leftPad = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 40))
        inputField.leftView = leftPad
        inputField.leftViewMode = .always
        inputField.returnKeyType = .send
        inputField.delegate = self

        sendButton.setImage(UIImage(systemName: "arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        sendButton.tintColor = bgSheet
        sendButton.backgroundColor = textPrimary
        sendButton.layer.cornerRadius = 16
        sendButton.addTarget(self, action: #selector(sendTextTapped), for: .touchUpInside)

        micButton.setImage(UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)), for: .normal)
        micButton.tintColor = textPrimary
        micButton.backgroundColor = bgControl
        micButton.layer.cornerRadius = 18
        micButton.layer.borderWidth = 1.0
        micButton.layer.borderColor = hairline.cgColor
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)

        for b in [photoBtn, fileBtn] {
            b.widthAnchor.constraint(equalToConstant: 32).isActive = true
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        sendButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        sendButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        micButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        micButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        inputField.heightAnchor.constraint(equalToConstant: 40).isActive = true

        let inputRow = UIStackView(arrangedSubviews: [photoBtn, fileBtn, inputField, sendButton, micButton])
        inputRow.axis = .horizontal
        inputRow.spacing = 8
        inputRow.alignment = .center
        inputRow.translatesAutoresizingMaskIntoConstraints = false

        chatContainer.addSubview(chatTextView)
        chatContainer.addSubview(attachmentBar)
        chatContainer.addSubview(inputRow)

        NSLayoutConstraint.activate([
            chatTextView.topAnchor.constraint(equalTo: chatContainer.topAnchor),
            chatTextView.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            chatTextView.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            chatTextView.bottomAnchor.constraint(equalTo: attachmentBar.topAnchor, constant: -8),

            attachmentBar.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            attachmentBar.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            attachmentBar.bottomAnchor.constraint(equalTo: inputRow.topAnchor, constant: -8),
            attachmentBar.heightAnchor.constraint(equalToConstant: 28),

            attachmentLabel.leadingAnchor.constraint(equalTo: attachmentBar.leadingAnchor, constant: 12),
            attachmentLabel.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
            attachmentLabel.trailingAnchor.constraint(equalTo: clearAttachBtn.leadingAnchor, constant: -8),

            clearAttachBtn.trailingAnchor.constraint(equalTo: attachmentBar.trailingAnchor, constant: -8),
            clearAttachBtn.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
            clearAttachBtn.widthAnchor.constraint(equalToConstant: 24),

            inputRow.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            inputRow.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            inputRow.bottomAnchor.constraint(equalTo: chatContainer.bottomAnchor),
            inputRow.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    private func setupDataHubTab() {
        let btnCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)

        let addImgBtn = makeActionButton(title: "Nạp ảnh", icon: "photo.on.rectangle", cfg: btnCfg)
        addImgBtn.addTarget(self, action: #selector(saveImageToHubTapped), for: .touchUpInside)

        let addFileBtn = makeActionButton(title: "Nạp tệp", icon: "doc.badge.plus", cfg: btnCfg)
        addFileBtn.addTarget(self, action: #selector(saveFileToHubTapped), for: .touchUpInside)

        let addNoteBtn = makeActionButton(title: "Ghi chú", icon: "plus", cfg: btnCfg)
        addNoteBtn.addTarget(self, action: #selector(addPersonalNoteTapped), for: .touchUpInside)

        let actionRow = UIStackView(arrangedSubviews: [addImgBtn, addFileBtn, addNoteBtn])
        actionRow.axis = .horizontal
        actionRow.spacing = 8
        actionRow.distribution = .fillEqually
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        dataTableView.backgroundColor = bgSurface
        dataTableView.layer.cornerRadius = 16
        dataTableView.layer.cornerCurve = .continuous
        dataTableView.layer.borderWidth = 1.0
        dataTableView.layer.borderColor = hairline.cgColor
        dataTableView.separatorColor = hairline
        dataTableView.dataSource = self
        dataTableView.delegate = self
        dataTableView.translatesAutoresizingMaskIntoConstraints = false

        dataEmptyLabel.text = "Bộ não dữ liệu cá nhân đang trống.\nNạp ảnh, tệp TXT, PDF hoặc ghi chú để SiriPlus ghi nhớ và sử dụng làm kiến thức riêng mỗi khi bạn hỏi."
        dataEmptyLabel.numberOfLines = 0
        dataEmptyLabel.textAlignment = .center
        dataEmptyLabel.font = .systemFont(ofSize: 13)
        dataEmptyLabel.textColor = textSecondary
        dataEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        dataHubContainer.addSubview(actionRow)
        dataHubContainer.addSubview(dataTableView)
        dataHubContainer.addSubview(dataEmptyLabel)

        NSLayoutConstraint.activate([
            actionRow.topAnchor.constraint(equalTo: dataHubContainer.topAnchor),
            actionRow.leadingAnchor.constraint(equalTo: dataHubContainer.leadingAnchor),
            actionRow.trailingAnchor.constraint(equalTo: dataHubContainer.trailingAnchor),
            actionRow.heightAnchor.constraint(equalToConstant: 36),

            dataTableView.topAnchor.constraint(equalTo: actionRow.bottomAnchor, constant: 12),
            dataTableView.leadingAnchor.constraint(equalTo: dataHubContainer.leadingAnchor),
            dataTableView.trailingAnchor.constraint(equalTo: dataHubContainer.trailingAnchor),
            dataTableView.bottomAnchor.constraint(equalTo: dataHubContainer.bottomAnchor),

            dataEmptyLabel.centerYAnchor.constraint(equalTo: dataTableView.centerYAnchor),
            dataEmptyLabel.leadingAnchor.constraint(equalTo: dataTableView.leadingAnchor, constant: 24),
            dataEmptyLabel.trailingAnchor.constraint(equalTo: dataTableView.trailingAnchor, constant: -24)
        ])
    }

    private func makeActionButton(title: String, icon: String, cfg: UIImage.SymbolConfiguration) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
        btn.setTitle(" " + title, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        btn.tintColor = textSecondary
        btn.setTitleColor(textPrimary, for: .normal)
        btn.backgroundColor = bgControl
        btn.layer.cornerRadius = 10
        btn.layer.cornerCurve = .continuous
        btn.layer.borderWidth = 1.0
        btn.layer.borderColor = hairline.cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        return btn
    }

    @objc private func tabChanged() {
        let showHub = (tabControl.selectedSegmentIndex == 1)
        chatContainer.isHidden = showHub
        dataHubContainer.isHidden = !showHub
        if showHub {
            view.endEditing(true)
            refreshDataHubTable()
        }
    }

    private func refreshDataHubTable() {
        PersonalDataStore.shared.reload()
        savedDocuments = PersonalDataStore.shared.documentsSnapshot
        savedNotes = PersonalDataStore.shared.notesSnapshot
        dataTableView.reloadData()
        let isEmpty = savedDocuments.isEmpty && savedNotes.isEmpty
        dataEmptyLabel.isHidden = !isEmpty
        statusLabel.text = idleStatusText()
    }

    // MARK: - Personal Data Hub TableView

    func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 {
            return savedDocuments.isEmpty ? nil : "Ảnh và tệp đã nạp (\(savedDocuments.count))"
        }
        return savedNotes.isEmpty ? nil : "Ghi chú cá nhân (\(savedNotes.count))"
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let header = view as? UITableViewHeaderFooterView {
            header.contentView.backgroundColor = bgSheet
            header.textLabel?.textColor = textSecondary
            header.textLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return section == 0 ? savedDocuments.count : savedNotes.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "DataCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "DataCell")
        cell.backgroundColor = .clear
        cell.textLabel?.textColor = textPrimary
        cell.textLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        cell.detailTextLabel?.textColor = textSecondary
        cell.detailTextLabel?.font = .systemFont(ofSize: 12)
        cell.detailTextLabel?.numberOfLines = 2
        cell.selectionStyle = .none

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if indexPath.section == 0 {
            let item = savedDocuments[indexPath.row]
            let iconName = (item.kind == "image") ? "photo" : "doc.text"
            cell.imageView?.image = UIImage(systemName: iconName, withConfiguration: iconCfg)
            cell.imageView?.tintColor = textSecondary
            cell.textLabel?.text = item.title
            cell.detailTextLabel?.text = item.summary
        } else {
            let note = savedNotes[indexPath.row]
            cell.imageView?.image = UIImage(systemName: "bookmark", withConfiguration: iconCfg)
            cell.imageView?.tintColor = textSecondary
            cell.textLabel?.text = note.note
            cell.detailTextLabel?.text = note.createdAt
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.section == 0 {
            guard indexPath.row < savedDocuments.count else { return }
            let item = savedDocuments[indexPath.row]
            presentDocumentActions(for: item)
        } else {
            guard indexPath.row < savedNotes.count else { return }
            let note = savedNotes[indexPath.row]
            let alert = UIAlertController(title: "Ghi chú cá nhân", message: note.note, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Đọc to", style: .default) { _ in
                VietnameseSpeaker.shared.speak(note.note)
            })
            alert.addAction(UIAlertAction(title: "Xóa ghi chú", style: .destructive) { _ in
                PersonalDataStore.shared.removeNote(id: note.id)
                self.refreshDataHubTable()
            })
            alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
            present(alert, animated: true)
        }
    }

    private func presentDocumentActions(for item: SavedDocumentItem) {
        let preview = String(item.extractedContent.prefix(480))
        let alert = UIAlertController(title: item.title, message: preview, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Phân tích và đọc nghe", style: .default) { _ in
            self.tabControl.selectedSegmentIndex = 0
            self.tabChanged()
            self.runPromptFromUI("Hãy phân tích và tóm tắt rõ ràng các nội dung quan trọng trong tài liệu '\(item.title)' bằng tiếng Việt.")
        })
        alert.addAction(UIAlertAction(title: "Đọc nguyên văn", style: .default) { _ in
            self.tabControl.selectedSegmentIndex = 0
            self.tabChanged()
            self.lastReplyText = item.extractedContent
            self.appendLog(sender: "SiriPlus", text: item.extractedContent, isUser: false)
            VietnameseSpeaker.shared.speak(item.extractedContent)
        })
        alert.addAction(UIAlertAction(title: "Xóa mục này", style: .destructive) { _ in
            PersonalDataStore.shared.removeDocument(id: item.id)
            self.refreshDataHubTable()
        })
        alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Save Directly to Personal Data Hub

    @objc private func saveImageToHubTapped() {
        pickerSavesToHub = true
        presentPhotoSourceSheet(title: "Nạp ảnh vào kho dữ liệu")
    }

    @objc private func saveFileToHubTapped() {
        pickerSavesToHub = true
        presentFilePicker()
    }

    @objc private func addPersonalNoteTapped() {
        let alert = UIAlertController(title: "Thêm ghi chú cá nhân", message: "Ví dụ: Mình tên Huy, học lớp 11A5", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Nhập thông tin muốn AI ghi nhớ"
        }
        alert.addAction(UIAlertAction(title: "Lưu", style: .default) { _ in
            if let text = alert.textFields?.first?.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = PersonalDataStore.shared.addNote(text)
                self.refreshDataHubTable()
            }
        })
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        present(alert, animated: true)
    }

    private func promptTitleAndIngestImage(_ jpeg: Data, defaultTitle: String) {
        let alert = UIAlertController(
            title: "Đặt tên cho ảnh",
            message: "Đặt tên ngắn gọn như Thời khóa biểu để dễ tra cứu.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.text = defaultTitle
            tf.placeholder = "Thời khóa biểu"
        }
        alert.addAction(UIAlertAction(title: "Phân tích và nạp", style: .default) { _ in
            let title = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = title.isEmpty ? defaultTitle : title
            self.setBusy(true, status: "Đang trích xuất \(finalTitle)")
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = SiriPlusEngine.ingestImageToPersonalData(title: finalTitle, imageData: jpeg)
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    self.refreshDataHubTable()
                    self.appendLog(sender: "SiriPlus", text: outcome.message, isUser: false)
                    if let saved = outcome.item {
                        self.presentDocumentActions(for: saved)
                    } else if PreferenceManager.shared.preferences.vietnameseVoice {
                        VietnameseSpeaker.shared.speak(outcome.message)
                    }
                }
            }
        })
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Keyboard Handling

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let safeBottom = view.safeAreaInsets.bottom
        panelBottomConstraint?.constant = -(frame.height - safeBottom + 8)
        UIView.animate(withDuration: 0.24) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        panelBottomConstraint?.constant = -12
        UIView.animate(withDuration: 0.24) {
            self.view.layoutIfNeeded()
        }
    }

    // MARK: - Present / Dismiss Sheet

    func showPanel(initialTab: Int = 0) {
        hideOrbStatusPill(after: 0)
        tabControl.selectedSegmentIndex = (initialTab == 1) ? 1 : 0
        tabChanged()
        statusLabel.text = idleStatusText()
        ownerWindow?.isPanelPresented = true
        ownerWindow?.makeKeyAndVisible()
        orbContainer.isHidden = true
        backdropView.isHidden = false
        panelContainer.isHidden = false
        panelContainer.alpha = 0
        panelContainer.transform = CGAffineTransform(translationX: 0, y: 18)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.panelContainer.alpha = 1
            self.panelContainer.transform = .identity
        }
        refreshDataHubTable()
    }

    @objc func hidePanel() {
        view.endEditing(true)
        ownerWindow?.isPanelPresented = false
        ownerWindow?.resignKey()
        if !isOrbHandsFreeSession && (isRecording || audioRecorder != nil) {
            cancelRecording()
        }
        UIView.animate(withDuration: 0.16, animations: {
            self.panelContainer.alpha = 0
            self.panelContainer.transform = CGAffineTransform(translationX: 0, y: 18)
        }) { _ in
            self.backdropView.isHidden = true
            self.panelContainer.isHidden = true
            let prefs = PreferenceManager.shared.preferences
            self.setOrbVisible(prefs.tweakEnabled && prefs.showFloatingButton)
        }
    }

    // MARK: - Chat Submission, Photo & File Pickers

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        sendTextTapped()
        return true
    }

    @objc private func sendTextTapped() {
        let text = (inputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || attachedImageData != nil || attachedFile != nil else { return }
        inputField.text = ""
        view.endEditing(true)
        runPromptFromUI(text)
    }

    private func runPromptFromUI(_ text: String) {
        guard !isBusy else { return }
        VietnameseSpeaker.shared.stop()

        let img = attachedImageData
        let imgName = attachedImageName
        let file = attachedFile
        clearAttachments()

        var displayPrompt = text
        if let imgName = imgName { displayPrompt = "[Ảnh: \(imgName)] " + displayPrompt }
        if let file = file { displayPrompt = "[Tệp: \(file.name)] " + displayPrompt }

        appendLog(sender: "Bạn", text: displayPrompt.trimmingCharacters(in: .whitespaces), isUser: true)
        setBusy(true, status: "Đang xử lý")

        DispatchQueue.global(qos: .userInitiated).async {
            let reply = SiriPlusEngine.runTextPrompt(text, imageData: img, fileAttachment: file)
            DispatchQueue.main.async {
                self.finishAIResponse(reply)
            }
        }
    }

    @objc private func attachPhotoTapped() {
        pickerSavesToHub = false
        presentPhotoSourceSheet(title: "Đính kèm ảnh")
    }

    @objc private func attachFileTapped() {
        pickerSavesToHub = false
        presentFilePicker()
    }

    private func presentPhotoSourceSheet(title: String) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Chọn từ Thư viện ảnh", style: .default) { _ in
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            self.present(picker, animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Lấy ảnh mới nhất", style: .default) { _ in
            self.setBusy(true, status: "Đang lấy ảnh mới nhất")
            DispatchQueue.global(qos: .userInitiated).async {
                let latest = SiriPlusFunctions.latestPhotoJPEGData()
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    guard let latest = latest else {
                        self.appendLog(sender: "SiriPlus", text: "Không tìm thấy ảnh mới nhất trong thư viện.", isUser: false)
                        return
                    }
                    if self.pickerSavesToHub {
                        self.promptTitleAndIngestImage(latest.data, defaultTitle: "Thời khóa biểu")
                    } else {
                        self.attachedImageData = latest.data
                        self.attachedImageName = latest.filename
                        self.updateAttachmentBanner()
                    }
                }
            }
        })
        sheet.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = panelContainer
            pop.sourceRect = CGRect(x: panelContainer.bounds.midX, y: panelContainer.bounds.maxY - 40, width: 1, height: 1)
        }
        present(sheet, animated: true)
    }

    private func presentFilePicker() {
        let types: [UTType] = [.pdf, .plainText, .text, .json, .commaSeparatedText, .data, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else { return }

        setBusy(true, status: "Đang xử lý ảnh")
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let image = object as? UIImage,
                      let jpeg = SiriPlusFunctions.prepareImageJPEG(image) else {
                    DispatchQueue.main.async {
                        self.setBusy(false, status: "Không đọc được ảnh đã chọn")
                    }
                    return
                }
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    if self.pickerSavesToHub {
                        self.promptTitleAndIngestImage(jpeg, defaultTitle: "Thời khóa biểu")
                    } else {
                        self.attachedImageData = jpeg
                        self.attachedImageName = "Ảnh (\(jpeg.count / 1024) KB)"
                        self.updateAttachmentBanner()
                    }
                }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let fname = url.lastPathComponent
        setBusy(true, status: "Đang đọc \(fname)")
        DispatchQueue.global(qos: .userInitiated).async {
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "heic", "webp"].contains(ext),
               let img = UIImage(contentsOfFile: url.path),
               let jpeg = SiriPlusFunctions.prepareImageJPEG(img) {
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    if self.pickerSavesToHub {
                        self.promptTitleAndIngestImage(jpeg, defaultTitle: url.deletingPathExtension().lastPathComponent)
                    } else {
                        self.attachedImageData = jpeg
                        self.attachedImageName = fname
                        self.updateAttachmentBanner()
                    }
                }
                return
            }

            let text = SiriPlusFunctions.readFileContent(at: url)
            DispatchQueue.main.async {
                self.setBusy(false, status: self.idleStatusText())
                if self.pickerSavesToHub {
                    let outcome = SiriPlusEngine.ingestFileToPersonalData(title: fname, content: text)
                    self.refreshDataHubTable()
                    self.appendLog(sender: "SiriPlus", text: outcome.message, isUser: false)
                    self.presentDocumentActions(for: outcome.item)
                } else {
                    self.attachedFile = (fname, text)
                    self.updateAttachmentBanner()
                }
            }
        }
    }

    @objc private func clearAttachments() {
        attachedImageData = nil
        attachedImageName = nil
        attachedFile = nil
        updateAttachmentBanner()
    }

    private func updateAttachmentBanner() {
        var tags: [String] = []
        if let imgName = attachedImageName { tags.append("Ảnh: \(imgName)") }
        if let file = attachedFile { tags.append("Tệp: \(file.name)") }
        if tags.isEmpty {
            attachmentBar.isHidden = true
            attachmentLabel.text = ""
        } else {
            attachmentLabel.text = "Đính kèm: " + tags.joined(separator: " · ")
            attachmentBar.isHidden = false
        }
    }

    // MARK: - Wideband 16kHz PCM WAV Voice Recording (Sheet Mic, Hold-to-Speak Orb, & Hey Siri Auto-VAD)

    @objc private func micTapped() {
        if isRecording {
            stopAndSendRecording()
        } else {
            isOrbHandsFreeSession = false
            autoStopOnSilence = false
            voiceSourceLabel = ""
            startRecording(handsFreeOrb: false)
        }
    }

    private func startRecording(handsFreeOrb: Bool, retryAttempt: Int = 0) {
        guard !isBusy else { return }
        VietnameseSpeaker.shared.stop()
        view.endEditing(true)

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("siriplus_voice.wav")
        try? FileManager.default.removeItem(at: tempURL)

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            // Required so CoreHaptics continues working cleanly while microphone is recording!
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true, options: [])

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false
            ]
            let recorder = try AVAudioRecorder(url: tempURL, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                if handsFreeOrb && retryAttempt < 2 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.startRecording(handsFreeOrb: handsFreeOrb, retryAttempt: retryAttempt + 1)
                    }
                    return
                }
                statusLabel.text = "Không thể khởi động micro"
                if handsFreeOrb {
                    triggerOrbErrorFeedback(pillMessage: "Không mở được micro")
                }
                return
            }

            if !handsFreeOrb {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }

            self.audioRecorder = recorder
            self.recordingURL = tempURL
            self.isRecording = true
            self.recordingStartTime = Date()
            self.heardSpeechInSession = false
            self.silenceStartTime = nil

            self.micButton.backgroundColor = recordRed
            self.micButton.tintColor = .white
            self.micButton.setImage(UIImage(systemName: "stop.fill"), for: .normal)
            self.floatingOrb.setState(.listening)
            self.headerOrb.setState(.listening)
            self.statusLabel.text = "Đang nghe 0:00 · Chạm để gửi"

            self.recordingMeterTimer?.invalidate()
            let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, self.isRecording, let rec = self.audioRecorder else { return }
                rec.updateMeters()
                let db = rec.averagePower(forChannel: 0)
                let linear = max(0.0, min(1.0, (db + 50.0) / 45.0))
                self.floatingOrb.updateAudioLevel(linear)
                self.headerOrb.updateAudioLevel(linear)
                self.waveformView.update(level: linear, active: true, color: self.listenAmber)

                let now = Date()
                let elapsedSec = now.timeIntervalSince(self.recordingStartTime ?? now)
                let elapsedInt = Int(elapsedSec)
                let timeStr = String(format: "%d:%02d", elapsedInt / 60, elapsedInt % 60)
                self.statusLabel.text = "Đang nghe \(timeStr) · Chạm để gửi"

                if self.isOrbHandsFreeSession && self.ownerWindow?.isPanelPresented == false {
                    let pillMsg = self.voiceSourceLabel.isEmpty
                        ? "Đang nghe \(timeStr) · Chạm nút để gửi"
                        : "\(self.voiceSourceLabel) \(timeStr) · Chạm để gửi"
                    self.orbStatusLabel.text = pillMsg
                    self.repositionOrbStatusPill()
                }

                // Smart Auto-Stop Silence VAD for hands-free "Hey Siri" invocations
                if self.autoStopOnSilence && elapsedSec > 0.45 {
                    if db > -36.0 {
                        self.heardSpeechInSession = true
                        self.silenceStartTime = nil
                    } else if self.heardSpeechInSession && db < -42.0 {
                        if let sStart = self.silenceStartTime {
                            if now.timeIntervalSince(sStart) >= 1.4 {
                                self.stopAndSendRecording()
                                return
                            }
                        } else {
                            self.silenceStartTime = now
                        }
                    } else if !self.heardSpeechInSession && elapsedSec >= 7.0 {
                        self.cancelRecording()
                        self.triggerOrbErrorFeedback(pillMessage: "Chưa nghe thấy giọng nói")
                        return
                    }
                }

                if elapsedInt >= 45 {
                    self.stopAndSendRecording()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.recordingMeterTimer = timer
        } catch {
            if handsFreeOrb && retryAttempt < 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.startRecording(handsFreeOrb: handsFreeOrb, retryAttempt: retryAttempt + 1)
                }
                return
            }
            statusLabel.text = "Lỗi micro: \(error.localizedDescription)"
            if handsFreeOrb {
                triggerOrbErrorFeedback(pillMessage: "Lỗi micro")
            }
        }
    }

    private func cancelRecording() {
        recordingMeterTimer?.invalidate()
        recordingMeterTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        micButton.backgroundColor = bgControl
        micButton.tintColor = textPrimary
        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        floatingOrb.setState(.idle)
        headerOrb.setState(.idle)
        waveformView.update(level: 0.0, active: false, color: textPrimary)
        UIView.animate(withDuration: 0.18) {
            self.orbContainer.transform = .identity
        }
    }

    private func stopAndSendRecording() {
        guard isRecording else { return }
        isRecording = false
        micButton.isEnabled = false
        statusLabel.text = "Đang xử lý âm thanh"
        let wasHandsFree = isOrbHandsFreeSession

        if wasHandsFree && ownerWindow?.isPanelPresented == false {
            showOrbStatusPill(text: "Đang xử lý câu hỏi", dotColor: accentIce, autoHideAfter: nil)
        }

        let fileURL = recordingURL
        recordingURL = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self = self else { return }
            self.cancelRecording()
            self.micButton.isEnabled = true

            defer {
                if let url = fileURL {
                    try? FileManager.default.removeItem(at: url)
                }
            }

            guard let url = fileURL,
                  let rawAudioData = try? Data(contentsOf: url),
                  rawAudioData.count > 4000 else {
                self.statusLabel.text = "Đoạn ghi âm quá ngắn"
                if wasHandsFree && self.ownerWindow?.isPanelPresented == false {
                    self.triggerOrbErrorFeedback(pillMessage: "Đoạn nói quá ngắn, thử lại")
                }
                return
            }

            guard let cleanAudioData = SiriPlusFunctions.enhanceSpeechWAV(rawAudioData) else {
                self.statusLabel.text = "Chưa nghe rõ giọng nói"
                if wasHandsFree && self.ownerWindow?.isPanelPresented == false {
                    self.triggerOrbErrorFeedback(pillMessage: "Chưa nghe rõ giọng nói")
                }
                return
            }

            let img = self.attachedImageData
            let file = self.attachedFile
            self.clearAttachments()

            self.setBusy(true, status: "Đang nhận diện Tiếng Việt")
            if wasHandsFree && self.ownerWindow?.isPanelPresented == false {
                self.showOrbStatusPill(text: "Đang hiểu câu hỏi", dotColor: self.accentIce, autoHideAfter: nil)
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = SiriPlusEngine.runVietnameseVoice(audioData: cleanAudioData, imageData: img, fileAttachment: file)
                DispatchQueue.main.async {
                    if let transcript = outcome.transcript {
                        self.appendLog(sender: "Bạn", text: transcript, isUser: true)
                    } else {
                        self.appendLog(sender: "Bạn", text: "[Lệnh thoại Tiếng Việt]", isUser: true)
                    }
                    self.finishAIResponse(outcome.reply)
                }
            }
        }
    }

    // MARK: - Helpers

    private func finishAIResponse(_ reply: String) {
        self.lastReplyText = reply
        self.appendLog(sender: "SiriPlus", text: reply, isUser: false)
        let wantsVoice = PreferenceManager.shared.preferences.vietnameseVoice || isOrbHandsFreeSession
        self.setBusy(false, status: self.idleStatusText(), keepExpanded: wantsVoice)

        if wantsVoice {
            VietnameseSpeaker.shared.speak(reply)
        } else if isOrbHandsFreeSession && ownerWindow?.isPanelPresented == false {
            let shortPreview = String(reply.prefix(54))
            showOrbStatusPill(text: shortPreview, dotColor: accentIce, autoHideAfter: 4.5)
            isOrbHandsFreeSession = false
        }
    }

    @objc private func replayOrStopSpeech() {
        if VietnameseSpeaker.shared.isCurrentlySpeaking {
            VietnameseSpeaker.shared.stop()
        } else if !lastReplyText.isEmpty && PreferenceManager.shared.preferences.vietnameseVoice {
            VietnameseSpeaker.shared.speak(lastReplyText)
        }
    }

    @objc private func resetConversation() {
        ChatGPTAPI.shared.resetChat()
        GeminiAPI.shared.resetChat()
        ManagedAPI.shared.resetChat()
        PersonalDataStore.shared.clearHistory()
        VietnameseSpeaker.shared.stop()
        transcriptLog.setAttributedString(NSAttributedString(string: ""))
        chatTextView.attributedText = transcriptLog
        appendLog(sender: "SiriPlus", text: "Đã làm mới lịch sử trò chuyện. Dữ liệu trong Kho dữ liệu cá nhân vẫn được giữ nguyên.", isUser: false)
    }

    private func setBusy(_ busy: Bool, status: String, keepExpanded: Bool = false) {
        isBusy = busy
        statusLabel.text = status
        sendButton.isEnabled = !busy
        micButton.isEnabled = !busy
        if busy {
            floatingOrb.setState(.thinking)
            headerOrb.setState(.thinking)
            if ownerWindow?.isPanelPresented == false {
                OrbHapticsManager.shared.startThinkingPulse()
            }
        } else {
            OrbHapticsManager.shared.stopThinkingPulse()
            if !keepExpanded && !isRecording && !VietnameseSpeaker.shared.isCurrentlySpeaking {
                floatingOrb.setState(.idle)
                headerOrb.setState(.idle)
                setOrbExpanded(false, withHaptic: isOrbExpanded)
            }
        }
    }

    private func loadPersistedConversationPreview() {
        let saved = PersonalDataStore.shared.historySnapshot.suffix(6)
        if saved.isEmpty {
            appendLog(
                sender: "SiriPlus",
                text: "Sẵn sàng hỗ trợ. Nhấn giữ nút nổi để nói câu hỏi trực tiếp, hoặc chuyển sang Kho dữ liệu để nạp ảnh và tệp TXT, PDF.",
                isUser: false
            )
        } else {
            for turn in saved {
                appendLog(sender: turn.role == "user" ? "Bạn" : "SiriPlus", text: turn.text, isUser: turn.role == "user")
            }
        }
    }

    private func appendLog(sender: String, text: String, isUser: Bool) {
        if transcriptLog.length > 0 {
            transcriptLog.append(NSAttributedString(string: "\n\n"))
        }
        let senderPara = NSMutableParagraphStyle()
        senderPara.paragraphSpacing = 3
        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = 3

        let senderAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: isUser ? textMuted : accentIce,
            .paragraphStyle: senderPara
        ]
        let bodyAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: isUser ? textSecondary : textPrimary,
            .paragraphStyle: bodyPara
        ]
        transcriptLog.append(NSAttributedString(string: "\(sender)\n", attributes: senderAttr))
        transcriptLog.append(NSAttributedString(string: text, attributes: bodyAttr))
        chatTextView.attributedText = transcriptLog

        let bottom = NSRange(location: max(0, transcriptLog.length - 1), length: 1)
        chatTextView.scrollRangeToVisible(bottom)
    }
}
