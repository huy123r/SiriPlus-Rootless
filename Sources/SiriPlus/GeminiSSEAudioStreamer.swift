import Foundation
import AVFoundation
import SiriPlusC

/// Streams real-time 24kHz PCM audio chunks directly from Gemini `:streamGenerateContent?alt=sse`
/// into an `AVAudioEngine` + `AVAudioPlayerNode` so playback begins on the very first SSE chunk
/// instead of waiting 10–15 seconds for the entire audio response to finish generating.
final class GeminiSSEAudioStreamer: NSObject, URLSessionDataDelegate {
    private let text: String
    private let apiKey: String
    private let model: String
    private let voiceName: String
    private let rate: Float
    private let onFirstAudio: () -> Void
    private let onLevel: (Float) -> Void

    private let stateLock = NSLock()
    private let doneSem = DispatchSemaphore(value: 0)
    private var signaledDone = false

    private var urlSession: URLSession?
    private var dataTask: URLSessionDataTask?
    private var isCancelled = false

    private var httpStatus: Int = 0
    private var errorBody = Data()
    private var lineBuffer = Data()
    private var oddByteCarry: UInt8?
    private var streamEnded = false
    private var streamError: String?

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var pcmFormat: AVAudioFormat?
    private var hasInstalledTap = false
    private var startedPCMPlayback = false
    private var pendingBuffers: Int = 0
    private var containerFallbackData = Data()
    private var isContainerStream = false

    init(
        text: String,
        apiKey: String,
        model: String,
        voiceName: String,
        rate: Float,
        onFirstAudio: @escaping () -> Void,
        onLevel: @escaping (Float) -> Void
    ) {
        self.text = text
        self.apiKey = apiKey
        self.model = model
        self.voiceName = voiceName
        self.rate = min(1.5, max(0.75, rate))
        self.onFirstAudio = onFirstAudio
        self.onLevel = onLevel
        super.init()
    }

