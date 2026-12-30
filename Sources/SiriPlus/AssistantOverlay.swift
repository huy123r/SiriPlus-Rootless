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
        // When panel is closed, only intercept touches on the floating orb
        if let orb = floatingOrb, hit === orb || hit.isDescendant(of: orb) {
            return hit
        }
        return nil
    }
}

// MARK: - Overlay Manager

final class SiriPlusOverlayManager {
    static let shared = SiriPlusOverlayManager()

    private var overlayWindow: SiriPlusPassThroughWindow?
    private var rootVC: SiriPlusOverlayHostController?

    private init() {}

    func installIfNeeded() {
        DispatchQueue.main.async {
            guard self.overlayWindow == nil else {
                self.refreshVisibility()
                return
            }
            guard let windowScene = self.activeWindowScene() else {
                // Retry once SpringBoard's main scene is attached
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.installIfNeeded()
                }
                return
            }

            let window = SiriPlusPassThroughWindow(windowScene: windowScene)
            // Level 1050: floats above apps & status bar while staying below keyboard and system pickers
            window.windowLevel = UIWindow.Level(rawValue: 1050)
            window.backgroundColor = .clear

            let hostVC = SiriPlusOverlayHostController()
            hostVC.ownerWindow = window
            window.rootViewController = hostVC
            window.isHidden = false

            self.overlayWindow = window
            self.rootVC = hostVC
            self.refreshVisibility()
            NSLog("[SiriPlus] Vietnamese Assistant overlay installed")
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

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }
}

// MARK: - Overlay Host Controller (Floating Orb + Vietnamese Assistant Card)

