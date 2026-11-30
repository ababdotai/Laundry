import Foundation

// Delegate callbacks run on URLSession's serial delegate queue. The install worker
// waits outside that queue, and cancellation closes the transfer in this process.
enum AIAssetSourceError: Error { case unavailable }

final class AIAssetDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let url: URL
    let file: URL
    let size: Int64
    private let finished = DispatchSemaphore(value: 0)
    private var written: Int64
    private var output: FileHandle?
    private var failure: Error?

    init(url: URL, file: URL, size: Int64) {
        self.url = url
        self.file = file
        self.size = size
        self.written = Self.length(file)
    }

    private static func length(_ file: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func allowed(_ target: URL) -> Bool {
        target.scheme == "https" || (url.scheme == "http" && target.scheme == "http" &&
            ["127.0.0.1", "::1", "[::1]"].contains(url.host ?? "") && target.host == url.host && target.port == url.port)
    }

    func fetch(report: (Int64) throws -> Void) throws {
        guard allowed(url) else { throw AIInstallError.source }
        if written > size {
            try FileManager.default.removeItem(at: file)
            written = 0
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if written > 0 { request.setValue("bytes=\(written)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        task.resume()
        while finished.wait(timeout: .now() + 0.2) == .timedOut {
            do { try report(Self.length(file)) } catch {
                task.cancel()
                finished.wait()
                throw error
            }
        }
        if let failure { throw failure }
        guard Self.length(file) == size else { throw AIInstallError.transfer }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(allowed) == true ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw AIInstallError.transfer }
            switch http.statusCode {
            case 200: written = 0 // A server may elect to return the whole object on resume.
            case 206:
                let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                guard range.hasPrefix("bytes \(written)-"), range.hasSuffix("/\(size)") else { throw AIInstallError.transfer }
            case 404: throw AIAssetSourceError.unavailable
            case 416:
                try? FileManager.default.removeItem(at: file)
                throw AIInstallError.transfer
            default: throw AIInstallError.transfer
            }
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            }
            output = try FileHandle(forWritingTo: file)
            try output?.truncate(atOffset: UInt64(written))
            try output?.seek(toOffset: UInt64(written))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard let output, written + Int64(data.count) <= size else { throw AIInstallError.integrity }
            try output.write(contentsOf: data)
            written += Int64(data.count)
        } catch { failure = error; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try output?.close() } catch { if failure == nil { failure = error } }
        if failure == nil && error != nil { failure = AIInstallError.transfer }
        finished.signal()
    }
}
