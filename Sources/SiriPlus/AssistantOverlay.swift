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

// MARK: - Live Audio Waveform Indicator

private final class VoiceWaveformView: UIView {
    private var barLayers: [CALayer] = []
    private let barCount = 12
    private var currentColor = UIColor(red: 0.32, green: 0.72, blue: 0.98, alpha: 1.0)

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
            NSLog("[SiriPlus] Floating assistant overlay installed")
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

// MARK: - SiriPlus Floating Panel Controller (Chat + Dedicated Personal Data Hub)

private final class SiriPlusHostController: UIViewController, UITextFieldDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, UITableViewDataSource, UITableViewDelegate {
    weak var ownerWindow: SiriPlusPassThroughWindow?

    // Clean modern dark-glass palette
    private let bgPanel = UIColor(red: 0.075, green: 0.082, blue: 0.118, alpha: 0.96)
    private let bgCard = UIColor(red: 0.110, green: 0.122, blue: 0.172, alpha: 0.96)
    private let hairlineBorder = UIColor(red: 0.22, green: 0.25, blue: 0.34, alpha: 0.85)
    private let textPrimary = UIColor(red: 0.95, green: 0.96, blue: 0.99, alpha: 1.0)
    private let textSecondary = UIColor(red: 0.62, green: 0.67, blue: 0.78, alpha: 1.0)
    private let accentBlue = UIColor(red: 0.28, green: 0.74, blue: 0.98, alpha: 1.0)
    private let accentViolet = UIColor(red: 0.56, green: 0.44, blue: 0.98, alpha: 1.0)
    private let recordRed = UIColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)
    private let listenAmber = UIColor(red: 0.98, green: 0.65, blue: 0.14, alpha: 1.0)

    // Floating SiriPlus Voice Orb
    private let orbContainer = UIView()
    private let floatingOrb = AssistantOrbView()

