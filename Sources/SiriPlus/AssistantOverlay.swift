import Foundation
import UIKit
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Pass-through Floating Window inside SpringBoard

private final class SiriPlusPassThroughWindow: UIWindow {
    weak var floatingOrb: UIView?
    var isPanelPresented: Bool = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if isPanelPresented {
            return hit
        }
        if let orb = floatingOrb, hit === orb || hit.isDescendant(of: orb) {
            return hit
        }
        return nil
    }
}

// MARK: - Precision Stark HUD Corner Reticle Overlay (Single Signature Detail)

private final class HUDFrameOverlayView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let accent = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 0.55)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.square)

        let inset: CGFloat = 1.0
        let len: CGFloat = 14.0
        let minX = rect.minX + inset
        let maxX = rect.maxX - inset
        let minY = rect.minY + inset
        let maxY = rect.maxY - inset

        // 4 subtle Stark HUD corner brackets
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: minX, y: minY + len), CGPoint(x: minX, y: minY), CGPoint(x: minX + len, y: minY)),
            (CGPoint(x: maxX - len, y: minY), CGPoint(x: maxX, y: minY), CGPoint(x: maxX, y: minY + len)),
            (CGPoint(x: minX, y: maxY - len), CGPoint(x: minX, y: maxY), CGPoint(x: minX + len, y: maxY)),
            (CGPoint(x: maxX - len, y: maxY), CGPoint(x: maxX, y: maxY), CGPoint(x: maxX, y: maxY - len))
        ]
        for (a, b, c) in corners {
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.addLine(to: c)
        }
        ctx.strokePath()
    }
}

// MARK: - Live Audio Telemetry Bar (12 precision bars reacting to voice/mic RMS)

private final class HUDWaveformView: UIView {
    private var barLayers: [CALayer] = []
    private let barCount = 12
    private var currentColor = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 1.0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for _ in 0..<barCount {
            let l = CALayer()
            l.backgroundColor = currentColor.withAlphaComponent(0.30).cgColor
            l.cornerRadius = 1.5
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

        let barWidth: CGFloat = 3.0
        let spacing = (w - CGFloat(barCount) * barWidth) / CGFloat(max(1, barCount - 1))
        let mid = CGFloat(barCount - 1) / 2.0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<barCount {
            let dist = abs(CGFloat(i) - mid) / max(1.0, mid)
            let envelope = 1.0 - dist * 0.55
            let jitter: CGFloat = active ? CGFloat.random(in: 0.72...1.08) : 1.0
            let norm = active ? min(1.0, max(0.14, CGFloat(level) * envelope * jitter + 0.12)) : 0.12
            let barH = max(2.5, h * norm)
            let x = CGFloat(i) * (barWidth + spacing)
            let y = (h - barH) * 0.5
            barLayers[i].frame = CGRect(x: x, y: y, width: barWidth, height: barH)
            barLayers[i].backgroundColor = color.withAlphaComponent(active ? 0.92 : 0.22).cgColor
        }
        CATransaction.commit()
    }
}

// MARK: - Overlay Manager

final class SiriPlusOverlayManager {
    static let shared = SiriPlusOverlayManager()

    private var overlayWindow: SiriPlusPassThroughWindow?
    private var rootVC: JarvisHUDHostController?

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

            let hostVC = JarvisHUDHostController()
            hostVC.ownerWindow = window
            window.rootViewController = hostVC
            window.isHidden = false

            self.overlayWindow = window
            self.rootVC = hostVC
            self.refreshVisibility()
            NSLog("[SiriPlus] J.A.R.V.I.S. Mark XLII HUD overlay installed")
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

    func openAssistantPanel() {
        DispatchQueue.main.async {
            if self.overlayWindow == nil {
                self.installIfNeeded()
            }
            self.rootVC?.showPanel()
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

// MARK: - J.A.R.V.I.S. Iron Man HUD Host Controller (Mark VI Orb + Chat + Brain Vault)

private final class JarvisHUDHostController: UIViewController, UITextFieldDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UITableViewDataSource, UITableViewDelegate {
    weak var ownerWindow: SiriPlusPassThroughWindow?

    // Palette — Titanium Graphite Ramp + Arc Cyan Accent (Unslop + Impeccable)
    private let bgChassis = UIColor(red: 0.031, green: 0.051, blue: 0.078, alpha: 0.95)   // #080D14
    private let bgRecessed = UIColor(red: 0.055, green: 0.086, blue: 0.133, alpha: 0.96)  // #0E1622
    private let hairlineBorder = UIColor(red: 0.118, green: 0.196, blue: 0.275, alpha: 0.9) // #1E3246
    private let textPrimary = UIColor(red: 0.945, green: 0.969, blue: 0.988, alpha: 1.0)  // #F1F7FC
    private let textSecondary = UIColor(red: 0.541, green: 0.651, blue: 0.757, alpha: 1.0) // #8AA6C1
    private let arcCyan = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 1.0)          // #00E5FF
    private let recordRed = UIColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1.0)    // #EF4444
    private let listenAmber = UIColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)  // #F59E0B

