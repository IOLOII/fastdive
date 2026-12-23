import Foundation

/// An HTTPS connection to one host. It stays open, so that a request costs no new handshake.
/// It keeps nothing on disk, and is used from the main thread only.
final class Channel: NSObject, URLSessionDataDelegate {
    struct Answer {
        let status: Int
        let body: Data
        let error: URLError?
    }

    private struct Job {
        /// Takes the events of a stream. An answer that is not one is collected.
        let events: Lines?
        let onEnd: (Answer) -> Void
        var status = 0
        var body = Data()
    }

    private var session: URLSession!
    private var jobs: [Int: Job] = [:]

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        // The longest silence between two bytes. A network can go away without a word.
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": "Fastdive"]
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }

    /// The events are the `data` lines of a stream of server-sent events.
    @discardableResult
    func send(_ request: URLRequest, onEvent: ((JSON) -> Void)? = nil, onEnd: @escaping (Answer) -> Void) -> URLSessionTask {
        let task = session.dataTask(with: request)
        let events = onEvent.map { take in
            Lines { lines in
                for line in lines where line.starts(with: Data("data:".utf8)) {
                    if let event = JSON(Data(line.dropFirst(5))) { take(event) }
                }
            }
        }
        jobs[task.taskIdentifier] = Job(events: events, onEnd: onEnd)
        task.resume()
        return task
    }

    /// Nothing more is heard of this request.
    func cancel(_ task: URLSessionTask) {
        jobs[task.taskIdentifier] = nil
        task.cancel()
    }

    /// Ends all requests, and each still hears that it is over. No other can follow.
    func end() { session.invalidateAndCancel() }

    func close() {
        jobs = [:]
        session.invalidateAndCancel()
    }

    // MARK: URLSession

    /// A key goes to its own host only, so no answer can send it elsewhere.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        jobs[dataTask.taskIdentifier]?.status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let job = jobs[dataTask.taskIdentifier] else { return }
        if job.status == 200, let events = job.events { events.add(data) } else { jobs[dataTask.taskIdentifier]?.body.append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = jobs.removeValue(forKey: task.taskIdentifier) else { return }
        job.onEnd(Answer(status: job.status, body: job.body, error: error.map { $0 as? URLError ?? URLError(.unknown) }))
    }
}
