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
        return String(format: "An error occurred: %@ (%@, line %d)", description, file, line)
    }

    var localizedDescription: String {
        return errorDescription ?? description
    }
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
        _ = semaphore.wait(timeout: .distantFuture)

        return (data, response, error)
    }
}