private final class SiriPlusOverlayHostController: UIViewController, UITextFieldDelegate, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    weak var ownerWindow: SiriPlusPassThroughWindow?

    private let orbButton = UIButton(type: .system)
    private let backdropView = UIView()
    private let cardView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))

    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let chatTextView = UITextView()
    private let attachmentBar = UIView()
    private let attachmentLabel = UILabel()
    private let inputField = UITextField()
    private let micButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let speakToggleButton = UIButton(type: .system)

    private var cardBottomConstraint: NSLayoutConstraint?

    // Recording & attachment state
    private var audioRecorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var isRecording = false
    private var isBusy = false
    private var recordingTimer: Timer?
    private var recordingSeconds = 0

    private var attachedImageData: Data?
    private var attachedImageName: String?
    private var attachedFile: (name: String, content: String)?
    private var lastReplyText: String = ""

    private let transcriptLog = NSMutableAttributedString()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupFloatingOrb()
        setupAssistantCard()
        setupKeyboardObservers()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setOrbVisible(_ visible: Bool) {
        orbButton.isHidden = !visible || (ownerWindow?.isPanelPresented == true)
    }

    // MARK: - Floating Orb

    private func setupFloatingOrb() {
        let size: CGFloat = 48
        orbButton.frame = CGRect(x: UIScreen.main.bounds.width - size - 12, y: 180, width: size, height: size)
        orbButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.88)
        orbButton.tintColor = .white
        orbButton.layer.cornerRadius = size / 2
        orbButton.layer.shadowColor = UIColor.black.cgColor
        orbButton.layer.shadowOpacity = 0.35
        orbButton.layer.shadowRadius = 6
        orbButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        orbButton.setImage(UIImage(systemName: "sparkles"), for: .normal)
        orbButton.addTarget(self, action: #selector(orbTapped), for: .touchUpInside)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleOrbPan(_:)))
        orbButton.addGestureRecognizer(pan)

        view.addSubview(orbButton)
        ownerWindow?.floatingOrb = orbButton
    }

    @objc private func handleOrbPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        var center = orbButton.center
        center.x += translation.x
        center.y += translation.y
        orbButton.center = center
        gesture.setTranslation(.zero, in: view)

        if gesture.state == .ended || gesture.state == .cancelled {
            let bounds = view.bounds
            let half = orbButton.bounds.width / 2
            let snapX: CGFloat = (center.x < bounds.midX) ? (half + 10) : (bounds.width - half - 10)
            let clampedY = min(max(center.y, 70), bounds.height - 90)
            UIView.animate(withDuration: 0.25) {
                self.orbButton.center = CGPoint(x: snapX, y: clampedY)
            }
        }
    }

    @objc private func orbTapped() {
        showPanel()
    }

    // MARK: - Assistant Card UI

    private func setupAssistantCard() {
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isHidden = true
        let tapOutside = UITapGestureRecognizer(target: self, action: #selector(hidePanel))
        backdropView.addGestureRecognizer(tapOutside)
        view.addSubview(backdropView)

        cardView.layer.cornerRadius = 20
        cardView.clipsToBounds = true
        cardView.layer.borderWidth = 0.8
        cardView.layer.borderColor = UIColor.separator.cgColor
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.isHidden = true
        view.addSubview(cardView)

        let content = cardView.contentView

        // Header bar
        titleLabel.text = "SiriPlus AI"
        titleLabel.font = .boldSystemFont(ofSize: 17)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = "Sẵn sàng • Nhấn 🎙️ để nói Tiếng Việt"
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabel
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        speakToggleButton.setImage(UIImage(systemName: "speaker.wave.2.fill"), for: .normal)
        speakToggleButton.addTarget(self, action: #selector(replayOrStopSpeech), for: .touchUpInside)
        speakToggleButton.translatesAutoresizingMaskIntoConstraints = false

        let resetButton = UIButton(type: .system)
        resetButton.setImage(UIImage(systemName: "trash"), for: .normal)
        resetButton.tintColor = .systemOrange
        resetButton.addTarget(self, action: #selector(resetConversation), for: .touchUpInside)
        resetButton.translatesAutoresizingMaskIntoConstraints = false

        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = .secondaryLabel
        closeButton.addTarget(self, action: #selector(hidePanel), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        let headerButtons = UIStackView(arrangedSubviews: [speakToggleButton, resetButton, closeButton])
        headerButtons.axis = .horizontal
        headerButtons.spacing = 14
        headerButtons.translatesAutoresizingMaskIntoConstraints = false

        // Chat log view
        chatTextView.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.55)
        chatTextView.layer.cornerRadius = 12
        chatTextView.isEditable = false
        chatTextView.font = .systemFont(ofSize: 15)
        chatTextView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        chatTextView.translatesAutoresizingMaskIntoConstraints = false

        // Attachment indicator bar
        attachmentBar.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
        attachmentBar.layer.cornerRadius = 8
        attachmentBar.isHidden = true
        attachmentBar.translatesAutoresizingMaskIntoConstraints = false

        attachmentLabel.font = .systemFont(ofSize: 12, weight: .medium)
        attachmentLabel.textColor = .systemBlue
        attachmentLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearAttachBtn = UIButton(type: .system)
        clearAttachBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearAttachBtn.tintColor = .systemBlue
        clearAttachBtn.addTarget(self, action: #selector(clearAttachments), for: .touchUpInside)
        clearAttachBtn.translatesAutoresizingMaskIntoConstraints = false

        attachmentBar.addSubview(attachmentLabel)
        attachmentBar.addSubview(clearAttachBtn)

        // Bottom controls
        let photoBtn = UIButton(type: .system)
        photoBtn.setImage(UIImage(systemName: "photo"), for: .normal)
        photoBtn.addTarget(self, action: #selector(pickPhotoTapped), for: .touchUpInside)

        let fileBtn = UIButton(type: .system)
        fileBtn.setImage(UIImage(systemName: "doc.text"), for: .normal)
        fileBtn.addTarget(self, action: #selector(pickFileTapped), for: .touchUpInside)

        inputField.placeholder = "Hỏi tiếng Việt, mở app, đọc ảnh/tệp..."
        inputField.borderStyle = .roundedRect
        inputField.font = .systemFont(ofSize: 14)
        inputField.returnKeyType = .send
        inputField.delegate = self

        sendButton.setImage(UIImage(systemName: "paperplane.fill"), for: .normal)
        sendButton.addTarget(self, action: #selector(sendTextTapped), for: .touchUpInside)

        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        micButton.tintColor = .white
        micButton.backgroundColor = .systemBlue
        micButton.layer.cornerRadius = 18
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)

        for btn in [photoBtn, fileBtn, sendButton] {
            btn.widthAnchor.constraint(equalToConstant: 32).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        micButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        micButton.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let inputRow = UIStackView(arrangedSubviews: [photoBtn, fileBtn, inputField, sendButton, micButton])
        inputRow.axis = .horizontal
        inputRow.spacing = 6
        inputRow.alignment = .center
        inputRow.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(titleLabel)
        content.addSubview(statusLabel)
        content.addSubview(headerButtons)
        content.addSubview(chatTextView)
        content.addSubview(attachmentBar)
        content.addSubview(inputRow)

        let bottomConstraint = cardView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        self.cardBottomConstraint = bottomConstraint

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            cardView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            cardView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            bottomConstraint,
            cardView.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.56),

            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),

            headerButtons.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            headerButtons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),

            chatTextView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
            chatTextView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            chatTextView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            chatTextView.bottomAnchor.constraint(equalTo: attachmentBar.topAnchor, constant: -8),

            attachmentBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            attachmentBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            attachmentBar.bottomAnchor.constraint(equalTo: inputRow.topAnchor, constant: -8),
            attachmentBar.heightAnchor.constraint(equalToConstant: 28),

            attachmentLabel.leadingAnchor.constraint(equalTo: attachmentBar.leadingAnchor, constant: 10),
            attachmentLabel.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
            attachmentLabel.trailingAnchor.constraint(equalTo: clearAttachBtn.leadingAnchor, constant: -6),

            clearAttachBtn.trailingAnchor.constraint(equalTo: attachmentBar.trailingAnchor, constant: -6),
            clearAttachBtn.centerYAnchor.constraint(equalTo: attachmentBar.centerYAnchor),
            clearAttachBtn.widthAnchor.constraint(equalToConstant: 24),

            inputRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            inputRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            inputRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            inputRow.heightAnchor.constraint(equalToConstant: 40)
        ])

        appendLog(sender: "SiriPlus", text: "Xin chào! Nhấn 🎙️ để nói Tiếng Việt trực tiếp, bấm 📷 để gửi ảnh, 📄 để chọn file PDF/TXT, hoặc gõ yêu cầu mở app ngay tại đây.", isUser: false)
    }

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let safeBottom = view.safeAreaInsets.bottom
        cardBottomConstraint?.constant = -(frame.height - safeBottom + 8)
        UIView.animate(withDuration: 0.25) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        cardBottomConstraint?.constant = -16
        UIView.animate(withDuration: 0.25) {
            self.view.layoutIfNeeded()
        }
    }

    // MARK: - Present / Dismiss

    func showPanel() {
        let model = PreferenceManager.shared.preferences.getModel()
        titleLabel.text = "SiriPlus AI • \(model)"
        ownerWindow?.isPanelPresented = true
        ownerWindow?.makeKeyAndVisible()
        orbButton.isHidden = true
        backdropView.isHidden = false
        cardView.isHidden = false
        cardView.alpha = 0
        cardView.transform = CGAffineTransform(translationX: 0, y: 30)
        UIView.animate(withDuration: 0.22) {
            self.cardView.alpha = 1
            self.cardView.transform = .identity
        }
    }

    @objc func hidePanel() {
        view.endEditing(true)
        if isRecording {
            cancelRecording()
        }
        UIView.animate(withDuration: 0.18, animations: {
            self.cardView.alpha = 0
            self.cardView.transform = CGAffineTransform(translationX: 0, y: 30)
        }) { _ in
            self.backdropView.isHidden = true
            self.cardView.isHidden = true
            self.ownerWindow?.isPanelPresented = false
            let prefs = PreferenceManager.shared.preferences
            self.orbButton.isHidden = !(prefs.tweakEnabled && prefs.showFloatingButton)
        }
    }

    // MARK: - Text, Photo & File Actions

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        sendTextTapped()
        return true
    }

    @objc private func sendTextTapped() {
        guard !isBusy else { return }
        let text = (inputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || attachedImageData != nil || attachedFile != nil else { return }

        inputField.text = ""
        view.endEditing(true)
        VietnameseSpeaker.shared.stop()

        let img = attachedImageData
        let imgName = attachedImageName
        let file = attachedFile
        clearAttachments()

        var displayPrompt = text
        if let imgName = imgName {
            displayPrompt = "[📷 \(imgName)] " + displayPrompt
        }
        if let file = file {
            displayPrompt = "[📄 \(file.name)] " + displayPrompt
        }
        appendLog(sender: "Bạn", text: displayPrompt.trimmingCharacters(in: .whitespaces), isUser: true)
        setBusy(true, status: "Đang hỏi AI...")

        DispatchQueue.global(qos: .userInitiated).async {
            let reply = SiriPlusEngine.runTextPrompt(text, imageData: img, fileAttachment: file)
            DispatchQueue.main.async {
                self.finishAIResponse(reply)
            }
        }
    }

    @objc private func pickPhotoTapped() {
        let sheet = UIAlertController(title: "Chọn ảnh gửi AI", message: nil, preferredStyle: .actionSheet)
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
                    self.setBusy(false, status: "Sẵn sàng")
                    if let latest = latest {
                        self.attachedImageData = latest.data
                        self.attachedImageName = latest.filename
                        self.updateAttachmentBanner()
                    } else {
                        self.appendLog(sender: "SiriPlus", text: "Không tìm thấy ảnh mới nhất trong /var/mobile/Media/DCIM.", isUser: false)
                    }
                }
            }
        })
        sheet.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = cardView
            pop.sourceRect = CGRect(x: cardView.bounds.midX, y: cardView.bounds.maxY - 40, width: 1, height: 1)
        }
        present(sheet, animated: true)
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
                    self.attachedImageData = jpeg
                    self.attachedImageName = "Ảnh đã chọn (\(jpeg.count / 1024) KB)"
                    self.updateAttachmentBanner()
                    self.setBusy(false, status: "Đã đính kèm ảnh • Nhập hoặc nhấn 🎙️ để hỏi")
                }
            }
        }
    }

    @objc private func pickFileTapped() {
        let types: [UTType] = [.pdf, .plainText, .text, .json, .commaSeparatedText, .data, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        setBusy(true, status: "Đang đọc tệp \(url.lastPathComponent)...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "heic", "webp"].contains(ext),
               let img = UIImage(contentsOfFile: url.path),
               let jpeg = SiriPlusFunctions.prepareImageJPEG(img) {
                DispatchQueue.main.async {
                    self.attachedImageData = jpeg
                    self.attachedImageName = url.lastPathComponent
                    self.updateAttachmentBanner()
                    self.setBusy(false, status: "Đã đính kèm ảnh • Nhập hoặc nhấn 🎙️ để hỏi")
                }
                return
            }

            let text = SiriPlusFunctions.readFileContent(at: url)
            DispatchQueue.main.async {
                self.attachedFile = (url.lastPathComponent, text)
                self.updateAttachmentBanner()
                self.setBusy(false, status: "Đã đọc tệp \(url.lastPathComponent) • Nhập hoặc nhấn 🎙️")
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
        if let imgName = attachedImageName { tags.append("📷 \(imgName)") }
        if let file = attachedFile { tags.append("📄 \(file.name)") }
        if tags.isEmpty {
            attachmentBar.isHidden = true
            attachmentLabel.text = ""
        } else {
            attachmentLabel.text = "Đính kèm: " + tags.joined(separator: " • ")
            attachmentBar.isHidden = false
        }
    }

    // MARK: - Vietnamese Voice Recording (Gemini Audio / Groq Whisper)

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

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("siriplus_voice.m4a")
        try? FileManager.default.removeItem(at: tempURL)

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: [])

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ]
            let recorder = try AVAudioRecorder(url: tempURL, settings: settings)
            guard recorder.record() else {
                statusLabel.text = "Không thể mở micro ghi âm."
                return
            }

            self.audioRecorder = recorder
            self.recordingURL = tempURL
            self.isRecording = true
            self.recordingSeconds = 0
            self.micButton.backgroundColor = .systemRed
            self.micButton.setImage(UIImage(systemName: "stop.fill"), for: .normal)
            self.statusLabel.text = "🔴 Đang nghe Tiếng Việt (0s)... Nhấn nút đỏ để gửi"

            self.recordingTimer?.invalidate()
            self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self = self, self.isRecording else { return }
                self.recordingSeconds += 1
                self.statusLabel.text = "🔴 Đang nghe Tiếng Việt (\(self.recordingSeconds)s)... Nhấn nút đỏ để gửi"
                if self.recordingSeconds >= 45 {
                    self.stopAndSendRecording()
                }
            }
        } catch {
            statusLabel.text = "Lỗi micro: \(error.localizedDescription)"
        }
    }

    private func cancelRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        micButton.backgroundColor = .systemBlue
        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
    }

    private func stopAndSendRecording() {
        guard isRecording else { return }
        let fileURL = recordingURL
        cancelRecording()

        guard let url = fileURL,
              let audioData = try? Data(contentsOf: url),
              audioData.count > 1000 else {
            statusLabel.text = "Đoạn ghi âm quá ngắn, hãy nói lại nhé."
            return
        }

        let img = attachedImageData
        let file = attachedFile
        clearAttachments()

        setBusy(true, status: "Đang nhận diện giọng Tiếng Việt & hỏi AI...")
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = SiriPlusEngine.runVietnameseVoice(audioData: audioData, imageData: img, fileAttachment: file)
            DispatchQueue.main.async {
                if let transcript = outcome.transcript {
                    self.appendLog(sender: "Bạn (🎙️)", text: transcript, isUser: true)
                } else {
                    self.appendLog(sender: "Bạn (🎙️)", text: "[Tin nhắn thoại Tiếng Việt]", isUser: true)
                }
                self.finishAIResponse(outcome.reply)
            }
        }
    }

    // MARK: - Helpers

    private func finishAIResponse(_ reply: String) {
        self.lastReplyText = reply
        self.appendLog(sender: "SiriPlus", text: reply, isUser: false)
        self.setBusy(false, status: "Sẵn sàng • Nhấn 🎙️ để nói Tiếng Việt")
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
        VietnameseSpeaker.shared.stop()
        transcriptLog.setAttributedString(NSAttributedString(string: ""))
        chatTextView.attributedText = transcriptLog
        appendLog(sender: "SiriPlus", text: "Đã xóa lịch sử trò chuyện.", isUser: false)
    }

    private func setBusy(_ busy: Bool, status: String) {
        isBusy = busy
        statusLabel.text = status
        sendButton.isEnabled = !busy
        micButton.isEnabled = !busy
    }

    private func appendLog(sender: String, text: String, isUser: Bool) {
        if transcriptLog.length > 0 {
            transcriptLog.append(NSAttributedString(string: "\n\n"))
        }
        let senderAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 14),
            .foregroundColor: isUser ? UIColor.systemBlue : UIColor.systemGreen
        ]
        let bodyAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 15),
            .foregroundColor: UIColor.label
        ]
        transcriptLog.append(NSAttributedString(string: "\(sender): ", attributes: senderAttr))
        transcriptLog.append(NSAttributedString(string: text, attributes: bodyAttr))
        chatTextView.attributedText = transcriptLog

        let bottom = NSRange(location: max(0, transcriptLog.length - 1), length: 1)
        chatTextView.scrollRangeToVisible(bottom)
    }
}
