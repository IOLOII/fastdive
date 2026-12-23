import Foundation

/// A WebSocket to one host, with JSON both ways. It keeps nothing on disk, and is used from the
/// main thread only.
@MainActor
final class Socket: NSObject, URLSessionWebSocketDelegate {
    var isOpen: Bool { task != nil }
    private var last = Date()
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private let onEvent: (JSON) -> Void
    private let onEnd: (Trouble) -> Void

    /// `onEnd` comes once, when the other side ends the connection. After `idle` seconds without a
    /// word it closes by itself.
    init(_ request: URLRequest, idle: Double, onEvent: @escaping (JSON) -> Void, onEnd: @escaping (Trouble) -> Void) {
        (self.onEvent, self.onEnd) = (onEvent, onEnd)
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpAdditionalHeaders = ["User-Agent": "Fastdive"]
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        task = session?.webSocketTask(with: request)
        task?.maximumMessageSize = 1 << 24
        task?.resume()
        listen()
        Task {
            while isOpen {
                let left = last.timeIntervalSinceNow + idle
                if left <= 0 { return close() }
                try? await Task.sleep(for: .seconds(left))
            }
        }
    }

    /// What is sent before the connection is there waits for it.
    func send(_ message: JSON) {
        last = Date()
        // A failure ends the connection, and is told there.
        task?.send(.string(String(decoding: message.data, as: UTF8.self))) { _ in }
    }

    /// Nothing more is heard of it.
    func close() {
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func listen() {
        task?.receive { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isOpen, case .success(let message) = result else { return }
                    self.last = Date()
                    switch message {
                    case .string(let text): JSON(Data(text.utf8)).map(self.onEvent)
                    case .data(let data): JSON(data).map(self.onEvent)
                    @unknown default: break
                    }
                    self.listen()
                }
            }
        }
    }

    // MARK: URLSession

    /// A key goes to its own host only, so no answer can send it elsewhere.
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        let code = (error as? URLError)?.code
        // What came before the end is read first.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.isOpen else { return }
                self.close()
                self.onEnd(Trouble(speaking: "", status: status) ?? Trouble(code))
            }
        }
    }
}

extension Trouble {
    /// Why a connection broke.
    init(_ code: URLError.Code?) {
        let away: [URLError.Code] = [.notConnectedToInternet, .dataNotAllowed, .cannotFindHost, .dnsLookupFailed]
        self = code.map(away.contains) == true ? .offline : .broken
    }

    /// What OpenAI and ElevenLabs mean by a code, or by the status of an answer. Nil is no trouble.
    /// https://developers.openai.com/api/docs/guides/error-codes
    /// https://elevenlabs.io/docs/eleven-api/resources/errors
    init?(speaking code: String, status: Int = 0) {
        switch code {
        case "invalid_api_key", "missing_api_key", "authentication_required", "authentication_error", "unauthorized": self = .key
        case "insufficient_quota", "credit_balance_exhausted", "insufficient_credits", "quota_exceeded", "payment_required": self = .money
        case "subscription_required", "voice_access_denied", "model_access_denied", "insufficient_permissions", "forbidden": self = .shut
        case "model_not_found", "voice_not_found", "invalid_voice_id": self = .model
        case "rate_limit_exceeded", "slow_down", "concurrent_limit_exceeded": self = .limit
        case "daily_generation_limit_reached": self = .day
        case "server_error", "internal_error", "service_unavailable", "system_busy": self = .busy
        case _ where code.hasSuffix("_limit_exceeded"): self = .money
        case "":
            switch status {
            case 0, 101, 200: return nil
            case 401: self = .key
            case 402: self = .money
            case 403: self = .shut
            case 404: self = .model
            case 429: self = .limit
            case 500...: self = .busy
            default: self = .odd("\(status)")
            }
        default: self = .odd(code)
        }
    }
}
