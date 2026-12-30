import Foundation
import AVFoundation

final class VietnameseSpeaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = VietnameseSpeaker()

    // Live audio telemetry callbacks for the floating SiriPlus orb (0.0 ... 1.0)
    var onAudioLevelChanged: ((Float) -> Void)?
    var onSpeakingStateChanged: ((Bool) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let workerQueue = DispatchQueue(label: "com.uckermark.siriplus.tts", qos: .userInitiated)
    private let prefetchQueue = DispatchQueue(label: "com.uckermark.siriplus.tts.prefetch", qos: .userInitiated)
    private let lock = NSLock()

    private var audioPlayer: AVAudioPlayer?
    private var meterTimer: Timer?
    private var generation: Int = 0
    private var playbackSemaphore: DispatchSemaphore?
    private var isPlayingOnlineAudio: Bool = false

    var isCurrentlySpeaking: Bool {
        lock.lock()
        let activeOnline = isPlayingOnlineAudio
        lock.unlock()
        return activeOnline || synthesizer.isSpeaking
    }

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop() {
        lock.lock()
        generation += 1
        isPlayingOnlineAudio = false
        let sem = playbackSemaphore
        playbackSemaphore = nil
        lock.unlock()

        sem?.signal()

        DispatchQueue.main.async {
            self.meterTimer?.invalidate()
            self.meterTimer = nil
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            if let player = self.audioPlayer {
                player.stop()
                self.audioPlayer = nil
            }
            self.onAudioLevelChanged?(0.0)
            self.onSpeakingStateChanged?(false)
        }
    }

    func speak(_ rawText: String) {
        let cleaned = sanitizeForSpeech(rawText)
        guard !cleaned.isEmpty else { return }

        let settings = PreferenceManager.shared.preferences
        let engineMode = settings.ttsEngine
        let rate = Float(settings.speechRate)

        stop()

        lock.lock()
        let currentGen = generation
        lock.unlock()

        if engineMode == "iOS" {
            speakOfflineIOS(cleaned, rateMultiplier: rate)
            return
        }

        workerQueue.async {
            self.setOnlineSpeaking(true, generation: currentGen)
            defer {
                self.setOnlineSpeaking(false, generation: currentGen)
            }

            // 1. EverAI V2.0 Official API (exact voice "Thùy Trang" vi_female_thuytrang_mb — gentle, expressive, natural!)
            let everaiKey = settings.everaiApiKey
            if engineMode == "EverAI" && !everaiKey.isEmpty {
                if let mp3Data = self.fetchEverAITTS(
                    text: cleaned,
                    apiKey: everaiKey,
                    voiceCode: settings.everaiVoiceCode,
                    modelID: settings.everaiModel,
                    speedRate: Double(rate),
                    generation: currentGen
                ) {
                    guard self.isCurrent(currentGen) else { return }
                    if self.playViaAVAudioPlayer(data: mp3Data, rate: 1.0, generation: currentGen) {
                        self.deactivateAudioSession(generation: currentGen)
                        return
                    }
                }
            }

            // 2. FPT.AI Neural Vietnamese v5 (Ban Mai / Linh San / Mỹ An — 100k free chars/month)
            let fptKey = settings.fptApiKey
            if engineMode == "FPTNeural" && !fptKey.isEmpty {
                if let mp3Data = self.fetchFPTTTS(
                    text: cleaned,
                    apiKey: fptKey,
                    voice: settings.fptVoice,
                    rate: rate,
                    generation: currentGen
                ) {
                    guard self.isCurrent(currentGen) else { return }
                    if self.playViaAVAudioPlayer(data: mp3Data, rate: 1.0, generation: currentGen) {
                        self.deactivateAudioSession(generation: currentGen)
                        return
                    }
                }
            }

            // 3. Google Gemini 2.5 Studio Neural Female (Vindemiatrix / Sulafat / Aoede / Leda — free tier, real neural voice, zero pitch shift!)
            // Runs when selected OR as automatic high-quality neural fallback if EverAI/FPT key is unset and user has saved a Gemini key.
            let geminiKey = settings.apiKey(for: "Gemini")
            if (engineMode == "GeminiNeural" || engineMode == "EverAI" || engineMode == "FPTNeural") && !geminiKey.isEmpty {
                if let wavData = self.fetchGeminiNeuralFemaleTTS(
                    text: cleaned,
                    apiKey: geminiKey,
                    model: settings.geminiTTSModel,
                    voiceName: settings.geminiTTSVoice
                ) {
                    guard self.isCurrent(currentGen) else { return }
                    if self.playViaAVAudioPlayer(data: wavData, rate: rate, generation: currentGen) {
                        self.deactivateAudioSession(generation: currentGen)
                        return
                    }
                }
            }

            // 4. Clean Native Google Vietnamese Female Fallback (no pitch distortion, zero API key required)
            guard self.isCurrent(currentGen) else { return }
            let chunks = self.splitIntoSpeechChunks(cleaned, maxLength: 175)
            if !chunks.isEmpty && self.playChunksViaGoogleNative(chunks: chunks, rate: rate, generation: currentGen) {
                self.deactivateAudioSession(generation: currentGen)
                return
            }

            // 5. Offline iOS Vietnamese Fallback (Linh)
            if self.isCurrent(currentGen) {
                self.speakOfflineIOS(cleaned, rateMultiplier: rate)
            }
        }
    }

    // MARK: - 1. EverAI Official V2.0 REST API (Thùy Trang & Vietnamese Neural Voices)

    private func fetchEverAITTS(
        text: String,
        apiKey: String,
        voiceCode: String,
        modelID: String,
        speedRate: Double,
        generation expectedGen: Int
    ) -> Data? {
        guard let url = URL(string: "https://www.everai.vn/api/v1/tts") else { return nil }
        let roundedSpeed = (min(2.0, max(0.5, speedRate)) * 10.0).rounded() / 10.0
        let body: [String: Any] = [
            "input_text": text,
            "voice_code": voiceCode,
            "model_id": modelID,
            "audio_type": "mp3",
            "bitrate": 128,
            "speed_rate": roundedSpeed
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
        guard error == nil,
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let result = json["result"] as? [String: Any] else {
            NSLog("[SiriPlus] EverAI POST TTS failed")
            return nil
        }

        if let immediateLink = result["audio_link"] as? String, !immediateLink.isEmpty {
            return downloadAudioURL(immediateLink, timeout: 15)
        }

        guard let requestID = result["request_id"] as? String, !requestID.isEmpty,
              let pollURL = URL(string: "https://www.everai.vn/api/v1/tts/\(requestID)") else {
            return nil
        }

        // Poll GET /api/v1/tts/{request_id} smoothly until audio_link is ready (max ~15s)
        for _ in 0..<35 {
            guard isCurrent(expectedGen) else { return nil }
            Thread.sleep(forTimeInterval: 0.40)
            guard isCurrent(expectedGen) else { return nil }

            var pollReq = URLRequest(url: pollURL)
            pollReq.httpMethod = "GET"
            pollReq.timeoutInterval = 10
            pollReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

            let (pData, _, pErr) = URLSession.shared.synchronousDataTask(with: pollReq)
            guard pErr == nil,
                  let pData = pData,
                  let pJson = try? JSONSerialization.jsonObject(with: pData, options: []) as? [String: Any],
                  let pRes = pJson["result"] as? [String: Any] else {
                continue
            }

            let status = (pRes["status"] as? String ?? "").lowercased()
            if let link = pRes["audio_link"] as? String, !link.isEmpty,
               (status == "done" || status == "success" || status == "completed" || status.isEmpty) {
                return downloadAudioURL(link, timeout: 15)
            }
            if status == "failure" || status == "failed" || status == "error" {
                NSLog("[SiriPlus] EverAI synthesis failed for request %@", requestID)
                return nil
            }
        }
        return nil
    }

    // MARK: - 2. FPT.AI Neural Vietnamese TTS v5 (Ban Mai / Linh San / Mỹ An)

    private func fetchFPTTTS(
        text: String,
        apiKey: String,
        voice: String,
        rate: Float,
        generation expectedGen: Int
    ) -> Data? {
        guard text.count >= 3, let url = URL(string: "https://api.fpt.ai/hmi/tts/v5") else { return nil }
        // Map speechRate (0.8...1.5) to FPT speed (-3...+3)
        let fptSpeed = max(-3, min(3, Int(((rate - 1.0) * 6.0).rounded())))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue(apiKey, forHTTPHeaderField: "api_key")
        req.setValue(voice, forHTTPHeaderField: "voice")
        req.setValue(String(fptSpeed), forHTTPHeaderField: "speed")
        req.setValue("mp3", forHTTPHeaderField: "format")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.httpBody = text.data(using: .utf8)

        let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
        guard error == nil,
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let asyncLink = json["async"] as? String,
              !asyncLink.isEmpty else {
            NSLog("[SiriPlus] FPT.AI TTS request failed")
            return nil
        }

        // FPT.AI generates the MP3 asynchronously at the returned CDN URL within ~0.5–2s
        for _ in 0..<15 {
            guard isCurrent(expectedGen) else { return nil }
            Thread.sleep(forTimeInterval: 0.35)
            guard isCurrent(expectedGen) else { return nil }
            if let mp3 = downloadAudioURL(asyncLink, timeout: 10), mp3.count > 512 {
                return mp3
            }
        }
        return nil
    }

    private func downloadAudioURL(_ urlString: String, timeout: TimeInterval) -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
        guard error == nil,
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let data = data,
              data.count > 256 else {
            return nil
        }
        return data
    }

    // MARK: - 3. Google Gemini 2.5 Studio Neural Female TTS (Vindemiatrix / Sulafat / Aoede / Leda)

    private func fetchGeminiNeuralFemaleTTS(text: String, apiKey: String, model: String, voiceName: String) -> Data? {
        let validVoices: Set<String> = ["Vindemiatrix", "Sulafat", "Aoede", "Leda", "Kore", "Zephyr"]
        let safeVoice = validVoices.contains(voiceName) ? voiceName : "Vindemiatrix"
        let candidates = model == "gemini-2.5-flash-preview-tts"
            ? [model, "gemini-3.8-flash-tts"]
            : [model, "gemini-2.5-flash-preview-tts"]

        let prompt = "Đọc đoạn tiếng Việt sau bằng giọng nữ miền Bắc trẻ trung, nhẹ nhàng, ấm áp, truyền cảm, trôi chảy tự nhiên như đang trò chuyện gần gũi, ngắt nghỉ mềm mại theo dấu câu:\n\n\(text)"

        for candidateModel in candidates {
            let encodedModel = candidateModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidateModel
            let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
                continue
            }

            let body: [String: Any] = [
                "contents": [["parts": [["text": prompt]]]],
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": [
                            "prebuiltVoiceConfig": ["voiceName": safeVoice]
                        ]
                    ]
                ]
            ]

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 22
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

            let (data, response, error) = URLSession.shared.synchronousDataTask(with: request)
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                  let cands = json["candidates"] as? [[String: Any]],
                  let content = cands.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                continue
            }

            for part in parts {
                if let inlineData = part["inlineData"] as? [String: Any],
                   let b64 = inlineData["data"] as? String,
                   let rawAudio = Data(base64Encoded: b64),
                   rawAudio.count > 256 {
                    let mime = (inlineData["mimeType"] as? String ?? "").lowercased()
                    if mime.contains("wav") || rawAudio.prefix(4) == Data("RIFF".utf8) {
                        return rawAudio
                    }
                    let sampleRate = parseSampleRate(from: mime) ?? 24000
                    return wrapPCMAsWAV(pcmData: rawAudio, sampleRate: UInt32(sampleRate), channels: 1, bitsPerSample: 16)
                }
            }
        }
        return nil
    }

    private func parseSampleRate(from mime: String) -> Int? {
        guard let range = mime.range(of: "rate=") else { return nil }
        let digits = mime[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }

    private func wrapPCMAsWAV(pcmData: Data, sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16) -> Data {
        var wav = Data()
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) }
        }

        wav.append(Data("RIFF".utf8))
        appendLE(chunkSize)
        wav.append(Data("WAVE".utf8))
        wav.append(Data("fmt ".utf8))
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        wav.append(Data("data".utf8))
        appendLE(dataSize)
        wav.append(pcmData)
        return wav
    }

    // MARK: - 4. Native Google Vietnamese Fallback (Clean, Zero Pitch Shifting, Parallel Prefetch)

    private func playChunksViaGoogleNative(chunks: [String], rate: Float, generation expectedGen: Int) -> Bool {
        var nextChunkCache: Data? = fetchGoogleTTSChunk(chunks[0])
        var playedAny = false

        for idx in 0..<chunks.count {
            guard isCurrent(expectedGen) else { return playedAny }
            let currentData = nextChunkCache
            nextChunkCache = nil

            let prefetchGroup = DispatchGroup()
            var prefetchedData: Data? = nil
            if idx + 1 < chunks.count {
                let nextText = chunks[idx + 1]
                prefetchGroup.enter()
                prefetchQueue.async {
                    if self.isCurrent(expectedGen) {
                        prefetchedData = self.fetchGoogleTTSChunk(nextText)
                    }
                    prefetchGroup.leave()
                }
            }

            if let mp3Data = currentData {
                if playViaAVAudioPlayer(data: mp3Data, rate: rate, generation: expectedGen) {
                    playedAny = true
                }
            }

            if idx + 1 < chunks.count && isCurrent(expectedGen) {
                _ = prefetchGroup.wait(timeout: .now() + 8.0)
                nextChunkCache = prefetchedData
            }
        }
        return playedAny
    }

    private func fetchGoogleTTSChunk(_ text: String) -> Data? {
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        for client in ["gtx", "tw-ob"] {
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

    // MARK: - Native AVAudioPlayer Playback + 30 FPS Live Orb Metering

    private func playViaAVAudioPlayer(data: Data, rate: Float, generation expectedGen: Int) -> Bool {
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
                player.rate = min(1.5, max(0.75, rate))
                player.volume = 1.0
                player.isMeteringEnabled = true
                player.prepareToPlay()
                self.audioPlayer = player
                started = player.play()

                if started {
                    self.meterTimer?.invalidate()
                    self.meterTimer = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] _ in
                        guard let self = self, let p = self.audioPlayer, p.isPlaying else { return }
                        p.updateMeters()
                        let db = p.averagePower(forChannel: 0)
                        let norm = max(0.0, min(1.0, (db + 42.0) / 36.0))
                        self.onAudioLevelChanged?(norm)
                    }
                }
            } catch {
                NSLog("[SiriPlus] AVAudioPlayer error: %@", error.localizedDescription)
                started = false
            }
        }

        if started {
            _ = sem.wait(timeout: .now() + 90.0)
        }

        DispatchQueue.main.async {
            if self.isCurrent(expectedGen) {
                self.meterTimer?.invalidate()
                self.meterTimer = nil
                self.audioPlayer?.stop()
                self.audioPlayer = nil
                self.onAudioLevelChanged?(0.0)
            }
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

    // MARK: - 5. Offline iOS Vietnamese Fallback (Linh)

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
            let scaledRate = AVSpeechUtteranceDefaultSpeechRate * min(1.25, max(0.75, rateMultiplier))
            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, scaledRate))
            utterance.pitchMultiplier = 1.0
            utterance.volume = 1.0

            self.onSpeakingStateChanged?(true)
            self.meterTimer?.invalidate()
            self.meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, self.synthesizer.isSpeaking else { return }
                self.onAudioLevelChanged?(Float.random(in: 0.20...0.82))
            }

            self.synthesizer.speak(utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        meterTimer?.invalidate()
        meterTimer = nil
        onAudioLevelChanged?(0.0)
        onSpeakingStateChanged?(false)
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        meterTimer?.invalidate()
        meterTimer = nil
        onAudioLevelChanged?(0.0)
        onSpeakingStateChanged?(false)
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - Helpers

    private func setOnlineSpeaking(_ speaking: Bool, generation expectedGen: Int) {
        var shouldNotify = false
        lock.lock()
        if generation == expectedGen {
            isPlayingOnlineAudio = speaking
            shouldNotify = true
        }
        lock.unlock()
        guard shouldNotify else { return }
        DispatchQueue.main.async {
            guard self.isCurrent(expectedGen) else { return }
            self.onSpeakingStateChanged?(speaking)
            if !speaking {
                self.onAudioLevelChanged?(0.0)
            }
        }
    }

    private func deactivateAudioSession(generation expectedGen: Int) {
        DispatchQueue.main.async {
            guard self.isCurrent(expectedGen) else { return }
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
        while s.contains("\n\n") {
            s = s.replacingOccurrences(of: "\n\n", with: ". ")
        }
        s = s.replacingOccurrences(of: "\n", with: ". ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func splitIntoSpeechChunks(_ text: String, maxLength: Int) -> [String] {
        let separators = CharacterSet(charactersIn: ".!?")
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
                let clauses = sentence.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                var part = ""
                for clause in clauses where !clause.isEmpty {
                    if clause.count <= maxLength {
                        if part.isEmpty {
                            part = clause
                        } else if part.count + 2 + clause.count <= maxLength {
                            part += ", " + clause
                        } else {
                            chunks.append(part)
                            part = clause
                        }
                    } else {
                        if !part.isEmpty {
                            chunks.append(part)
                            part = ""
                        }
                        let words = clause.split(separator: " ")
                        var wpart = ""
                        for w in words {
                            let ws = String(w)
                            if wpart.isEmpty {
                                wpart = ws
                            } else if wpart.count + 1 + ws.count <= maxLength {
                                wpart += " " + ws
                            } else {
                                chunks.append(wpart)
                                wpart = ws
                            }
                        }
                        if !wpart.isEmpty { chunks.append(wpart) }
                    }
                }
                if !part.isEmpty { chunks.append(part) }
            }
        }
        if !buffer.isEmpty { chunks.append(buffer) }
        return chunks
    }
}
