import Foundation
import AVFoundation

final class VietnameseSpeaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = VietnameseSpeaker()

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private let workerQueue = DispatchQueue(label: "com.uckermark.siriplus.tts", qos: .userInitiated)
    private let lock = NSLock()
    private var generation: Int = 0
    private var playbackSemaphore: DispatchSemaphore?
    private var isPlayingGoogleTTS: Bool = false

    var isCurrentlySpeaking: Bool {
        lock.lock()
        let activeGoogle = isPlayingGoogleTTS
        lock.unlock()
        return activeGoogle || synthesizer.isSpeaking
    }

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop() {
        lock.lock()
        generation += 1
        isPlayingGoogleTTS = false
        let sem = playbackSemaphore
        playbackSemaphore = nil
        lock.unlock()

        sem?.signal()

        DispatchQueue.main.async {
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            if let player = self.audioPlayer {
                player.stop()
                self.audioPlayer = nil
            }
        }
    }

    func speak(_ rawText: String) {
        let cleaned = sanitizeForSpeech(rawText)
        guard !cleaned.isEmpty else { return }

        let settings = PreferenceManager.shared.preferences
        let engine = settings.ttsEngine
        let rate = Float(settings.speechRate)

        stop()

        lock.lock()
        let currentGen = generation
        lock.unlock()

        if engine == "iOS" {
            speakOfflineIOS(cleaned, rateMultiplier: rate)
            return
        }

        // Default: Natural Vietnamese Google TTS (free, zero API key) with automatic offline iOS fallback
        workerQueue.async {
            self.lock.lock()
            self.isPlayingGoogleTTS = true
            self.lock.unlock()

            defer {
                self.lock.lock()
                if self.generation == currentGen {
                    self.isPlayingGoogleTTS = false
                }
                self.lock.unlock()
            }

            let chunks = self.splitIntoSpeechChunks(cleaned, maxLength: 170)
            var playedAnyGoogleChunk = false

            for chunk in chunks {
                guard self.isCurrent(currentGen) else { return }
                if let mp3Data = self.fetchGoogleTTSChunk(chunk) {
                    guard self.isCurrent(currentGen) else { return }
                    if self.playMP3Synchronously(mp3Data, rate: rate, generation: currentGen) {
                        playedAnyGoogleChunk = true
                    }
                } else if !playedAnyGoogleChunk {
                    // Offline or network blocked -> seamlessly fall back to built-in iOS Vietnamese voice
                    self.speakOfflineIOS(cleaned, rateMultiplier: rate)
                    return
                }
            }

            if self.isCurrent(currentGen) {
                self.deactivateAudioSession()
            }
        }
    }

    // MARK: - Google Natural Vietnamese TTS

    private func fetchGoogleTTSChunk(_ text: String) -> Data? {
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        let clients = ["gtx", "tw-ob"]
        for client in clients {
            let urlStr = "https://translate.googleapis.com/translate_tts?ie=UTF-8&tl=vi&client=\(client)&q=\(encoded)"
            guard let url = URL(string: urlStr) else { continue }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 10
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 15_8 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response, error) = URLSession.shared.synchronousDataTask(with: request)
            if error == nil,
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let data = data,
               data.count > 256 {
                return data
            }
        }
        return nil
    }

    private func playMP3Synchronously(_ data: Data, rate: Float, generation expectedGen: Int) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var started = false

        lock.lock()
        guard self.generation == expectedGen else {
            lock.unlock()
            return false
        }
        self.playbackSemaphore = sem
        lock.unlock()

        DispatchQueue.main.sync {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
                try session.setActive(true, options: [])

                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                player.enableRate = true
                player.rate = min(1.5, max(0.8, rate))
                player.volume = 1.0
                player.prepareToPlay()
                self.audioPlayer = player
                started = player.play()
            } catch {
                NSLog("[SiriPlus] Google TTS playback error: %@", error.localizedDescription)
                started = false
            }
        }

        if started {
            _ = sem.wait(timeout: .now() + 30.0)
        }

        lock.lock()
        if self.playbackSemaphore === sem {
            self.playbackSemaphore = nil
        }
        lock.unlock()

        return started
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        lock.lock()
        let sem = playbackSemaphore
        playbackSemaphore = nil
        lock.unlock()
        sem?.signal()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        lock.lock()
        let sem = playbackSemaphore
        playbackSemaphore = nil
        lock.unlock()
        sem?.signal()
    }

    // MARK: - Offline iOS Vietnamese Fallback (Linh)

    private func speakOfflineIOS(_ text: String, rateMultiplier: Float) {
        DispatchQueue.main.async {
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }

            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
            try? session.setActive(true, options: [])

            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = self.preferredVietnameseVoice()
            let scaledRate = AVSpeechUtteranceDefaultSpeechRate * min(1.35, max(0.75, rateMultiplier))
            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, scaledRate))
            utterance.pitchMultiplier = 1.0
            utterance.volume = 1.0

            self.synthesizer.speak(utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        deactivateAudioSession()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        deactivateAudioSession()
    }

    private func deactivateAudioSession() {
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func isCurrent(_ expected: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expected
    }

    private func preferredVietnameseVoice() -> AVSpeechSynthesisVoice? {
        let viVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("vi")
        }
        if let enhanced = viVoices.first(where: { $0.quality == .enhanced }) {
            return enhanced
        }
        if let linh = viVoices.first(where: { $0.name.lowercased().contains("linh") }) {
            return linh
        }
        return viVoices.first ?? AVSpeechSynthesisVoice(language: "vi-VN")
    }

    private func sanitizeForSpeech(_ text: String) -> String {
        var s = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "#", with: "")
        // Collapse repeated whitespace/newlines so pauses stay natural
        while s.contains("\n\n") {
            s = s.replacingOccurrences(of: "\n\n", with: ". ")
        }
        s = s.replacingOccurrences(of: "\n", with: ". ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func splitIntoSpeechChunks(_ text: String, maxLength: Int) -> [String] {
        let separators = CharacterSet(charactersIn: ".!?;")
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if String(ch).rangeOfCharacter(from: separators) != nil {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }

        var chunks: [String] = []
        var buffer = ""
        for sentence in sentences {
            if sentence.count <= maxLength {
                if buffer.isEmpty {
                    buffer = sentence
                } else if buffer.count + 1 + sentence.count <= maxLength {
                    buffer += " " + sentence
                } else {
                    chunks.append(buffer)
                    buffer = sentence
                }
            } else {
                if !buffer.isEmpty {
                    chunks.append(buffer)
                    buffer = ""
                }
                // Split long sentence by comma or spaces
                let words = sentence.split(separator: " ")
                var part = ""
                for w in words {
                    let ws = String(w)
                    if part.isEmpty {
                        part = ws
                    } else if part.count + 1 + ws.count <= maxLength {
                        part += " " + ws
                    } else {
                        chunks.append(part)
                        part = ws
                    }
                }
                if !part.isEmpty { chunks.append(part) }
            }
        }
        if !buffer.isEmpty { chunks.append(buffer) }
        return chunks
    }
}
