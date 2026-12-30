import Foundation
import AVFoundation
import SiriPlusC

final class VietnameseSpeaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = VietnameseSpeaker()

    // Live audio & status telemetry callbacks for the floating SiriPlus orb and status bar
    var onAudioLevelChanged: ((Float) -> Void)?
    var onSpeakingStateChanged: ((Bool) -> Void)?
    var onTTSStatusChanged: ((String) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let workerQueue = DispatchQueue(label: "com.uckermark.siriplus.tts", qos: .userInitiated)
    private let prefetchQueue = DispatchQueue(label: "com.uckermark.siriplus.tts.prefetch", qos: .userInitiated)
    private let lock = NSLock()

    private var audioPlayer: AVAudioPlayer?
    private var activeTempAudioURL: URL?
    private var activeGeminiStreamer: GeminiSSEAudioStreamer?
    private var meterTimer: Timer?
    private var generation: Int = 0
    private var playbackSemaphore: DispatchSemaphore?
    private var isPlayingOnlineAudio: Bool = false
    private var discoveredGeminiTTSModel: String?
    private let geminiModelCacheURL: URL

    var isCurrentlySpeaking: Bool {
        lock.lock()
        let activeOnline = isPlayingOnlineAudio
        lock.unlock()
        return activeOnline || synthesizer.isSpeaking
    }

    private override init() {
        let dirPath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusData")
        self.geminiModelCacheURL = URL(fileURLWithPath: dirPath, isDirectory: true).appendingPathComponent("gemini_tts_model.txt")
        super.init()
        synthesizer.delegate = self
        if let saved = try? String(contentsOf: geminiModelCacheURL, encoding: .utf8) {
            let trimmed = saved.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                self.discoveredGeminiTTSModel = trimmed
            }
        }
    }

    func stop() {
        lock.lock()
        generation += 1
        isPlayingOnlineAudio = false
        let sem = playbackSemaphore
        playbackSemaphore = nil
        let streamer = activeGeminiStreamer
        activeGeminiStreamer = nil
        lock.unlock()

        streamer?.cancel()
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
            if let tmp = self.activeTempAudioURL {
                try? FileManager.default.removeItem(at: tmp)
                self.activeTempAudioURL = nil
            }
            self.onAudioLevelChanged?(0.0)
            self.onSpeakingStateChanged?(false)
        }
    }

    func speak(_ rawText: String) {
        let cleaned = sanitizeForSpeech(rawText)
        guard !cleaned.isEmpty else {
            DispatchQueue.main.async {
                self.onSpeakingStateChanged?(false)
            }
            return
        }

        // Always reload preferences directly from disk so newly pasted TTS API keys take effect immediately!
        PreferenceManager.shared.updatePreferences()
        let settings = PreferenceManager.shared.preferences
        let engineMode = settings.ttsEngine
        let rate = Float(settings.speechRate)

        stop()

        lock.lock()
        let currentGen = generation
        lock.unlock()

        if engineMode == "iOS" {
            reportTTSStatus("Đang dùng giọng iOS Ngoại tuyến (Linh)")
            speakOfflineIOS(cleaned, rateMultiplier: rate)
            return
        }

        workerQueue.async {
            defer {
                self.setOnlineSpeaking(false, generation: currentGen)
            }

            var fallbackReason: String? = nil

            // 1. EverAI Official V2.0 API (Thùy Trang vi_female_thuytrang_mb)
            if engineMode == "EverAI" {
                let everaiKey = settings.everaiApiKey
                if everaiKey.isEmpty {
                    fallbackReason = "EverAI: Chưa dán EverAI API Key"
                } else {
                    let result = self.fetchEverAITTS(
                        text: cleaned,
                        apiKey: everaiKey,
                        voiceCode: settings.everaiVoiceCode,
                        modelID: settings.everaiModel,
                        speedRate: Double(rate),
                        generation: currentGen
                    )
                    if let mp3Data = result.data {
                        guard self.isCurrent(currentGen) else { return }
                        self.reportTTSStatus("EverAI (\(settings.everaiVoiceCode)): Hoạt động tốt")
                        if self.playViaAVAudioPlayer(data: mp3Data, fileExt: "mp3", rate: 1.0, generation: currentGen) {
                            self.deactivateAudioSession(generation: currentGen)
                            return
                        }
                        fallbackReason = "EverAI: Không phát được tệp MP3 trả về"
                    } else {
                        fallbackReason = result.error ?? "EverAI: Lỗi kết nối API"
                    }
                }
            }

            // 2. FPT.AI Neural Vietnamese v5 (Ban Mai / Linh San / Mỹ An)
            if engineMode == "FPTNeural" {
                let fptKey = settings.fptApiKey
                if fptKey.isEmpty {
                    fallbackReason = "FPT.AI: Chưa dán FPT.AI API Key"
                } else {
                    let result = self.fetchFPTTTS(
                        text: cleaned,
                        apiKey: fptKey,
                        voice: settings.fptVoice,
                        rate: rate,
                        generation: currentGen
                    )
                    if let mp3Data = result.data {
                        guard self.isCurrent(currentGen) else { return }
                        self.reportTTSStatus("FPT.AI (\(settings.fptVoice)): Hoạt động tốt")
                        if self.playViaAVAudioPlayer(data: mp3Data, fileExt: "mp3", rate: 1.0, generation: currentGen) {
                            self.deactivateAudioSession(generation: currentGen)
                            return
                        }
                        fallbackReason = "FPT.AI: Không phát được tệp MP3 trả về"
                    } else {
                        fallbackReason = result.error ?? "FPT.AI: Lỗi kết nối API"
                    }
                }
            }

            // 3. Google Gemini Studio Neural Female (Real-Time SSE PCM Streaming + First-Sentence Parallel Prefetch)
            if engineMode == "GeminiNeural" {
                let geminiKey = settings.apiKey(for: "Gemini")
                if geminiKey.isEmpty {
                    fallbackReason = "Gemini Neural: Chưa dán Gemini API Key"
                } else {
                    let outcome = self.speakViaGeminiNeuralFast(
                        text: cleaned,
                        apiKey: geminiKey,
                        configuredModel: settings.geminiTTSModel,
                        voiceName: settings.geminiTTSVoice,
                        rate: rate,
                        generation: currentGen
                    )
                    if outcome.played {
                        self.deactivateAudioSession(generation: currentGen)
                        return
                    }
                    fallbackReason = outcome.error ?? "Gemini Neural: Lỗi gọi API"
                }
            }

            // 3b. Custom Free / Self-Hosted TTS Server (OpenAI /v1/audio/speech compatible: VieNeu-TTS, Piper, HuggingFace)
            if engineMode == "CustomTTS" {
                let customURL = settings.customTTSUrl
                if customURL.isEmpty {
                    fallbackReason = "Custom TTS: Chưa nhập đường dẫn máy chủ TTS"
                } else {
                    let result = self.fetchCustomOpenAITTS(
                        text: cleaned,
                        endpointURL: customURL,
                        voice: settings.customTTSVoice,
                        apiKey: settings.customTTSApiKey,
                        rate: rate
                    )
                    if let audioData = result.data {
                        guard self.isCurrent(currentGen) else { return }
                        self.reportTTSStatus("Custom TTS (\(settings.customTTSVoice)): Hoạt động tốt")
                        let ext = (audioData.prefix(4) == Data("RIFF".utf8)) ? "wav" : "mp3"
                        if self.playViaAVAudioPlayer(data: audioData, fileExt: ext, rate: 1.0, generation: currentGen) {
                            self.deactivateAudioSession(generation: currentGen)
                            return
                        }
                        fallbackReason = "Custom TTS: Không phát được tệp âm thanh trả về"
                    } else {
                        fallbackReason = result.error ?? "Custom TTS: Lỗi kết nối máy chủ"
                    }
                }
            }

            // Report exact reason if an API voice had to fall back to Google Native
            if let reason = fallbackReason {
                NSLog("[SiriPlus] TTS fallback -> Google Native (%@)", reason)
                self.reportTTSStatus("\(reason) → tạm dùng Google")
            } else if engineMode == "Google" {
                self.reportTTSStatus("Google Tiếng Việt (Nguyên bản)")
            }

            // 4. Clean Native Google Vietnamese Fallback (zero API key required, zero pitch distortion)
            guard self.isCurrent(currentGen) else { return }
            let chunks = self.splitIntoSpeechChunks(cleaned, maxLength: 175)
            if !chunks.isEmpty && self.playChunksViaGoogleNative(chunks: chunks, rate: rate, generation: currentGen) {
                self.deactivateAudioSession(generation: currentGen)
                return
            }

            // 5. Offline iOS Vietnamese Fallback (Linh)
            if self.isCurrent(currentGen) {
                self.reportTTSStatus("Mất mạng → dùng giọng iOS (Linh)")
                self.speakOfflineIOS(cleaned, rateMultiplier: rate)
            }
        }
    }

    // MARK: - Live Diagnostic Status (Readable in Both Panel and Settings)

    private func reportTTSStatus(_ status: String) {
        let dirPath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusData")
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let statusURL = dirURL.appendingPathComponent("tts_status.txt")
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let stamped = "[\(fmt.string(from: Date()))] \(status)"
        try? stamped.write(to: statusURL, atomically: true, encoding: .utf8)
        DispatchQueue.main.async {
            self.onTTSStatusChanged?(status)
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
    ) -> (data: Data?, error: String?) {
        guard let url = URL(string: "https://www.everai.vn/api/v1/tts") else {
            return (nil, "EverAI: URL không hợp lệ")
        }
        let roundedSpeed = (min(2.0, max(0.5, speedRate)) * 10.0).rounded() / 10.0
        let modelAttempts: [String?] = [modelID, nil]
        var lastError = "EverAI: Không nhận được phản hồi"

        for candidateModel in modelAttempts {
            guard isCurrent(expectedGen) else { return (nil, nil) }

            var body: [String: Any] = [
                "response_type": "indirect",
                "input_text": text,
                "voice_code": voiceCode,
                "audio_type": "mp3",
                "bitrate": 128,
                "speed_rate": roundedSpeed,
                "pitch_rate": 1.0
            ]
            if let m = candidateModel, !m.isEmpty {
                body["model_id"] = m
            }

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 20
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

            let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
            if let error = error {
                return (nil, "EverAI lỗi mạng: \(error.localizedDescription)")
            }
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
                lastError = "EverAI lỗi HTTP \(httpCode)"
                continue
            }

            // EverAI returns HTTP 200 with status=0 on errors!
            let apiStatus = json["status"] as? Int ?? 1
            if apiStatus == 0 {
                let errMsg = (json["error_message"] as? String) ?? "Mã lỗi \(json["error_code"] ?? httpCode)"
                lastError = "EverAI lỗi: \(errMsg)"
                // Retry once without model_id ONLY if error could be model-related; otherwise fail fast (e.g. Invalid API key)
                let low = errMsg.lowercased()
                if low.contains("model") && candidateModel != nil {
                    continue
                }
                return (nil, lastError)
            }

            guard let result = json["result"] as? [String: Any] else {
                lastError = "EverAI: Thiếu dữ liệu result"
                continue
            }

            if let immediateLink = result["audio_link"] as? String, !immediateLink.isEmpty {
                if let audio = downloadEverAIAudio(immediateLink, apiKey: apiKey) {
                    return (audio, nil)
                }
                return (nil, "EverAI: Không tải được tệp âm thanh")
            }

            guard let requestID = result["request_id"] as? String, !requestID.isEmpty,
                  let pollURL = URL(string: "https://www.everai.vn/api/v1/tts/\(requestID)") else {
                return (nil, "EverAI: Không nhận được request_id")
            }

            // Poll GET /api/v1/tts/{request_id} smoothly until audio_link is ready (max ~18s)
            for _ in 0..<45 {
                guard isCurrent(expectedGen) else { return (nil, nil) }
                Thread.sleep(forTimeInterval: 0.40)
                guard isCurrent(expectedGen) else { return (nil, nil) }

                var pollReq = URLRequest(url: pollURL)
                pollReq.httpMethod = "GET"
                pollReq.timeoutInterval = 10
                pollReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

                let (pData, _, pErr) = URLSession.shared.synchronousDataTask(with: pollReq)
                guard pErr == nil,
                      let pData = pData,
                      let pJson = try? JSONSerialization.jsonObject(with: pData, options: []) as? [String: Any] else {
                    continue
                }
                if (pJson["status"] as? Int ?? 1) == 0 {
                    let msg = (pJson["error_message"] as? String) ?? "Lỗi kiểm tra trạng thái"
                    return (nil, "EverAI lỗi: \(msg)")
                }
                guard let pRes = pJson["result"] as? [String: Any] else { continue }
                let status = (pRes["status"] as? String ?? "").lowercased()
                if let link = pRes["audio_link"] as? String, !link.isEmpty,
                   (status == "done" || status == "success" || status == "completed" || status.isEmpty) {
                    if let audio = downloadEverAIAudio(link, apiKey: apiKey) {
                        return (audio, nil)
                    }
                    return (nil, "EverAI: Lỗi tải audio_link")
                }
                if status == "failure" || status == "failed" || status == "error" {
                    return (nil, "EverAI: Tổng hợp giọng đọc thất bại")
                }
            }
            return (nil, "EverAI: Quá thời gian chờ tạo âm thanh")
        }
        return (nil, lastError)
    }

    private func downloadEverAIAudio(_ rawLink: String, apiKey: String) -> Data? {
        let fullURLStr = rawLink.hasPrefix("http") ? rawLink : ("https://www.everai.vn" + (rawLink.hasPrefix("/") ? rawLink : "/\(rawLink)"))
        if let direct = downloadAudioURL(fullURLStr, timeout: 15, bearerToken: nil) {
            return direct
        }
        return downloadAudioURL(fullURLStr, timeout: 15, bearerToken: apiKey)
    }

    // MARK: - 2. FPT.AI Neural Vietnamese TTS v5 (Ban Mai / Linh San / Mỹ An)

    private func fetchFPTTTS(
        text: String,
        apiKey: String,
        voice: String,
        rate: Float,
        generation expectedGen: Int
    ) -> (data: Data?, error: String?) {
        guard text.count >= 3, let url = URL(string: "https://api.fpt.ai/hmi/tts/v5") else {
            return (nil, "FPT.AI: Văn bản quá ngắn")
        }
        let fptSpeed = max(-3, min(3, Int(((rate - 1.0) * 6.0).rounded())))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "api_key")
        req.setValue(voice, forHTTPHeaderField: "voice")
        req.setValue(String(fptSpeed), forHTTPHeaderField: "speed")
        req.setValue("mp3", forHTTPHeaderField: "format")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.httpBody = text.data(using: .utf8)

        let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
        if let error = error {
            return (nil, "FPT.AI lỗi mạng: \(error.localizedDescription)")
        }
        let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return (nil, "FPT.AI lỗi HTTP \(httpCode)")
        }

        if let errNum = json["error"] as? Int, errNum != 0 {
            let msg = (json["message"] as? String) ?? "Mã lỗi \(errNum)"
            return (nil, "FPT.AI lỗi: \(msg)")
        }
        if httpCode != 200 {
            let msg = (json["message"] as? String) ?? "HTTP \(httpCode)"
            return (nil, "FPT.AI lỗi: \(msg)")
        }

        guard let asyncLink = json["async"] as? String, !asyncLink.isEmpty else {
            return (nil, "FPT.AI: Không có đường dẫn âm thanh")
        }

        for _ in 0..<22 {
            guard isCurrent(expectedGen) else { return (nil, nil) }
            Thread.sleep(forTimeInterval: 0.35)
            guard isCurrent(expectedGen) else { return (nil, nil) }
            if let mp3 = downloadAudioURL(asyncLink, timeout: 10, bearerToken: nil), mp3.count > 512 {
                return (mp3, nil)
            }
        }
        return (nil, "FPT.AI: Hết thời gian chờ tệp âm thanh")
    }

    private func downloadAudioURL(_ urlString: String, timeout: TimeInterval, bearerToken: String?) -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        if let token = bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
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

    // MARK: - 3. Google Gemini Studio Neural Female TTS (Real-Time SSE Streaming + First-Sentence Prefetch + Persisted Fast Model)

    private func cacheWorkingGeminiTTSModel(_ model: String) {
        lock.lock()
        discoveredGeminiTTSModel = model
        lock.unlock()
        let dir = geminiModelCacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? model.write(to: geminiModelCacheURL, atomically: true, encoding: .utf8)
    }

    private func orderedGeminiTTSCandidates(configuredModel: String) -> [String] {
        var candidates: [String] = []
        lock.lock()
        let cached = discoveredGeminiTTSModel
        lock.unlock()
        for m in [
            cached,
            "gemini-3.8-flash-lite-tts",
            configuredModel,
            "gemini-3.8-flash-tts",
            "gemini-2.5-flash-tts",
            "gemini-2.5-flash-preview-tts",
            "gemini-3.1-flash-tts-preview"
        ] {
            if let m = m, !m.isEmpty, !candidates.contains(m) {
                candidates.append(m)
            }
        }
        return candidates
    }

    /// Splits text for minimal Time-To-First-Audio: first chunk is a single quick sentence (<= 115 chars),
    /// remaining text is grouped into larger 260-char chunks prefetched in parallel while chunk 0 plays!
    private func splitForFastGeminiTTS(_ text: String) -> [String] {
        guard text.count > 135 else { return [text] }
        let rawSentences = splitIntoSpeechChunks(text, maxLength: 115)
        guard let first = rawSentences.first else { return [text] }
        if rawSentences.count == 1 { return [first] }

        var result = [first]
        var buffer = ""
        for s in rawSentences.dropFirst() {
            if buffer.isEmpty {
                buffer = s
            } else if buffer.count + 1 + s.count <= 260 {
                buffer += " " + s
            } else {
                result.append(buffer)
                buffer = s
            }
        }
        if !buffer.isEmpty {
            result.append(buffer)
        }
        return result
    }

    private func speakViaGeminiNeuralFast(
        text: String,
        apiKey: String,
        configuredModel: String,
        voiceName: String,
        rate: Float,
        generation expectedGen: Int
    ) -> (played: Bool, error: String?) {
        let validVoices: Set<String> = ["Vindemiatrix", "Sulafat", "Aoede", "Leda", "Kore", "Zephyr"]
        let safeVoice = validVoices.contains(voiceName) ? voiceName : "Vindemiatrix"
        let chunks = splitForFastGeminiTTS(text)
        guard let firstChunk = chunks.first else { return (false, nil) }

        var candidates = orderedGeminiTTSCandidates(configuredModel: configuredModel)
        var workingModel: String? = nil
        var lastError = "Gemini Neural: Không gọi được mô hình TTS"
        var sawOnlyModelNotFound = true

        // Prefetch group for chunk #1 kicked off the millisecond chunk #0 starts playing!
        let nextPrefetchGroup = DispatchGroup()
        var prefetchedSecond: Data? = nil
        var startedPrefetchForSecond = false

        func triggerSecondChunkPrefetch(using model: String) {
            guard chunks.count > 1, !startedPrefetchForSecond, isCurrent(expectedGen) else { return }
            startedPrefetchForSecond = true
            let secondText = chunks[1]
            nextPrefetchGroup.enter()
            prefetchQueue.async {
                if self.isCurrent(expectedGen) {
                    let res = self.fetchSingleGeminiTTSChunk(text: secondText, apiKey: apiKey, model: model, voiceName: safeVoice)
                    prefetchedSecond = res.data
                }
                nextPrefetchGroup.leave()
            }
        }

        func streamChunkZero(with candidateModel: String) -> (played: Bool, httpCode: Int, errMsg: String?) {
            guard isCurrent(expectedGen) else { return (false, 0, nil) }
            let streamer = GeminiSSEAudioStreamer(
                text: firstChunk,
                apiKey: apiKey,
                model: candidateModel,
                voiceName: safeVoice,
                rate: rate,
                onFirstAudio: { [weak self] in
                    guard let self = self, self.isCurrent(expectedGen) else { return }
                    self.cacheWorkingGeminiTTSModel(candidateModel)
                    self.reportTTSStatus("Gemini Neural (\(safeVoice) • \(candidateModel)): Hoạt động tốt")
                    self.setOnlineSpeaking(true, generation: expectedGen)
                    triggerSecondChunkPrefetch(using: candidateModel)
                },
                onLevel: { [weak self] level in
                    guard let self = self, self.isCurrent(expectedGen) else { return }
                    DispatchQueue.main.async {
                        self.onAudioLevelChanged?(level)
                    }
                }
            )
            lock.lock()
            if generation != expectedGen {
                lock.unlock()
                return (false, 0, nil)
            }
            activeGeminiStreamer = streamer
            lock.unlock()

            let res = streamer.runSynchronously()

            lock.lock()
            if activeGeminiStreamer === streamer {
                activeGeminiStreamer = nil
            }
            lock.unlock()

            if res.playedPCM {
                return (true, 200, nil)
            }
            if let fallbackAudio = res.containerAudio, isCurrent(expectedGen) {
                cacheWorkingGeminiTTSModel(candidateModel)
                reportTTSStatus("Gemini Neural (\(safeVoice) • \(candidateModel)): Hoạt động tốt")
                triggerSecondChunkPrefetch(using: candidateModel)
                let ext = (fallbackAudio.prefix(4) == Data("RIFF".utf8)) ? "wav" : "mp3"
                if playViaAVAudioPlayer(data: fallbackAudio, fileExt: ext, rate: rate, generation: expectedGen) {
                    return (true, 200, nil)
                }
            }
            return (false, res.httpCode, res.error)
        }

        // 1. Stream chunk #0 directly over SSE so first syllable plays ASAP (~1-2.5s!)
        for candidate in candidates {
            guard isCurrent(expectedGen) else { return (false, nil) }
            let attempt = streamChunkZero(with: candidate)
            if attempt.played {
                workingModel = candidate
                break
            }
            if let msg = attempt.errMsg {
                lastError = "Gemini TTS (\(candidate)): \(msg)"
            }
            if attempt.httpCode == 401 || attempt.httpCode == 403 || attempt.httpCode == 429 {
                return (false, lastError)
            }
            if attempt.httpCode != 404 && attempt.httpCode != 400 {
                sawOnlyModelNotFound = false
            }
        }

        // Auto-discover live TTS models if presets returned 404 (prioritizing any 'lite' TTS model!)
        if workingModel == nil && sawOnlyModelNotFound && isCurrent(expectedGen) {
            let discoveredList = discoverLiveGeminiTTSModels(apiKey: apiKey)
            for discovered in discoveredList where !candidates.contains(discovered) {
                guard isCurrent(expectedGen) else { return (false, nil) }
                candidates.append(discovered)
                let attempt = streamChunkZero(with: discovered)
                if attempt.played {
                    workingModel = discovered
                    break
                }
                if let msg = attempt.errMsg {
                    lastError = "Gemini TTS (\(discovered)): \(msg)"
                }
                if attempt.httpCode == 401 || attempt.httpCode == 403 || attempt.httpCode == 429 {
                    return (false, lastError)
                }
            }
        }

        guard let activeModel = workingModel else {
            return (false, lastError)
        }

        // 2. Seamlessly play remaining prefetched chunks (with parallel lookahead for chunks 2, 3...)
        if chunks.count > 1 && isCurrent(expectedGen) {
            _ = nextPrefetchGroup.wait(timeout: .now() + 18.0)
            var currentAudio: Data? = prefetchedSecond
            for idx in 1..<chunks.count {
                guard isCurrent(expectedGen) else { return (true, nil) }
                let audioToPlay = currentAudio
                currentAudio = nil

                let lookaheadGroup = DispatchGroup()
                var lookaheadData: Data? = nil
                if idx + 1 < chunks.count {
                    let nextText = chunks[idx + 1]
                    lookaheadGroup.enter()
                    prefetchQueue.async {
                        if self.isCurrent(expectedGen) {
                            lookaheadData = self.fetchSingleGeminiTTSChunk(text: nextText, apiKey: apiKey, model: activeModel, voiceName: safeVoice).data
                        }
                        lookaheadGroup.leave()
                    }
                }

                if let wavData = audioToPlay {
                    let ext = (wavData.prefix(4) == Data("RIFF".utf8)) ? "wav" : "mp3"
                    _ = playViaAVAudioPlayer(data: wavData, fileExt: ext, rate: rate, generation: expectedGen)
                } else if isCurrent(expectedGen) {
                    // Fallback direct fetch if prefetch didn't populate
                    if let direct = fetchSingleGeminiTTSChunk(text: chunks[idx], apiKey: apiKey, model: activeModel, voiceName: safeVoice).data {
                        let ext = (direct.prefix(4) == Data("RIFF".utf8)) ? "wav" : "mp3"
                        _ = playViaAVAudioPlayer(data: direct, fileExt: ext, rate: rate, generation: expectedGen)
                    }
                }

                if idx + 1 < chunks.count && isCurrent(expectedGen) {
                    _ = lookaheadGroup.wait(timeout: .now() + 18.0)
                    currentAudio = lookaheadData
                }
            }
        }

        return (true, nil)
    }

    private func fetchSingleGeminiTTSChunk(
        text: String,
        apiKey: String,
        model: String,
        voiceName: String
    ) -> (data: Data?, httpCode: Int, errMsg: String?) {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            return (nil, 0, "URL không hợp lệ")
        }

        // Gemini TTS reads contents.parts[].text VERBATIM — NEVER prepend instructions into text!
        let body: [String: Any] = [
            "contents": [["parts": [["text": text]]]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": ["voiceName": voiceName]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 22
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, error) = SiriPlusHTTP.session.synchronousDataTask(with: request)
        if let error = error {
            return (nil, 0, "Lỗi mạng: \(error.localizedDescription)")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return (nil, code, "HTTP \(code)")
        }
        if let errObj = json["error"] as? [String: Any], let msg = errObj["message"] as? String {
            return (nil, code, msg)
        }
        guard code == 200,
              let cands = json["candidates"] as? [[String: Any]],
              let content = cands.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return (nil, code, "Không có dữ liệu âm thanh (HTTP \(code))")
        }

        for part in parts {
            if let inlineData = part["inlineData"] as? [String: Any],
               let b64 = inlineData["data"] as? String,
               let rawAudio = Data(base64Encoded: b64),
               rawAudio.count > 256 {
                let mime = (inlineData["mimeType"] as? String ?? "").lowercased()
                if mime.contains("wav") || mime.contains("mp3") || mime.contains("mpeg") || rawAudio.prefix(4) == Data("RIFF".utf8) {
                    return (rawAudio, 200, nil)
                }
                let sampleRate = parseSampleRate(from: mime) ?? 24000
                return (wrapPCMAsWAV(pcmData: rawAudio, sampleRate: UInt32(sampleRate), channels: 1, bitsPerSample: 16), 200, nil)
            }
        }
        return (nil, code, "Phản hồi không chứa âm thanh")
    }

    private func discoverLiveGeminiTTSModels(apiKey: String) -> [String] {
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?key=\(encodedKey)&pageSize=100") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        let (data, response, error) = SiriPlusHTTP.session.synchronousDataTask(with: req)
        guard error == nil,
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            return []
        }
        var liteModels: [String] = []
        var otherModels: [String] = []
        for m in models {
            guard let fullName = m["name"] as? String else { continue }
            let shortName = fullName.replacingOccurrences(of: "models/", with: "")
            let methods = m["supportedGenerationMethods"] as? [String] ?? []
            if shortName.lowercased().contains("tts") && methods.contains("generateContent") {
                if shortName.lowercased().contains("lite") {
                    liteModels.append(shortName)
                } else {
                    otherModels.append(shortName)
                }
            }
        }
        return liteModels + otherModels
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

    // MARK: - 3b. Custom OpenAI-Compatible TTS Server (Free VieNeu-TTS Voice Clone / Piper / Self-Hosted)

    private func fetchCustomOpenAITTS(
        text: String,
        endpointURL: String,
        voice: String,
        apiKey: String,
        rate: Float
    ) -> (data: Data?, error: String?) {
        var normalized = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalized.hasSuffix("/") { normalized.removeLast() }
        if !normalized.contains("/audio/speech") && !normalized.contains("/tts") && !normalized.contains("?") {
            normalized += "/v1/audio/speech"
        }
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return (nil, "Custom TTS: URL phải bắt đầu bằng http:// hoặc https://")
        }

        let body: [String: Any] = [
            "model": "tts-1",
            "input": text,
            "voice": voice.isEmpty ? "ngoc_lan" : voice,
            "speed": Double(min(1.5, max(0.75, rate))),
            "response_format": "mp3"
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, error) = URLSession.shared.synchronousDataTask(with: req)
        if let error = error {
            return (nil, "Custom TTS lỗi mạng: \(error.localizedDescription)")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let data = data, data.count > 128 else {
            return (nil, "Custom TTS lỗi HTTP \(code)")
        }
        guard data.count <= 15_000_000 else {
            return (nil, "Custom TTS: Tệp âm thanh trả về quá lớn (>15 MB)")
        }
        guard code == 200 else {
            let preview = String(data: data.prefix(120), encoding: .utf8) ?? "HTTP \(code)"
            return (nil, "Custom TTS (\(code)): \(preview)")
        }

        // Guard against misconfigured server returning an HTML webpage instead of audio
        let headASCII = (String(data: data.prefix(32), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if headASCII.hasPrefix("<!doctype") || headASCII.hasPrefix("<html") {
            return (nil, "Custom TTS: Máy chủ trả về trang HTML thay vì âm thanh")
        }

        // If server returned JSON pointing to an audio URL, download it automatically
        if let firstByte = data.first, firstByte == UInt8(ascii: "{"),
           let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
            if let link = (json["audio_url"] as? String) ?? (json["url"] as? String) ?? (json["audio"] as? String),
               let downloaded = downloadAudioURL(link, timeout: 15, bearerToken: apiKey.isEmpty ? nil : apiKey) {
                return (downloaded, nil)
            }
            if let errMsg = (json["error"] as? String) ?? (json["message"] as? String) {
                return (nil, "Custom TTS: \(errMsg)")
            }
        }
        return (data, nil)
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
                if playViaAVAudioPlayer(data: mp3Data, fileExt: "mp3", rate: rate, generation: expectedGen) {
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

    // MARK: - Reliable File-Backed AVAudioPlayer Playback + 30 FPS Live Orb Metering

    private func playViaAVAudioPlayer(data: Data, fileExt: String, rate: Float, generation expectedGen: Int) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var started = false

        // Write to a temporary typed file (.mp3 / .wav) so iOS 15 CoreAudio NEVER fails with OSStatus 'typ?'!
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("siriplus_play_\(UUID().uuidString).\(fileExt)")
        do {
            try data.write(to: tempURL, options: .atomic)
        } catch {
            return false
        }

        lock.lock()
        guard self.generation == expectedGen else {
            lock.unlock()
            try? FileManager.default.removeItem(at: tempURL)
            return false
        }
        self.playbackSemaphore = sem
        lock.unlock()

        DispatchQueue.main.sync {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
                try session.setActive(true, options: [])

                if let oldTmp = self.activeTempAudioURL {
                    try? FileManager.default.removeItem(at: oldTmp)
                }
                self.activeTempAudioURL = tempURL

                let player = try AVAudioPlayer(contentsOf: tempURL)
                player.delegate = self
                let clampedRate = min(1.5, max(0.75, rate))
                if abs(clampedRate - 1.0) > 0.01 {
                    player.enableRate = true
                    player.rate = clampedRate
                }
                player.volume = 1.0
                player.isMeteringEnabled = true
                player.prepareToPlay()
                self.audioPlayer = player
                started = player.play()

                if started {
                    self.setOnlineSpeaking(true, generation: expectedGen)
                    self.meterTimer?.invalidate()
                    let t = Timer(timeInterval: 0.033, repeats: true) { [weak self] _ in
                        guard let self = self, let p = self.audioPlayer, p.isPlaying else { return }
                        p.updateMeters()
                        let db = p.averagePower(forChannel: 0)
                        let norm = max(0.0, min(1.0, (db + 42.0) / 36.0))
                        self.onAudioLevelChanged?(norm)
                    }
                    RunLoop.main.add(t, forMode: .common)
                    self.meterTimer = t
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
            if self.activeTempAudioURL == tempURL {
                self.activeTempAudioURL = nil
            }
            try? FileManager.default.removeItem(at: tempURL)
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

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechSynthesizer) {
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
        if generation == expectedGen && isPlayingOnlineAudio != speaking {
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
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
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
