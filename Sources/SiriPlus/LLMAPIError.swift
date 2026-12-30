import Foundation

struct LLMAPIError: LocalizedError {
    let line: Int
    let file: String
    let description: String

    init(line: Int = #line, file: String = #fileID, description: String) {
        self.line = line
        self.file = file
        self.description = description
    }

    var errorDescription: String? {
        return description
    }

    var localizedDescription: String {
        return errorDescription ?? description
    }
}

/// Shared warm HTTP/2 connection pool so Gemini Chat -> Gemini TTS handoffs reuse the open TLS socket (0 ms handshake).
enum SiriPlusHTTP {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 75
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()
}

extension URLSession {
    func synchronousDataTask(with request: URLRequest) -> (Data?, URLResponse?, Error?) {
        var data: Data?
        var response: URLResponse?
        var error: Error?

        let semaphore = DispatchSemaphore(value: 0)
        let task = self.dataTask(with: request) { responseData, urlResponse, responseError in
            data = responseData
            response = urlResponse
            error = responseError
            semaphore.signal()
        }
        task.resume()
        let maxWait = max(15.0, (request.timeoutInterval > 0 ? request.timeoutInterval : 30.0) + 5.0)
        if semaphore.wait(timeout: .now() + maxWait) == .timedOut {
            task.cancel()
            return (nil, nil, NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "Hết thời gian kết nối máy chủ."]))
        }

        return (data, response, error)
    }
}