    // Floating Mark VI Arc Reactor Orb
    private let orbContainer = UIView()
    private let floatingReactor = ArcReactorView()

    // HUD Panel
    private let backdropView = UIView()
    private let hudContainer = UIView()
    private let hudBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
    private let hudReticles = HUDFrameOverlayView()

    // Header
    private let headerReactor = ArcReactorView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let waveformView = HUDWaveformView()
    private let speakToggleButton = UIButton(type: .system)

    // 2-Tab Instrument Switcher
    private let tabControl = UISegmentedControl(items: ["Hội thoại", "Trí não"])

    // Tab 0: Chat View
    private let chatContainer = UIView()
    private let chatTextView = UITextView()
    private let attachmentBar = UIView()
    private let attachmentLabel = UILabel()
    private let inputField = UITextField()
    private let micButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)

    // Tab 1: Jarvis Brain Vault View
    private let brainContainer = UIView()
    private let brainTableView = UITableView(frame: .zero, style: .plain)
    private let brainEmptyLabel = UILabel()

    private var hudBottomConstraint: NSLayoutConstraint?

    // Picker intent mode (attach to current message vs save permanently to Brain)
    private var pickerSavesToBrain = false

    // Audio recording state (lossless 16kHz 16-bit mono WAV)
    private var audioRecorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var isRecording = false
    private var isBusy = false
    private var recordingMeterTimer: Timer?
    private var recordingStartTime: Date?

    private var attachedImageData: Data?
    private var attachedImageName: String?
    private var attachedFile: (name: String, content: String)?
    private var lastReplyText: String = ""
    private let transcriptLog = NSMutableAttributedString()
    private var brainItems: [JarvisBrainItem] = []
    private var brainMemories: [JarvisMemoryFact] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupFloatingArcOrb()
        setupIronManHUD()
        setupKeyboardObservers()
        bindSpeakerTelemetry()
        loadPersistedConversationPreview()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setOrbVisible(_ visible: Bool) {
        orbContainer.isHidden = !visible || (ownerWindow?.isPanelPresented == true)
    }

    private func bindSpeakerTelemetry() {
        VietnameseSpeaker.shared.onSpeakingStateChanged = { [weak self] speaking in
            guard let self = self else { return }
            if speaking {
                self.floatingReactor.setState(.speaking)
                self.headerReactor.setState(.speaking)
                self.speakToggleButton.setImage(UIImage(systemName: "speaker.slash.fill"), for: .normal)
                self.speakToggleButton.tintColor = self.arcCyan
                if !self.isRecording && !self.isBusy {
                    self.statusLabel.text = "Đang trả lời bằng giọng nói"
                }
            } else {
                if !self.isRecording && !self.isBusy {
                    self.floatingReactor.setState(.idle)
                    self.headerReactor.setState(.idle)
                    self.waveformView.update(level: 0.0, active: false, color: self.arcCyan)
                    self.statusLabel.text = self.idleStatusText()
                }
                self.speakToggleButton.setImage(UIImage(systemName: "speaker.wave.2"), for: .normal)
                self.speakToggleButton.tintColor = self.textSecondary
            }
        }

        VietnameseSpeaker.shared.onAudioLevelChanged = { [weak self] level in
            guard let self = self else { return }
            guard !self.isRecording else { return }
            self.floatingReactor.updateAudioLevel(level)
            self.headerReactor.updateAudioLevel(level)
            self.waveformView.update(level: level, active: level > 0.02, color: self.arcCyan)
        }
    }

    private func idleStatusText() -> String {
        let model = PreferenceManager.shared.preferences.getModel()
        let count = JarvisBrain.shared.itemsSnapshot.count + JarvisBrain.shared.memoriesSnapshot.count
        return "\(model) • \(count) mục trí nhớ"
    }

    // MARK: - Floating Mark VI Arc Reactor Orb

    private func setupFloatingArcOrb() {
        let size: CGFloat = 62
        orbContainer.frame = CGRect(x: UIScreen.main.bounds.width - size - 12, y: 180, width: size, height: size)
        orbContainer.backgroundColor = .clear
        orbContainer.clipsToBounds = false

        floatingReactor.frame = orbContainer.bounds
        floatingReactor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        orbContainer.addSubview(floatingReactor)

        let tap = UITapGestureRecognizer(target: self, action: #selector(orbTapped))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleOrbPan(_:)))
        orbContainer.addGestureRecognizer(tap)
        orbContainer.addGestureRecognizer(pan)

        view.addSubview(orbContainer)
        ownerWindow?.floatingOrb = orbContainer
    }

    @objc private func handleOrbPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        var center = orbContainer.center
        center.x += translation.x
        center.y += translation.y
        orbContainer.center = center
        gesture.setTranslation(.zero, in: view)

        if gesture.state == .ended || gesture.state == .cancelled {
            let bounds = view.bounds
            let half = orbContainer.bounds.width / 2
            let snapX: CGFloat = (center.x < bounds.midX) ? (half + 10) : (bounds.width - half - 10)
            let clampedY = min(max(center.y, 72), bounds.height - 96)
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
                self.orbContainer.center = CGPoint(x: snapX, y: clampedY)
            }
        }
    }

    @objc private func orbTapped() {
        showPanel()
    }

    // MARK: - Iron Man HUD Panel Layout (4px Grid, Quiet Titanium Chrome, Zero Emojis)

    private func setupIronManHUD() {
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isHidden = true
        let tapOut = UITapGestureRecognizer(target: self, action: #selector(hidePanel))
        backdropView.addGestureRecognizer(tapOut)
        view.addSubview(backdropView)

        hudContainer.backgroundColor = bgChassis
        hudContainer.layer.cornerRadius = 16
        hudContainer.layer.borderWidth = 1.0
        hudContainer.layer.borderColor = hairlineBorder.cgColor
        hudContainer.clipsToBounds = true
        hudContainer.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.isHidden = true
        view.addSubview(hudContainer)

        hudBlur.translatesAutoresizingMaskIntoConstraints = false
        hudBlur.alpha = 0.45
        hudContainer.addSubview(hudBlur)

        hudReticles.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(hudReticles)

        // Header Row (4px grid)
        headerReactor.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "J.A.R.V.I.S."
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = idleStatusText()
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        statusLabel.textColor = textSecondary
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        waveformView.translatesAutoresizingMaskIntoConstraints = false

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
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

        // Divider under header
        let divider = UIView()
        divider.backgroundColor = hairlineBorder
        divider.translatesAutoresizingMaskIntoConstraints = false

        // 2-Tab Instrument Switcher
        tabControl.selectedSegmentIndex = 0
        tabControl.backgroundColor = bgRecessed
        tabControl.selectedSegmentTintColor = UIColor(red: 0.11, green: 0.19, blue: 0.28, alpha: 1.0)
        tabControl.setTitleTextAttributes([.foregroundColor: textSecondary, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
        tabControl.setTitleTextAttributes([.foregroundColor: arcCyan, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
        tabControl.addTarget(self, action: #selector(tabChanged), for: .valueChanged)
        tabControl.translatesAutoresizingMaskIntoConstraints = false

        hudContainer.addSubview(headerReactor)
        hudContainer.addSubview(titleLabel)
        hudContainer.addSubview(statusLabel)
        hudContainer.addSubview(waveformView)
        hudContainer.addSubview(headerActions)
        hudContainer.addSubview(divider)
        hudContainer.addSubview(tabControl)

        // Tab 0: Chat Container
        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        hudContainer.addSubview(chatContainer)
        setupChatTab()

        // Tab 1: Brain Vault Container
        brainContainer.translatesAutoresizingMaskIntoConstraints = false
        brainContainer.isHidden = true
        hudContainer.addSubview(brainContainer)
        setupBrainTab()

        let bottomConstraint = hudContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        self.hudBottomConstraint = bottomConstraint

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            hudContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            hudContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            bottomConstraint,
            hudContainer.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.62),

            hudBlur.topAnchor.constraint(equalTo: hudContainer.topAnchor),
            hudBlur.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor),
            hudBlur.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor),
            hudBlur.bottomAnchor.constraint(equalTo: hudContainer.bottomAnchor),

            hudReticles.topAnchor.constraint(equalTo: hudContainer.topAnchor),
            hudReticles.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor),
            hudReticles.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor),
            hudReticles.bottomAnchor.constraint(equalTo: hudContainer.bottomAnchor),

            headerReactor.topAnchor.constraint(equalTo: hudContainer.topAnchor, constant: 10),
            headerReactor.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor, constant: 14),
            headerReactor.widthAnchor.constraint(equalToConstant: 36),
            headerReactor.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.topAnchor.constraint(equalTo: hudContainer.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: headerReactor.trailingAnchor, constant: 12),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: waveformView.leadingAnchor, constant: -8),

            waveformView.centerYAnchor.constraint(equalTo: headerReactor.centerYAnchor),
            waveformView.trailingAnchor.constraint(equalTo: headerActions.leadingAnchor, constant: -8),
            waveformView.widthAnchor.constraint(equalToConstant: 56),
            waveformView.heightAnchor.constraint(equalToConstant: 18),

            headerActions.centerYAnchor.constraint(equalTo: headerReactor.centerYAnchor),
            headerActions.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor, constant: -12),

            divider.topAnchor.constraint(equalTo: headerReactor.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            tabControl.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            tabControl.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor, constant: 16),
            tabControl.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor, constant: -16),
            tabControl.heightAnchor.constraint(equalToConstant: 32),

            chatContainer.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 12),
            chatContainer.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor, constant: 16),
            chatContainer.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor, constant: -16),
            chatContainer.bottomAnchor.constraint(equalTo: hudContainer.bottomAnchor, constant: -16),

            brainContainer.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 12),
            brainContainer.leadingAnchor.constraint(equalTo: hudContainer.leadingAnchor, constant: 16),
            brainContainer.trailingAnchor.constraint(equalTo: hudContainer.trailingAnchor, constant: -16),
            brainContainer.bottomAnchor.constraint(equalTo: hudContainer.bottomAnchor, constant: -16)
        ])
    }

    private func setupChatTab() {
        chatTextView.backgroundColor = bgRecessed
        chatTextView.layer.cornerRadius = 12
        chatTextView.layer.borderWidth = 1.0
        chatTextView.layer.borderColor = hairlineBorder.cgColor
        chatTextView.isEditable = false
        chatTextView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        chatTextView.indicatorStyle = .white
        chatTextView.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.backgroundColor = UIColor(red: 0.0, green: 0.898, blue: 1.0, alpha: 0.12)
        attachmentBar.layer.cornerRadius = 8
        attachmentBar.layer.borderWidth = 1.0
        attachmentBar.layer.borderColor = arcCyan.withAlphaComponent(0.35).cgColor
        attachmentBar.isHidden = true
        attachmentBar.translatesAutoresizingMaskIntoConstraints = false

        attachmentLabel.font = .systemFont(ofSize: 12, weight: .medium)
        attachmentLabel.textColor = arcCyan
        attachmentLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearAttachBtn = UIButton(type: .system)
        clearAttachBtn.setImage(UIImage(systemName: "xmark"), for: .normal)
        clearAttachBtn.tintColor = arcCyan
        clearAttachBtn.addTarget(self, action: #selector(clearAttachments), for: .touchUpInside)
        clearAttachBtn.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.addSubview(attachmentLabel)
        attachmentBar.addSubview(clearAttachBtn)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        let photoBtn = UIButton(type: .system)
        photoBtn.setImage(UIImage(systemName: "photo", withConfiguration: iconCfg), for: .normal)
        photoBtn.tintColor = textSecondary
        photoBtn.addTarget(self, action: #selector(attachPhotoTapped), for: .touchUpInside)

        let fileBtn = UIButton(type: .system)
        fileBtn.setImage(UIImage(systemName: "doc.text", withConfiguration: iconCfg), for: .normal)
        fileBtn.tintColor = textSecondary
        fileBtn.addTarget(self, action: #selector(attachFileTapped), for: .touchUpInside)

        inputField.backgroundColor = bgRecessed
        inputField.textColor = textPrimary
        inputField.tintColor = arcCyan
        inputField.layer.cornerRadius = 8
        inputField.layer.borderWidth = 1.0
        inputField.layer.borderColor = hairlineBorder.cgColor
        inputField.font = .systemFont(ofSize: 14, weight: .regular)
        inputField.attributedPlaceholder = NSAttributedString(
            string: "Nhập lệnh cho J.A.R.V.I.S.",
            attributes: [.foregroundColor: textSecondary.withAlphaComponent(0.75)]
        )
        let leftPad = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 36))
        inputField.leftView = leftPad
        inputField.leftViewMode = .always
        inputField.returnKeyType = .send
        inputField.delegate = self

        sendButton.setImage(UIImage(systemName: "paperplane.fill", withConfiguration: iconCfg), for: .normal)
        sendButton.tintColor = arcCyan
        sendButton.addTarget(self, action: #selector(sendTextTapped), for: .touchUpInside)

        micButton.setImage(UIImage(systemName: "mic.fill", withConfiguration: iconCfg), for: .normal)
        micButton.tintColor = bgChassis
        micButton.backgroundColor = arcCyan
        micButton.layer.cornerRadius = 18
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)

        for b in [photoBtn, fileBtn, sendButton] {
            b.widthAnchor.constraint(equalToConstant: 32).isActive = true
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        micButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        micButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        inputField.heightAnchor.constraint(equalToConstant: 36).isActive = true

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

            attachmentLabel.leadingAnchor.constraint(equalTo: attachmentBar.leadingAnchor, constant: 10),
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

    private func setupBrainTab() {
        let btnCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)

        let addImgBtn = makeHUDActionButton(title: "Lưu Ảnh / Thời khóa biểu", icon: "photo.on.rectangle", cfg: btnCfg)
        addImgBtn.addTarget(self, action: #selector(saveImageToBrainTapped), for: .touchUpInside)

        let addFileBtn = makeHUDActionButton(title: "Lưu Tệp PDF / TXT", icon: "doc.badge.plus", cfg: btnCfg)
        addFileBtn.addTarget(self, action: #selector(saveFileToBrainTapped), for: .touchUpInside)

        let addFactBtn = makeHUDActionButton(title: "Ghi nhớ", icon: "plus", cfg: btnCfg)
        addFactBtn.addTarget(self, action: #selector(addMemoryFactTapped), for: .touchUpInside)

        let actionRow = UIStackView(arrangedSubviews: [addImgBtn, addFileBtn, addFactBtn])
        actionRow.axis = .horizontal
        actionRow.spacing = 8
        actionRow.distribution = .fillProportionally
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        brainTableView.backgroundColor = bgRecessed
        brainTableView.layer.cornerRadius = 12
        brainTableView.layer.borderWidth = 1.0
        brainTableView.layer.borderColor = hairlineBorder.cgColor
        brainTableView.separatorColor = hairlineBorder
        brainTableView.dataSource = self
        brainTableView.delegate = self
        brainTableView.translatesAutoresizingMaskIntoConstraints = false

        brainEmptyLabel.text = "Chưa có dữ liệu trong Trí não.\nLưu ảnh thời khóa biểu, tệp PDF/TXT hoặc thông tin cá nhân để J.A.R.V.I.S. ghi nhớ lâu dài."
        brainEmptyLabel.numberOfLines = 0
        brainEmptyLabel.textAlignment = .center
        brainEmptyLabel.font = .systemFont(ofSize: 13)
        brainEmptyLabel.textColor = textSecondary
        brainEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        brainContainer.addSubview(actionRow)
        brainContainer.addSubview(brainTableView)
        brainContainer.addSubview(brainEmptyLabel)

        NSLayoutConstraint.activate([
            actionRow.topAnchor.constraint(equalTo: brainContainer.topAnchor),
            actionRow.leadingAnchor.constraint(equalTo: brainContainer.leadingAnchor),
            actionRow.trailingAnchor.constraint(equalTo: brainContainer.trailingAnchor),
            actionRow.heightAnchor.constraint(equalToConstant: 36),

            brainTableView.topAnchor.constraint(equalTo: actionRow.bottomAnchor, constant: 12),
            brainTableView.leadingAnchor.constraint(equalTo: brainContainer.leadingAnchor),
            brainTableView.trailingAnchor.constraint(equalTo: brainContainer.trailingAnchor),
            brainTableView.bottomAnchor.constraint(equalTo: brainContainer.bottomAnchor),

            brainEmptyLabel.centerYAnchor.constraint(equalTo: brainTableView.centerYAnchor),
            brainEmptyLabel.leadingAnchor.constraint(equalTo: brainTableView.leadingAnchor, constant: 20),
            brainEmptyLabel.trailingAnchor.constraint(equalTo: brainTableView.trailingAnchor, constant: -20)
        ])
    }

    private func makeHUDActionButton(title: String, icon: String, cfg: UIImage.SymbolConfiguration) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
        btn.setTitle(" " + title, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        btn.tintColor = arcCyan
        btn.setTitleColor(textPrimary, for: .normal)
        btn.backgroundColor = bgRecessed
        btn.layer.cornerRadius = 8
        btn.layer.borderWidth = 1.0
        btn.layer.borderColor = hairlineBorder.cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        return btn
    }

    @objc private func tabChanged() {
        let showBrain = (tabControl.selectedSegmentIndex == 1)
        chatContainer.isHidden = showBrain
        brainContainer.isHidden = !showBrain
        if showBrain {
            view.endEditing(true)
            refreshBrainTable()
        }
    }

    private func refreshBrainTable() {
        JarvisBrain.shared.reload()
        brainItems = JarvisBrain.shared.itemsSnapshot
        brainMemories = JarvisBrain.shared.memoriesSnapshot
        brainTableView.reloadData()
        let isEmpty = brainItems.isEmpty && brainMemories.isEmpty
        brainEmptyLabel.isHidden = !isEmpty
        statusLabel.text = idleStatusText()
    }

    // MARK: - Brain Vault TableView (Section 0: Images & Files, Section 1: Long-term Memory Facts)

    func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 {
            return brainItems.isEmpty ? nil : "Ảnh & Tệp đã lưu (\(brainItems.count))"
        }
        return brainMemories.isEmpty ? nil : "Ghi nhớ về ngài (\(brainMemories.count))"
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let header = view as? UITableViewHeaderFooterView {
            header.contentView.backgroundColor = bgChassis
            header.textLabel?.textColor = textSecondary
            header.textLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return section == 0 ? brainItems.count : brainMemories.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "BrainCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "BrainCell")
        cell.backgroundColor = .clear
        cell.textLabel?.textColor = textPrimary
        cell.textLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        cell.detailTextLabel?.textColor = textSecondary
        cell.detailTextLabel?.font = .systemFont(ofSize: 12)
        cell.detailTextLabel?.numberOfLines = 2
        cell.selectionStyle = .none

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if indexPath.section == 0 {
            let item = brainItems[indexPath.row]
            let iconName = (item.kind == "image") ? "photo" : "doc.text"
            cell.imageView?.image = UIImage(systemName: iconName, withConfiguration: iconCfg)
            cell.imageView?.tintColor = arcCyan
            cell.textLabel?.text = item.title
            cell.detailTextLabel?.text = item.summary
        } else {
            let fact = brainMemories[indexPath.row]
            cell.imageView?.image = UIImage(systemName: "bookmark", withConfiguration: iconCfg)
            cell.imageView?.tintColor = textSecondary
            cell.textLabel?.text = fact.fact
            cell.detailTextLabel?.text = fact.createdAt
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.section == 0 {
            guard indexPath.row < brainItems.count else { return }
            let item = brainItems[indexPath.row]
            let alert = UIAlertController(title: item.title, message: String(item.extractedContent.prefix(600)), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Phân tích ngay", style: .default) { _ in
                self.tabControl.selectedSegmentIndex = 0
                self.tabChanged()
                self.runPromptFromUI("Hãy phân tích và tóm tắt chi tiết nội dung mục '\(item.title)' trong Trí não Jarvis.")
            })
            alert.addAction(UIAlertAction(title: "Xóa mục này", style: .destructive) { _ in
                JarvisBrain.shared.removeKnowledgeItem(id: item.id)
                self.refreshBrainTable()
            })
            alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
            present(alert, animated: true)
        } else {
            guard indexPath.row < brainMemories.count else { return }
            let fact = brainMemories[indexPath.row]
            let alert = UIAlertController(title: "Ghi nhớ dài hạn", message: fact.fact, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Xóa ghi nhớ", style: .destructive) { _ in
                JarvisBrain.shared.removeFact(id: fact.id)
                self.refreshBrainTable()
            })
            alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
            present(alert, animated: true)
        }
    }

    // MARK: - Save Directly to Jarvis Brain

    @objc private func saveImageToBrainTapped() {
        pickerSavesToBrain = true
        presentPhotoSourceSheet(title: "Lưu Ảnh vào Trí não Jarvis")
    }

    @objc private func saveFileToBrainTapped() {
        pickerSavesToBrain = true
        presentFilePicker()
    }

    @objc private func addMemoryFactTapped() {
        let alert = UIAlertController(title: "Thêm ghi nhớ cho J.A.R.V.I.S.", message: "Ví dụ: Tôi tên Huy, học lớp 11A2, thích cà phê sữa đá", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Nhập thông tin về ngài"
        }
        alert.addAction(UIAlertAction(title: "Lưu", style: .default) { _ in
            if let text = alert.textFields?.first?.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = JarvisBrain.shared.addFact(text)
                self.refreshBrainTable()
            }
        })
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        present(alert, animated: true)
    }

    private func promptTitleAndIngestImage(_ jpeg: Data, defaultTitle: String) {
        let alert = UIAlertController(
            title: "Đặt tên dữ liệu ảnh",
            message: "Đặt tên dễ nhớ (ví dụ: Thời khóa biểu) để sau này chỉ cần hỏi Jarvis.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.text = defaultTitle
            tf.placeholder = "Ví dụ: Thời khóa biểu"
        }
        alert.addAction(UIAlertAction(title: "Phân tích & Lưu", style: .default) { _ in
            let title = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = title.isEmpty ? defaultTitle : title
            self.setBusy(true, status: "Đang trích xuất nội dung '\(finalTitle)'...")
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = SiriPlusEngine.ingestImageToBrain(title: finalTitle, imageData: jpeg)
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    self.refreshBrainTable()
                    self.appendLog(sender: "J.A.R.V.I.S.", text: outcome.message, isUser: false)
                    if PreferenceManager.shared.preferences.vietnameseVoice {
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
        hudBottomConstraint?.constant = -(frame.height - safeBottom + 8)
        UIView.animate(withDuration: 0.24) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        hudBottomConstraint?.constant = -16
        UIView.animate(withDuration: 0.24) {
            self.view.layoutIfNeeded()
        }
    }

    // MARK: - Present / Dismiss HUD

    func showPanel() {
        statusLabel.text = idleStatusText()
        ownerWindow?.isPanelPresented = true
        ownerWindow?.makeKeyAndVisible()
        orbContainer.isHidden = true
        backdropView.isHidden = false
        hudContainer.isHidden = false
        hudContainer.alpha = 0
        hudContainer.transform = CGAffineTransform(translationX: 0, y: 20)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.hudContainer.alpha = 1
            self.hudContainer.transform = .identity
        }
        refreshBrainTable()
    }

    @objc func hidePanel() {
        view.endEditing(true)
        if isRecording || audioRecorder != nil {
            cancelRecording()
        }
        UIView.animate(withDuration: 0.16, animations: {
            self.hudContainer.alpha = 0
            self.hudContainer.transform = CGAffineTransform(translationX: 0, y: 20)
        }) { _ in
            self.backdropView.isHidden = true
            self.hudContainer.isHidden = true
            self.ownerWindow?.isPanelPresented = false
            let prefs = PreferenceManager.shared.preferences
            self.orbContainer.isHidden = !(prefs.tweakEnabled && prefs.showFloatingButton)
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

        appendLog(sender: "Ngài", text: displayPrompt.trimmingCharacters(in: .whitespaces), isUser: true)
        setBusy(true, status: "J.A.R.V.I.S. đang xử lý...")

        DispatchQueue.global(qos: .userInitiated).async {
            let reply = SiriPlusEngine.runTextPrompt(text, imageData: img, fileAttachment: file)
            DispatchQueue.main.async {
                self.finishAIResponse(reply)
            }
        }
    }

    @objc private func attachPhotoTapped() {
        pickerSavesToBrain = false
        presentPhotoSourceSheet(title: "Đính kèm Ảnh")
    }

    @objc private func attachFileTapped() {
        pickerSavesToBrain = false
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
        sheet.addAction(UIAlertAction(title: "Lấy ảnh mới nhất / Ảnh chụp màn hình", style: .default) { _ in
            self.setBusy(true, status: "Đang lấy ảnh mới nhất...")
            DispatchQueue.global(qos: .userInitiated).async {
                let latest = SiriPlusFunctions.latestPhotoJPEGData()
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    guard let latest = latest else {
                        self.appendLog(sender: "J.A.R.V.I.S.", text: "Không tìm thấy ảnh mới nhất trong thư viện máy.", isUser: false)
                        return
                    }
                    if self.pickerSavesToBrain {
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
            pop.sourceView = hudContainer
            pop.sourceRect = CGRect(x: hudContainer.bounds.midX, y: hudContainer.bounds.maxY - 40, width: 1, height: 1)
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

        setBusy(true, status: "Đang xử lý ảnh...")
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let image = object as? UIImage,
                      let jpeg = SiriPlusFunctions.prepareImageJPEG(image) else {
                    DispatchQueue.main.async {
                        self.setBusy(false, status: "Không đọc được ảnh đã chọn.")
                    }
                    return
                }
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    if self.pickerSavesToBrain {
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
        setBusy(true, status: "Đang đọc tệp \(fname)...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "heic", "webp"].contains(ext),
               let img = UIImage(contentsOfFile: url.path),
               let jpeg = SiriPlusFunctions.prepareImageJPEG(img) {
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    if self.pickerSavesToBrain {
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
                if self.pickerSavesToBrain {
                    let outcome = SiriPlusEngine.ingestFileToBrain(title: fname, content: text)
                    self.refreshBrainTable()
                    self.appendLog(sender: "J.A.R.V.I.S.", text: outcome.message, isUser: false)
                    if PreferenceManager.shared.preferences.vietnameseVoice {
                        VietnameseSpeaker.shared.speak(outcome.message)
                    }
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
            attachmentLabel.text = "Đính kèm: " + tags.joined(separator: " • ")
            attachmentBar.isHidden = false
        }
    }

    // MARK: - Lossless 16kHz PCM WAV Vietnamese Voice Recording + Live Mic Metering

    @objc private func micTapped() {
        if isRecording {
            stopAndSendRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        guard !isBusy else { return }
        VietnameseSpeaker.shared.stop()
        view.endEditing(true)

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis_voice.wav")
        try? FileManager.default.removeItem(at: tempURL)

        do {
            let session = AVAudioSession.sharedInstance()
            // Use .default (NOT .measurement) so iOS hardware AGC & wideband 16kHz speech conditioning stay enabled!
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: [])

            // Uncompressed 16kHz 16-bit mono PCM WAV gives highest Vietnamese accuracy on Groq whisper-large-v3 & Gemini Audio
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
                statusLabel.text = "Không thể khởi động micro."
                return
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()

            self.audioRecorder = recorder
            self.recordingURL = tempURL
            self.isRecording = true
            self.recordingStartTime = Date()

            self.micButton.backgroundColor = recordRed
            self.micButton.tintColor = .white
            self.micButton.setImage(UIImage(systemName: "stop.fill"), for: .normal)
            self.floatingReactor.setState(.listening)
            self.headerReactor.setState(.listening)
            self.statusLabel.text = "Đang nghe Tiếng Việt 0:00 — chạm để gửi"

            self.recordingMeterTimer?.invalidate()
            self.recordingMeterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, self.isRecording, let rec = self.audioRecorder else { return }
                rec.updateMeters()
                let db = rec.averagePower(forChannel: 0) // -160 ... 0 dB
                let linear = max(0.0, min(1.0, (db + 50.0) / 45.0))
                self.floatingReactor.updateAudioLevel(linear)
                self.headerReactor.updateAudioLevel(linear)
                self.waveformView.update(level: linear, active: true, color: self.listenAmber)

                let elapsed = Int(Date().timeIntervalSince(self.recordingStartTime ?? Date()))
                let mins = elapsed / 60
                let secs = elapsed % 60
                self.statusLabel.text = String(format: "Đang nghe Tiếng Việt %d:%02d — chạm để gửi", mins, secs)
                if elapsed >= 45 {
                    self.stopAndSendRecording()
                }
            }
        } catch {
            statusLabel.text = "Lỗi micro: \(error.localizedDescription)"
        }
    }

    private func cancelRecording() {
        recordingMeterTimer?.invalidate()
        recordingMeterTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        micButton.backgroundColor = arcCyan
        micButton.tintColor = bgChassis
        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        floatingReactor.setState(.idle)
        headerReactor.setState(.idle)
        waveformView.update(level: 0.0, active: false, color: arcCyan)
    }

    private func stopAndSendRecording() {
        guard isRecording else { return }
        isRecording = false
        micButton.isEnabled = false
        statusLabel.text = "Đang xử lý âm thanh..."

        // Keep recording 180ms after tap so the last Vietnamese syllable is never clipped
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
                self.statusLabel.text = "Đoạn ghi âm quá ngắn, vui lòng nói lại."
                return
            }

            guard let cleanAudioData = SiriPlusFunctions.enhanceSpeechWAV(rawAudioData) else {
                self.statusLabel.text = "Chưa nghe rõ giọng nói — hãy nói gần micro hơn một chút."
                return
            }

            let img = self.attachedImageData
            let file = self.attachedFile
            self.clearAttachments()

            self.setBusy(true, status: "Đang nhận diện giọng Tiếng Việt...")
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = SiriPlusEngine.runVietnameseVoice(audioData: cleanAudioData, imageData: img, fileAttachment: file)
                DispatchQueue.main.async {
                    if let transcript = outcome.transcript {
                        self.appendLog(sender: "Ngài", text: transcript, isUser: true)
                    } else {
                        self.appendLog(sender: "Ngài", text: "[Lệnh thoại Tiếng Việt]", isUser: true)
                    }
                    self.finishAIResponse(outcome.reply)
                }
            }
        }
    }

    // MARK: - Helpers

    private func finishAIResponse(_ reply: String) {
        self.lastReplyText = reply
        self.appendLog(sender: "J.A.R.V.I.S.", text: reply, isUser: false)
        self.setBusy(false, status: self.idleStatusText())
        if PreferenceManager.shared.preferences.vietnameseVoice {
            VietnameseSpeaker.shared.speak(reply)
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
        JarvisBrain.shared.clearHistory()
        VietnameseSpeaker.shared.stop()
        transcriptLog.setAttributedString(NSAttributedString(string: ""))
        chatTextView.attributedText = transcriptLog
        appendLog(sender: "J.A.R.V.I.S.", text: "Thưa ngài, lịch sử trò chuyện đã được làm mới. Dữ liệu trong Trí não vẫn được giữ nguyên.", isUser: false)
    }

    private func setBusy(_ busy: Bool, status: String) {
        isBusy = busy
        statusLabel.text = status
        sendButton.isEnabled = !busy
        micButton.isEnabled = !busy
        if busy {
            floatingReactor.setState(.thinking)
            headerReactor.setState(.thinking)
        } else if !isRecording && !VietnameseSpeaker.shared.isCurrentlySpeaking {
            floatingReactor.setState(.idle)
            headerReactor.setState(.idle)
        }
    }

    private func loadPersistedConversationPreview() {
        let saved = JarvisBrain.shared.historySnapshot.suffix(6)
        if saved.isEmpty {
            appendLog(
                sender: "J.A.R.V.I.S.",
                text: "Thưa ngài, hệ thống J.A.R.V.I.S. đã sẵn sàng. Ngài có thể nhấn nút micro để nói Tiếng Việt, gửi ảnh/tệp vào mục Trí não, hỏi thời tiết hoặc yêu cầu mở ứng dụng.",
                isUser: false
            )
        } else {
            for turn in saved {
                appendLog(sender: turn.role == "user" ? "Ngài" : "J.A.R.V.I.S.", text: turn.text, isUser: turn.role == "user")
            }
        }
    }

    private func appendLog(sender: String, text: String, isUser: Bool) {
        if transcriptLog.length > 0 {
            transcriptLog.append(NSAttributedString(string: "\n\n"))
        }
        let senderAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: isUser ? textSecondary : arcCyan
        ]
        let bodyAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: textPrimary
        ]
        transcriptLog.append(NSAttributedString(string: "\(sender)\n", attributes: senderAttr))
        transcriptLog.append(NSAttributedString(string: text, attributes: bodyAttr))
        chatTextView.attributedText = transcriptLog

        let bottom = NSRange(location: max(0, transcriptLog.length - 1), length: 1)
        chatTextView.scrollRangeToVisible(bottom)
    }
}