    func runSynchronously() -> (playedPCM: Bool, containerAudio: Data?, httpCode: Int, error: String?) {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):streamGenerateContent?alt=sse&key=\(encodedKey)") else {
            return (false, nil, 0, "URL không hợp lệ")
        }

        // Gemini TTS reads contents.parts[].text VERBATIM — NEVER prepend Vietnamese instructions here!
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
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 65
        cfg.waitsForConnectivity = false

        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)

        stateLock.lock()
        if isCancelled {
            stateLock.unlock()
            session.invalidateAndCancel()
            return (false, nil, 0, nil)
        }
        self.urlSession = session
        self.dataTask = task
        stateLock.unlock()

        task.resume()
        _ = doneSem.wait(timeout: .now() + 70.0)

        teardownAudioAndSession()

        stateLock.lock()
        let played = startedPCMPlayback
        let container = containerFallbackData.count > 256 ? containerFallbackData : nil
        let status = httpStatus
        let err = streamError
        stateLock.unlock()

        return (played, container, status, err)
    }

    func cancel() {
        stateLock.lock()
        isCancelled = true
        let task = dataTask
        stateLock.unlock()

        task?.cancel()
        teardownAudioAndSession()
        signalDoneOnce()
    }

    private func signalDoneOnce() {
        stateLock.lock()
        let shouldSignal = !signaledDone
        signaledDone = true
        stateLock.unlock()
        if shouldSignal {
            doneSem.signal()
        }
    }

    private func teardownAudioAndSession() {
        stateLock.lock()
        let engine = audioEngine
        let node = playerNode
        let tapInstalled = hasInstalledTap
        let session = urlSession
        audioEngine = nil
        playerNode = nil
        hasInstalledTap = false
        urlSession = nil
        dataTask = nil
        stateLock.unlock()

        if let engine = engine {
            try? ObjCBridge.runSafely {
                if tapInstalled {
                    engine.mainMixerNode.removeTap(onBus: 0)
                }
                node?.stop()
                engine.stop()
            }
        }
        onLevel(0.0)
        session?.invalidateAndCancel()
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        stateLock.lock()
        self.httpStatus = code
        let cancelled = self.isCancelled
        stateLock.unlock()
        completionHandler(cancelled ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        stateLock.lock()
        if isCancelled {
            stateLock.unlock()
            return
        }
        let code = httpStatus
        if code != 200 {
            if errorBody.count < 8192 {
                errorBody.append(data)
            }
            stateLock.unlock()
            return
        }
        lineBuffer.append(data)
        var readyLines: [Data] = []
        let nl = UInt8(ascii: "\n")
        while let idx = lineBuffer.firstIndex(of: nl) {
            let line = lineBuffer.subdata(in: lineBuffer.startIndex..<idx)
            let nextIdx = lineBuffer.index(after: idx)
            lineBuffer.removeSubrange(lineBuffer.startIndex..<nextIdx)
            readyLines.append(line)
        }
        stateLock.unlock()

        for lineData in readyLines {
            processSSELine(lineData)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // Flush any trailing SSE line without newline
        stateLock.lock()
        let trailing = lineBuffer
        lineBuffer.removeAll()
        let code = httpStatus
        let errBuf = errorBody
        let cancelled = isCancelled
        stateLock.unlock()

        if !cancelled && code == 200 && !trailing.isEmpty {
            processSSELine(trailing)
        }

        stateLock.lock()
        streamEnded = true
        if !cancelled {
            if let error = error {
                streamError = "Lỗi mạng: \(error.localizedDescription)"
            } else if code != 200 {
                if let json = try? JSONSerialization.jsonObject(with: errBuf, options: []) as? [String: Any],
                   let errObj = json["error"] as? [String: Any],
                   let msg = errObj["message"] as? String {
                    streamError = msg
                } else {
                    streamError = "HTTP \(code)"
                }
            } else if !startedPCMPlayback && containerFallbackData.isEmpty {
                streamError = "Phản hồi không chứa âm thanh"
            }
        }
        let shouldFinishNow = cancelled || !startedPCMPlayback || pendingBuffers <= 0
        stateLock.unlock()

        if shouldFinishNow {
            signalDoneOnce()
        }
    }

    // MARK: - SSE JSON Parsing & Real-Time PCM Scheduling

    private func processSSELine(_ lineData: Data) {
        guard let lineStr = String(data: lineData, encoding: .utf8) else { return }
        let trimmed = lineStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return }
        let payloadStr = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard !payloadStr.isEmpty, payloadStr != "[DONE]",
              let jsonData = payloadStr.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: jsonData, options: []) as? [String: Any] else {
            return
        }

        if let errObj = json["error"] as? [String: Any], let msg = errObj["message"] as? String {
            stateLock.lock()
            streamError = msg
            stateLock.unlock()
            return
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return
        }

        for part in parts {
            guard let inlineData = part["inlineData"] as? [String: Any],
                  let b64 = inlineData["data"] as? String,
                  let rawChunk = Data(base64Encoded: b64),
                  !rawChunk.isEmpty else {
                continue
            }
            let mime = (inlineData["mimeType"] as? String ?? "").lowercased()
            if mime.contains("wav") || mime.contains("mp3") || mime.contains("mpeg") || rawChunk.prefix(4) == Data("RIFF".utf8) {
                stateLock.lock()
                isContainerStream = true
                containerFallbackData.append(rawChunk)
                stateLock.unlock()
                continue
            }

            let sampleRate = parseSampleRate(from: mime) ?? 24000
            enqueuePCMChunk(rawChunk, sampleRate: sampleRate)
        }
    }

    private func enqueuePCMChunk(_ rawData: Data, sampleRate: Int) {
        stateLock.lock()
        if isCancelled || isContainerStream {
            stateLock.unlock()
            return
        }

        // Combine any 1-byte odd carry from previous SSE packet
        var bytes = Data()
        if let carry = oddByteCarry {
            bytes.append(carry)
            oddByteCarry = nil
        }
        bytes.append(rawData)
        if bytes.count % 2 == 1 {
            oddByteCarry = bytes.removeLast()
        }
        let frameCount = bytes.count / 2
        guard frameCount > 0 else {
            stateLock.unlock()
            return
        }

        let needsInit = (audioEngine == nil)
        stateLock.unlock()

        if needsInit {
            guard startAudioEngineIfNeeded(sampleRate: sampleRate) else { return }
        }

        stateLock.lock()
        guard !isCancelled, let format = pcmFormat, let node = playerNode else {
            stateLock.unlock()
            return
        }
        guard let pcmBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let ch0 = pcmBuf.floatChannelData?[0] else {
            stateLock.unlock()
            return
        }
        pcmBuf.frameLength = AVAudioFrameCount(frameCount)

        bytes.withUnsafeBytes { rawBuf in
            let ptr = rawBuf.bindMemory(to: UInt8.self)
            for i in 0..<frameCount {
                let p = i * 2
                let u16 = UInt16(ptr[p]) | (UInt16(ptr[p + 1]) << 8)
                ch0[i] = Float(Int16(bitPattern: u16)) / 32768.0
            }
        }

        let isFirst = !startedPCMPlayback
        startedPCMPlayback = true
        pendingBuffers += 1
        stateLock.unlock()

        if isFirst {
            onFirstAudio()
        }

        node.scheduleBuffer(pcmBuf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self = self else { return }
            self.stateLock.lock()
            self.pendingBuffers = max(0, self.pendingBuffers - 1)
            let finished = self.streamEnded && self.pendingBuffers == 0
            self.stateLock.unlock()
            if finished {
                self.signalDoneOnce()
            }
        }
    }

    private func startAudioEngineIfNeeded(sampleRate: Int) -> Bool {
        var ok = false
        let setupWork = {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
                try session.setActive(true, options: [])

                guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1) else {
                    return
                }
                let engine = AVAudioEngine()
                let node = AVAudioPlayerNode()
                engine.attach(node)

                if abs(self.rate - 1.0) > 0.01 {
                    let timePitch = AVAudioUnitTimePitch()
                    timePitch.rate = self.rate
                    engine.attach(timePitch)
                    engine.connect(node, to: timePitch, format: format)
                    engine.connect(timePitch, to: engine.mainMixerNode, format: format)
                } else {
                    engine.connect(node, to: engine.mainMixerNode, format: format)
                }

                // Live hardware output RMS metering synced directly to our 60 FPS GPU Metal Liquid Glass Orb
                let mixer = engine.mainMixerNode
                var tapOk = false
                try ObjCBridge.runSafely {
                    mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                        guard let self = self, let ch = buffer.floatChannelData?[0] else { return }
                        let count = Int(buffer.frameLength)
                        guard count > 0 else { return }
                        var sumSq: Float = 0
                        let step = max(1, count / 128)
                        var samples = 0
                        var idx = 0
                        while idx < count {
                            let s = ch[idx]
                            sumSq += s * s
                            samples += 1
                            idx += step
                        }
                        let rms = sqrtf(sumSq / Float(max(1, samples)))
                        let db = 20.0 * log10f(max(1e-5, rms))
                        let norm = max(0.0, min(1.0, (db + 42.0) / 36.0))
                        self.onLevel(norm)
                    }
                    tapOk = true
                    engine.prepare()
                    try? engine.start()
                    node.play()
                }

                if engine.isRunning {
                    self.stateLock.lock()
                    if !self.isCancelled {
                        self.audioEngine = engine
                        self.playerNode = node
                        self.pcmFormat = format
                        self.hasInstalledTap = tapOk
                        ok = true
                    } else {
                        self.stateLock.unlock()
                        try? ObjCBridge.runSafely {
                            if tapOk { mixer.removeTap(onBus: 0) }
                            node.stop()
                            engine.stop()
                        }
                        return
                    }
                    self.stateLock.unlock()
                }
            } catch {
                NSLog("[SiriPlus] GeminiSSEAudioStreamer engine error: %@", error.localizedDescription)
            }
        }

        setupWork()
        return ok
    }

    private func parseSampleRate(from mime: String) -> Int? {
        guard let range = mime.range(of: "rate=") else { return nil }
        let digits = mime[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }
}
