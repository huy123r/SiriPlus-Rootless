import Foundation
import AVFoundation
import SiriPlusC

final class VietnameseSpeaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = VietnameseSpeaker()

    // Live audio telemetry callbacks for the Iron Man 3 Arc Reactor per-syllable flash (0.0 ... 1.0)
    var onAudioLevelChanged: ((Float) -> Void)?
    var onSpeakingStateChanged: ((Bool) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let workerQueue = DispatchQueue(label: "com.uckermark.siriplus.jarvis.tts", qos: .userInitiated)
    private let prefetchQueue = DispatchQueue(label: "com.uckermark.siriplus.jarvis.prefetch", qos: .userInitiated)
    private let lock = NSLock()

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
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
            self.teardownEngine()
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
        let malePitchCents = Float(settings.jarvisPitchCents)
        let femalePitchCents = Float(settings.femalePitchCents)

        stop()

        lock.lock()
        let currentGen = generation
        lock.unlock()

        if engineMode == "iOS" {
            speakOfflineIOS(cleaned, rateMultiplier: rate, youngFemale: true)
            return
        }

        workerQueue.async {
            self.setOnlineSpeaking(true, generation: currentGen)
            defer {
                self.setOnlineSpeaking(false, generation: currentGen)
            }

            // Tier 1: Gemini Studio Neural Voice (young female Aoede/Leda/Kore/Zephyr OR male Charon/Orus/Fenrir)
            // Works even when Groq is the active chat provider if a free Gemini key is saved!
            let geminiKey = settings.apiKey(for: "Gemini")
            if (engineMode == "GeminiFemale" || engineMode == "JarvisGemini") && !geminiKey.isEmpty {
                let isFemaleStudio = (engineMode == "GeminiFemale")
                let voiceName = self.resolvedGeminiVoice(settings.geminiTTSVoice, preferFemale: isFemaleStudio)
                if let wavData = self.fetchGeminiTTS(
                    text: cleaned,
                    apiKey: geminiKey,
                    model: settings.geminiTTSModel,
                    voiceName: voiceName,
                    isFemale: isFemaleStudio
                ) {
                    guard self.isCurrent(currentGen) else { return }
                    if self.playViaAVAudioPlayer(data: wavData, rate: rate, generation: currentGen) {
                        self.deactivateAudioSession(generation: currentGen)
                        return
                    }
                }
            }

            // Tier 2: Natural Vietnamese Google TTS (100% free, unlimited, works on Groq & all keys)
            let chunks = self.splitIntoSpeechChunks(cleaned, maxLength: 175)
            guard !chunks.isEmpty else { return }

            let isMaleDSP = (engineMode == "JarvisDSP" || engineMode == "JarvisGemini")
            let isYoungFemaleDSP = (engineMode == "YoungFemale" || engineMode == "GeminiFemale")

            if isYoungFemaleDSP || isMaleDSP {
                // Continuous single-engine gapless playback across all sentences (zero stutter / zero pops!)
                let appliedPitch = isYoungFemaleDSP ? femalePitchCents : malePitchCents
                let played = self.playChunksContinuouslyViaEngine(
                    chunks: chunks,
                    pitchCents: appliedPitch,
                    rate: rate,
                    softFemaleEQ: isYoungFemaleDSP,
                    generation: currentGen
                )
                if played {
                    self.deactivateAudioSession(generation: currentGen)
                    return
                }
            }

            // Tier 3: Guaranteed native AVAudioPlayer playback (Google raw mode OR CoreAudio fallback)
            guard self.isCurrent(currentGen) else { return }
            let playedNative = self.playChunksViaAVAudioPlayer(chunks: chunks, rate: rate, generation: currentGen)
            if !playedNative && self.isCurrent(currentGen) {
                self.speakOfflineIOS(cleaned, rateMultiplier: rate, youngFemale: !isMaleDSP)
                return
            }

            self.deactivateAudioSession(generation: currentGen)
        }
    }

    // MARK: - Continuous Single-Engine Gapless Speech (Young Smooth Female Soft-EQ & Male DSP)

    private func playChunksContinuouslyViaEngine(
        chunks: [String],
        pitchCents: Float,
        rate: Float,
        softFemaleEQ: Bool,
        generation expectedGen: Int
    ) -> Bool {
        // Fetch & decode first chunk before starting engine so audio begins immediately without dead air
        guard self.isCurrent(expectedGen),
              let firstMP3 = fetchGoogleTTSChunk(chunks[0]),
              let (firstBuf, stereoFormat) = decodeToCanonicalStereoPCM(mp3Data: firstMP3) else {
            return false
        }

        // Spin up ONE persistent AVAudioEngine for the entire reply so sentences flow seamlessly
        var startedEngine: AVAudioEngine?
        var startedPlayer: AVAudioPlayerNode?
        var setupOK = false

        DispatchQueue.main.sync {
            guard self.isCurrent(expectedGen) else { return }
            self.teardownEngine()
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
                try session.setActive(true, options: [])

                let newEngine = AVAudioEngine()
                let player = AVAudioPlayerNode()

                // Overlap 16.0 preserves silky Vietnamese vowels with zero metallic artifacts
                let timePitch = AVAudioUnitTimePitch()
                timePitch.pitch = min(180.0, max(-420.0, pitchCents))
                timePitch.rate = min(1.5, max(0.8, rate))
                timePitch.overlap = 16.0

                let eq: AVAudioUnitEQ
                if softFemaleEQ {
                    // 3-band gentle studio softener: cozy warmth + clear light presence + soft de-esser (-3.8 dB @ 5.6kHz)
                    eq = AVAudioUnitEQ(numberOfBands: 3)
                    eq.bands[0].filterType = .lowShelf
                    eq.bands[0].frequency = 190
                    eq.bands[0].gain = 1.8
                    eq.bands[0].bypass = false

                    eq.bands[1].filterType = .parametric
                    eq.bands[1].frequency = 2300
                    eq.bands[1].bandwidth = 1.4
                    eq.bands[1].gain = 1.0
                    eq.bands[1].bypass = false

                    eq.bands[2].filterType = .highShelf
                    eq.bands[2].frequency = 5600
                    eq.bands[2].gain = -3.8
                    eq.bands[2].bypass = false
                } else {
                    // Warm deep male contour
                    eq = AVAudioUnitEQ(numberOfBands: 2)
                    eq.bands[0].filterType = .lowShelf
                    eq.bands[0].frequency = 160
                    eq.bands[0].gain = 2.5
                    eq.bands[0].bypass = false

                    eq.bands[1].filterType = .parametric
                    eq.bands[1].frequency = 3000
                    eq.bands[1].bandwidth = 1.1
                    eq.bands[1].gain = 1.8
                    eq.bands[1].bypass = false
                }

                newEngine.attach(player)
                newEngine.attach(timePitch)
                newEngine.attach(eq)

                try ObjCBridge.runSafely {
                    newEngine.connect(player, to: timePitch, format: stereoFormat)
                    newEngine.connect(timePitch, to: eq, format: stereoFormat)
                    newEngine.connect(eq, to: newEngine.mainMixerNode, format: stereoFormat)

                    // format: nil uses mixer hardware format natively (never throws NSException on iOS 15)
                    if newEngine.outputNode.outputFormat(forBus: 0).sampleRate > 0 {
                        newEngine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                            guard let channelData = buffer.floatChannelData?[0] else { return }
                            let frameLen = Int(buffer.frameLength)
                            guard frameLen > 0 else { return }
                            var sumSq: Float = 0
                            var idx = 0
                            while idx < frameLen {
                                let s = channelData[idx]
                                sumSq += s * s
                                idx += 2
                            }
                            let rms = sqrt(sumSq / Float(max(1, frameLen / 2)))
                            let normalized = min(1.0, max(0.0, rms * 5.8))
                            DispatchQueue.main.async {
                                self?.onAudioLevelChanged?(normalized)
                            }
                        }
                    }
                    newEngine.prepare()
                }

                try newEngine.start()
                player.play()
                self.engine = newEngine
                self.playerNode = player
                startedEngine = newEngine
                startedPlayer = player
                setupOK = true
            } catch {
                NSLog("[SiriPlus] Continuous engine error (falling back to AVAudioPlayer): %@", error.localizedDescription)
                self.teardownEngine()
                setupOK = false
            }
        }

        guard setupOK, let activeEngine = startedEngine, let activePlayer = startedPlayer else {
            return false
        }

        defer {
            DispatchQueue.main.async {
                if self.engine === activeEngine {
                    self.teardownEngine()
                    self.onAudioLevelChanged?(0.0)
                }
            }
        }

        // Stream chunks back-to-back into the SAME playerNode while prefetching & decoding next chunk concurrently!
        var currentBuffer: AVAudioPCMBuffer? = firstBuf
        var totalPlayed = 0

        for idx in 0..<chunks.count {
            guard self.isCurrent(expectedGen), let bufToPlay = currentBuffer else { break }
            currentBuffer = nil

            let sem = DispatchSemaphore(value: 0)
            lock.lock()
            guard self.generation == expectedGen else {
                lock.unlock()
                break
            }
            self.playbackSemaphore = sem
            lock.unlock()

            // Pre-fetch AND decode chunk idx+1 in parallel while chunk idx plays
            let prefetchGroup = DispatchGroup()
            var nextDecoded: AVAudioPCMBuffer? = nil
            if idx + 1 < chunks.count {
                let nextText = chunks[idx + 1]
                prefetchGroup.enter()
                self.prefetchQueue.async {
                    if self.isCurrent(expectedGen),
                       let mp3 = self.fetchGoogleTTSChunk(nextText),
                       let (decoded, _) = self.decodeToCanonicalStereoPCM(mp3Data: mp3) {
                        nextDecoded = decoded
                    }
                    prefetchGroup.leave()
                }
            }

            activePlayer.scheduleBuffer(bufToPlay, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in
                sem.signal()
            }
            totalPlayed += 1

            let estimatedSec = Double(bufToPlay.frameLength) / stereoFormat.sampleRate / Double(max(0.5, rate))
            _ = sem.wait(timeout: .now() + max(12.0, estimatedSec + 6.0))

            lock.lock()
            if self.playbackSemaphore === sem {
                self.playbackSemaphore = nil
            }
            lock.unlock()

            if idx + 1 < chunks.count && self.isCurrent(expectedGen) {
                _ = prefetchGroup.wait(timeout: .now() + 8.0)
                currentBuffer = nextDecoded
            }
        }

        return totalPlayed > 0
    }

    private func decodeToCanonicalStereoPCM(mp3Data: Data) -> (AVAudioPCMBuffer, AVAudioFormat)? {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis_dec_\(UUID().uuidString).mp3")
        do {
            try mp3Data.write(to: tempURL, options: .atomic)
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            let file = try AVAudioFile(forReading: tempURL)
            let srcFormat = file.processingFormat
            let srcFrameCount = AVAudioFrameCount(file.length)
            guard srcFrameCount > 0,
                  let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: srcFrameCount) else {
                return nil
            }
            try file.read(into: srcBuffer)

            guard let dstFormat = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 2),
                  let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else {
                return nil
            }

            let ratio = dstFormat.sampleRate / max(1.0, srcFormat.sampleRate)
            let dstCapacity = AVAudioFrameCount(ceil(Double(srcBuffer.frameLength) * ratio)) + 1024
            guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: dstCapacity) else {
                return nil
            }

            var provided = false
            var convError: NSError?
            let status = converter.convert(to: dstBuffer, error: &convError) { _, outStatus in
                if provided {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return srcBuffer
            }

            guard status != .error, convError == nil, dstBuffer.frameLength > 0 else {
                return nil
            }

            // Apply gentle 12ms fade-in/fade-out ramps so consecutive chunks join smoothly with zero clicks
            applyEdgeFade(buffer: dstBuffer, fadeFrames: 520)
            return (dstBuffer, dstFormat)
        } catch {
            NSLog("[SiriPlus] MP3->Stereo PCM decode error: %@", error.localizedDescription)
            return nil
        }
    }

    private func applyEdgeFade(buffer: AVAudioPCMBuffer, fadeFrames: Int) {
        let len = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard len > 64, let floatData = buffer.floatChannelData else { return }
        let n = min(fadeFrames, len / 4)
        guard n > 0 else { return }
        for ch in 0..<channels {
            let ptr = floatData[ch]
            for i in 0..<n {
                let ramp = Float(i) / Float(n)
                ptr[i] *= ramp
                ptr[len - 1 - i] *= ramp
            }
        }
    }

    // MARK: - Guaranteed Native AVAudioPlayer Playback (Google Raw, Gemini WAV & Fallback) + 30 FPS Metering

    private func playChunksViaAVAudioPlayer(chunks: [String], rate: Float, generation expectedGen: Int) -> Bool {
        var nextChunkCache: Data? = fetchGoogleTTSChunk(chunks[0])
        var playedAny = false

        for idx in 0..<chunks.count {
            guard self.isCurrent(expectedGen) else { return playedAny }
            let currentData = nextChunkCache
            nextChunkCache = nil

            let prefetchGroup = DispatchGroup()
            var prefetchedData: Data? = nil
            if idx + 1 < chunks.count {
                let nextText = chunks[idx + 1]
                prefetchGroup.enter()
                self.prefetchQueue.async {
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

            if idx + 1 < chunks.count && self.isCurrent(expectedGen) {
                _ = prefetchGroup.wait(timeout: .now() + 8.0)
                nextChunkCache = prefetchedData
            }
        }
        return playedAny
    }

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
                player.rate = min(1.5, max(0.8, rate))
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
            _ = sem.wait(timeout: .now() + 35.0)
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

    private func teardownEngine() {
        if let player = playerNode {
            player.stop()
            playerNode = nil
        }
        if let eng = engine {
            eng.mainMixerNode.removeTap(onBus: 0)
            eng.stop()
            engine = nil
        }
    }

    // MARK: - Gemini Studio Neural TTS (Young Female: Aoede / Leda / Kore / Zephyr & Male: Charon / Orus / Fenrir)

    private func resolvedGeminiVoice(_ configured: String, preferFemale: Bool) -> String {
        let femaleVoices: Set<String> = ["Aoede", "Leda", "Kore", "Zephyr"]
        let maleVoices: Set<String> = ["Charon", "Orus", "Fenrir"]
        if preferFemale {
            return femaleVoices.contains(configured) ? configured : "Aoede"
        } else {
            return maleVoices.contains(configured) ? configured : "Charon"
        }
    }

    private func fetchGeminiTTS(text: String, apiKey: String, model: String, voiceName: String, isFemale: Bool) -> Data? {
        let candidates = model == "gemini-2.5-flash-preview-tts"
            ? [model, "gemini-3.8-flash-tts"]
            : [model, "gemini-2.5-flash-preview-tts"]

        let prompt = isFemale
            ? "Đọc đoạn tiếng Việt sau bằng giọng nữ trẻ trung, nhẹ nhàng, êm tai, tự nhiên, trôi chảy và mượt mà:\n\n\(text)"
            : "Đọc đoạn tiếng Việt sau bằng giọng nam trầm, điềm tĩnh, lịch lãm, rõ ràng và trôi chảy như trợ lý AI J.A.R.V.I.S.:\n\n\(text)"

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
                            "prebuiltVoiceConfig": ["voiceName": voiceName]
                        ]
                    ]
                ]
            ]

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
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

    // MARK: - Google TTS Vietnamese Chunk Fetcher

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

    // MARK: - Offline iOS Vietnamese Fallback

    private func speakOfflineIOS(_ text: String, rateMultiplier: Float, youngFemale: Bool) {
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
            utterance.pitchMultiplier = youngFemale ? 1.06 : 0.80
            utterance.volume = 1.0

            self.onSpeakingStateChanged?(true)
            self.meterTimer?.invalidate()
            self.meterTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, self.synthesizer.isSpeaking else { return }
                self.onAudioLevelChanged?(Float.random(in: 0.22...0.88))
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
                // Prefer splitting long sentences on commas first for natural breathing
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