    // Panel Chrome
    private let backdropView = UIView()
    private let panelContainer = UIView()
    private let panelBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))

    // Header
    private let headerOrb = AssistantOrbView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let waveformView = VoiceWaveformView()
    private let speakToggleButton = UIButton(type: .system)

    // 2-Tab Switcher: Trò chuyện / Kho Dữ Liệu
    private let tabControl = UISegmentedControl(items: ["Trò chuyện", "Kho Dữ Liệu"])

    // Tab 0: Chat View
    private let chatContainer = UIView()
    private let chatTextView = UITextView()
    private let attachmentBar = UIView()
    private let attachmentLabel = UILabel()
    private let inputField = UITextField()
    private let micButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)

    // Tab 1: Dedicated Personal Data Hub (Nạp Ảnh, Tệp TXT/PDF, Ghi chú & Đọc phân tích)
    private let dataHubContainer = UIView()
    private let dataTableView = UITableView(frame: .zero, style: .plain)
    private let dataEmptyLabel = UILabel()

    private var panelBottomConstraint: NSLayoutConstraint?

    // Picker target: attach to single chat message vs save permanently to Personal Data Hub
    private var pickerSavesToHub = false

    // Audio recording state (lossless 16kHz 16-bit mono PCM WAV)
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
                self.floatingOrb.setState(.speaking)
                self.headerOrb.setState(.speaking)
                self.speakToggleButton.setImage(UIImage(systemName: "speaker.slash.fill"), for: .normal)
                self.speakToggleButton.tintColor = self.accentBlue
                if !self.isRecording && !self.isBusy {
                    self.statusLabel.text = "Đang đọc câu trả lời..."
                }
            } else {
                if !self.isRecording && !self.isBusy {
                    self.floatingOrb.setState(.idle)
                    self.headerOrb.setState(.idle)
                    self.waveformView.update(level: 0.0, active: false, color: self.accentBlue)
                    self.statusLabel.text = self.idleStatusText()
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
            self.waveformView.update(level: level, active: level > 0.02, color: self.accentBlue)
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
        return "\(model) • \(docs) tệp/ảnh, \(notes) ghi chú"
    }

    // MARK: - Floating SiriPlus Voice Orb

    private func setupFloatingOrb() {
        let size: CGFloat = 58
        orbContainer.frame = CGRect(x: UIScreen.main.bounds.width - size - 12, y: 180, width: size, height: size)
        orbContainer.backgroundColor = .clear
        orbContainer.clipsToBounds = false

        floatingOrb.frame = orbContainer.bounds
        floatingOrb.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        orbContainer.addSubview(floatingOrb)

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
        showPanel(initialTab: 0)
    }

    // MARK: - Assistant Panel Layout

    private func setupPanelUI() {
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isHidden = true
        let tapOut = UITapGestureRecognizer(target: self, action: #selector(hidePanel))
        backdropView.addGestureRecognizer(tapOut)
        view.addSubview(backdropView)

        panelContainer.backgroundColor = bgPanel
        panelContainer.layer.cornerRadius = 18
        panelContainer.layer.borderWidth = 1.0
        panelContainer.layer.borderColor = hairlineBorder.cgColor
        panelContainer.clipsToBounds = true
        panelContainer.translatesAutoresizingMaskIntoConstraints = false
        panelContainer.isHidden = true
        view.addSubview(panelContainer)

        panelBlur.translatesAutoresizingMaskIntoConstraints = false
        panelBlur.alpha = 0.45
        panelContainer.addSubview(panelBlur)

        headerOrb.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "SiriPlus"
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

        let divider = UIView()
        divider.backgroundColor = hairlineBorder
        divider.translatesAutoresizingMaskIntoConstraints = false

        tabControl.selectedSegmentIndex = 0
        tabControl.backgroundColor = bgCard
        tabControl.selectedSegmentTintColor = accentViolet.withAlphaComponent(0.32)
        tabControl.setTitleTextAttributes([.foregroundColor: textSecondary, .font: UIFont.systemFont(ofSize: 13, weight: .medium)], for: .normal)
        tabControl.setTitleTextAttributes([.foregroundColor: textPrimary, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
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

        let bottomConstraint = panelContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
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

            headerOrb.topAnchor.constraint(equalTo: panelContainer.topAnchor, constant: 12),
            headerOrb.leadingAnchor.constraint(equalTo: panelContainer.leadingAnchor, constant: 14),
            headerOrb.widthAnchor.constraint(equalToConstant: 34),
            headerOrb.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.topAnchor.constraint(equalTo: panelContainer.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: headerOrb.trailingAnchor, constant: 12),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: waveformView.leadingAnchor, constant: -8),

            waveformView.centerYAnchor.constraint(equalTo: headerOrb.centerYAnchor),
            waveformView.trailingAnchor.constraint(equalTo: headerActions.leadingAnchor, constant: -8),
            waveformView.widthAnchor.constraint(equalToConstant: 52),
            waveformView.heightAnchor.constraint(equalToConstant: 18),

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
        chatTextView.backgroundColor = bgCard
        chatTextView.layer.cornerRadius = 12
        chatTextView.layer.borderWidth = 1.0
        chatTextView.layer.borderColor = hairlineBorder.cgColor
        chatTextView.isEditable = false
        chatTextView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        chatTextView.indicatorStyle = .white
        chatTextView.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.backgroundColor = accentBlue.withAlphaComponent(0.14)
        attachmentBar.layer.cornerRadius = 8
        attachmentBar.layer.borderWidth = 1.0
        attachmentBar.layer.borderColor = accentBlue.withAlphaComponent(0.35).cgColor
        attachmentBar.isHidden = true
        attachmentBar.translatesAutoresizingMaskIntoConstraints = false

        attachmentLabel.font = .systemFont(ofSize: 12, weight: .medium)
        attachmentLabel.textColor = accentBlue
        attachmentLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearAttachBtn = UIButton(type: .system)
        clearAttachBtn.setImage(UIImage(systemName: "xmark"), for: .normal)
        clearAttachBtn.tintColor = accentBlue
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

        inputField.backgroundColor = bgCard
        inputField.textColor = textPrimary
        inputField.tintColor = accentBlue
        inputField.layer.cornerRadius = 8
        inputField.layer.borderWidth = 1.0
        inputField.layer.borderColor = hairlineBorder.cgColor
        inputField.font = .systemFont(ofSize: 14, weight: .regular)
        inputField.attributedPlaceholder = NSAttributedString(
            string: "Nhập câu hỏi cho SiriPlus...",
            attributes: [.foregroundColor: textSecondary.withAlphaComponent(0.75)]
        )
        let leftPad = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 36))
        inputField.leftView = leftPad
        inputField.leftViewMode = .always
        inputField.returnKeyType = .send
        inputField.delegate = self

        sendButton.setImage(UIImage(systemName: "paperplane.fill", withConfiguration: iconCfg), for: .normal)
        sendButton.tintColor = accentBlue
        sendButton.addTarget(self, action: #selector(sendTextTapped), for: .touchUpInside)

        micButton.setImage(UIImage(systemName: "mic.fill", withConfiguration: iconCfg), for: .normal)
        micButton.tintColor = .white
        micButton.backgroundColor = accentViolet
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

    private func setupDataHubTab() {
        let btnCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)

        let addImgBtn = makeActionButton(title: "Nạp Ảnh", icon: "photo.on.rectangle", cfg: btnCfg)
        addImgBtn.addTarget(self, action: #selector(saveImageToHubTapped), for: .touchUpInside)

        let addFileBtn = makeActionButton(title: "Nạp TXT / PDF", icon: "doc.badge.plus", cfg: btnCfg)
        addFileBtn.addTarget(self, action: #selector(saveFileToHubTapped), for: .touchUpInside)

        let addNoteBtn = makeActionButton(title: "Ghi chú", icon: "plus", cfg: btnCfg)
        addNoteBtn.addTarget(self, action: #selector(addPersonalNoteTapped), for: .touchUpInside)

        let actionRow = UIStackView(arrangedSubviews: [addImgBtn, addFileBtn, addNoteBtn])
        actionRow.axis = .horizontal
        actionRow.spacing = 8
        actionRow.distribution = .fillEqually
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        dataTableView.backgroundColor = bgCard
        dataTableView.layer.cornerRadius = 12
        dataTableView.layer.borderWidth = 1.0
        dataTableView.layer.borderColor = hairlineBorder.cgColor
        dataTableView.separatorColor = hairlineBorder
        dataTableView.dataSource = self
        dataTableView.delegate = self
        dataTableView.translatesAutoresizingMaskIntoConstraints = false

        dataEmptyLabel.text = "Kho Dữ Liệu Cá Nhân (Bộ não AI) đang trống.\nMọi ảnh, tệp TXT/PDF và ghi chú bạn nạp vào đây sẽ được SiriPlus ghi nhớ vĩnh viễn và tự động sử dụng làm kiến thức riêng mỗi khi bạn hỏi."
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
            actionRow.heightAnchor.constraint(equalToConstant: 38),

            dataTableView.topAnchor.constraint(equalTo: actionRow.bottomAnchor, constant: 12),
            dataTableView.leadingAnchor.constraint(equalTo: dataHubContainer.leadingAnchor),
            dataTableView.trailingAnchor.constraint(equalTo: dataHubContainer.trailingAnchor),
            dataTableView.bottomAnchor.constraint(equalTo: dataHubContainer.bottomAnchor),

            dataEmptyLabel.centerYAnchor.constraint(equalTo: dataTableView.centerYAnchor),
            dataEmptyLabel.leadingAnchor.constraint(equalTo: dataTableView.leadingAnchor, constant: 20),
            dataEmptyLabel.trailingAnchor.constraint(equalTo: dataTableView.trailingAnchor, constant: -20)
        ])
    }

    private func makeActionButton(title: String, icon: String, cfg: UIImage.SymbolConfiguration) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
        btn.setTitle(" " + title, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        btn.tintColor = accentBlue
        btn.setTitleColor(textPrimary, for: .normal)
        btn.backgroundColor = bgCard
        btn.layer.cornerRadius = 10
        btn.layer.borderWidth = 1.0
        btn.layer.borderColor = hairlineBorder.cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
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
            return savedDocuments.isEmpty ? nil : "Ảnh & Tệp đã nạp (\(savedDocuments.count))"
        }
        return savedNotes.isEmpty ? nil : "Ghi chú cá nhân (\(savedNotes.count))"
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let header = view as? UITableViewHeaderFooterView {
            header.contentView.backgroundColor = bgPanel
            header.textLabel?.textColor = textSecondary
            header.textLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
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

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if indexPath.section == 0 {
            let item = savedDocuments[indexPath.row]
            let iconName = (item.kind == "image") ? "photo" : "doc.text"
            cell.imageView?.image = UIImage(systemName: iconName, withConfiguration: iconCfg)
            cell.imageView?.tintColor = accentBlue
            cell.textLabel?.text = item.title
            cell.detailTextLabel?.text = item.summary
        } else {
            let note = savedNotes[indexPath.row]
            cell.imageView?.image = UIImage(systemName: "bookmark", withConfiguration: iconCfg)
            cell.imageView?.tintColor = accentViolet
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
        alert.addAction(UIAlertAction(title: "Phân tích & Đọc nghe", style: .default) { _ in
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
        presentPhotoSourceSheet(title: "Nạp Ảnh vào Kho Dữ Liệu Cá Nhân")
    }

    @objc private func saveFileToHubTapped() {
        pickerSavesToHub = true
        presentFilePicker()
    }

    @objc private func addPersonalNoteTapped() {
        let alert = UIAlertController(title: "Thêm ghi chú cá nhân", message: "Ví dụ: Mình tên Huy, học lớp 11A5, thích nghe nhạc nhẹ", preferredStyle: .alert)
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
            message: "Đặt tên dễ nhớ (ví dụ: Thời khóa biểu) để sau này dễ tra cứu và nghe AI phân tích.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.text = defaultTitle
            tf.placeholder = "Ví dụ: Thời khóa biểu"
        }
        alert.addAction(UIAlertAction(title: "Phân tích & Nạp", style: .default) { _ in
            let title = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = title.isEmpty ? defaultTitle : title
            self.setBusy(true, status: "Đang trích xuất nội dung '\(finalTitle)'...")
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
        panelBottomConstraint?.constant = -16
        UIView.animate(withDuration: 0.24) {
            self.view.layoutIfNeeded()
        }
    }

    // MARK: - Present / Dismiss Panel

    func showPanel(initialTab: Int = 0) {
        tabControl.selectedSegmentIndex = (initialTab == 1) ? 1 : 0
        tabChanged()
        statusLabel.text = idleStatusText()
        ownerWindow?.isPanelPresented = true
        ownerWindow?.makeKeyAndVisible()
        orbContainer.isHidden = true
        backdropView.isHidden = false
        panelContainer.isHidden = false
        panelContainer.alpha = 0
        panelContainer.transform = CGAffineTransform(translationX: 0, y: 20)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.panelContainer.alpha = 1
            self.panelContainer.transform = .identity
        }
        refreshDataHubTable()
    }

    @objc func hidePanel() {
        view.endEditing(true)
        if isRecording || audioRecorder != nil {
            cancelRecording()
        }
        UIView.animate(withDuration: 0.16, animations: {
            self.panelContainer.alpha = 0
            self.panelContainer.transform = CGAffineTransform(translationX: 0, y: 20)
        }) { _ in
            self.backdropView.isHidden = true
            self.panelContainer.isHidden = true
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

        appendLog(sender: "Bạn", text: displayPrompt.trimmingCharacters(in: .whitespaces), isUser: true)
        setBusy(true, status: "Đang xử lý câu trả lời...")

        DispatchQueue.global(qos: .userInitiated).async {
            let reply = SiriPlusEngine.runTextPrompt(text, imageData: img, fileAttachment: file)
            DispatchQueue.main.async {
                self.finishAIResponse(reply)
            }
        }
    }

    @objc private func attachPhotoTapped() {
        pickerSavesToHub = false
        presentPhotoSourceSheet(title: "Đính kèm Ảnh")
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
        sheet.addAction(UIAlertAction(title: "Lấy ảnh mới nhất / Ảnh chụp màn hình", style: .default) { _ in
            self.setBusy(true, status: "Đang lấy ảnh mới nhất...")
            DispatchQueue.global(qos: .userInitiated).async {
                let latest = SiriPlusFunctions.latestPhotoJPEGData()
                DispatchQueue.main.async {
                    self.setBusy(false, status: self.idleStatusText())
                    guard let latest = latest else {
                        self.appendLog(sender: "SiriPlus", text: "Không tìm thấy ảnh mới nhất trong thư viện máy.", isUser: false)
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
        setBusy(true, status: "Đang đọc tệp \(fname)...")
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
            attachmentLabel.text = "Đính kèm: " + tags.joined(separator: " • ")
            attachmentBar.isHidden = false
        }
    }

    // MARK: - Wideband 16kHz PCM WAV Voice Recording + RMS Normalization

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

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("siriplus_voice.wav")
        try? FileManager.default.removeItem(at: tempURL)

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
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
            self.floatingOrb.setState(.listening)
            self.headerOrb.setState(.listening)
            self.statusLabel.text = "Đang nghe Tiếng Việt 0:00 — chạm để gửi"

            self.recordingMeterTimer?.invalidate()
            self.recordingMeterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, self.isRecording, let rec = self.audioRecorder else { return }
                rec.updateMeters()
                let db = rec.averagePower(forChannel: 0)
                let linear = max(0.0, min(1.0, (db + 50.0) / 45.0))
                self.floatingOrb.updateAudioLevel(linear)
                self.headerOrb.updateAudioLevel(linear)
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
        micButton.backgroundColor = accentViolet
        micButton.tintColor = .white
        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        floatingOrb.setState(.idle)
        headerOrb.setState(.idle)
        waveformView.update(level: 0.0, active: false, color: accentBlue)
    }

    private func stopAndSendRecording() {
        guard isRecording else { return }
        isRecording = false
        micButton.isEnabled = false
        statusLabel.text = "Đang xử lý âm thanh..."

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
        PersonalDataStore.shared.clearHistory()
        VietnameseSpeaker.shared.stop()
        transcriptLog.setAttributedString(NSAttributedString(string: ""))
        chatTextView.attributedText = transcriptLog
        appendLog(sender: "SiriPlus", text: "Lịch sử trò chuyện đã được làm mới. Các ảnh và tệp trong Kho Dữ Liệu Cá Nhân vẫn được giữ nguyên.", isUser: false)
    }

    private func setBusy(_ busy: Bool, status: String) {
        isBusy = busy
        statusLabel.text = status
        sendButton.isEnabled = !busy
        micButton.isEnabled = !busy
        if busy {
            floatingOrb.setState(.thinking)
            headerOrb.setState(.thinking)
        } else if !isRecording && !VietnameseSpeaker.shared.isCurrentlySpeaking {
            floatingOrb.setState(.idle)
            headerOrb.setState(.idle)
        }
    }

    private func loadPersistedConversationPreview() {
        let saved = PersonalDataStore.shared.historySnapshot.suffix(6)
        if saved.isEmpty {
            appendLog(
                sender: "SiriPlus",
                text: "Xin chào! Mình là SiriPlus. Bạn có thể bấm nút micro để nói Tiếng Việt, hoặc sang mục Kho Dữ Liệu để nạp ảnh, tệp TXT, PDF vào bộ não riêng cho mình ghi nhớ và trả lời chính xác nhé.",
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
        let senderAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: isUser ? textSecondary : accentBlue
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
