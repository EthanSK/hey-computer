import Foundation

// Downloads one pinned optional speech model, only when the user asks, into an owned
// staging folder, then installs it through SpeechModelStore after every file's
// SHA-256 matches SpeechModels.json. These are public model files at an immutable
// revision; no audio, transcript, account, cookie or credential is ever sent.
// Transfer rules follow scripts/fetch-speech-models.py (2026-11-14 learnings): bounded
// HTTP ranges with exact offsets/lengths/totals, at most three attempts per file,
// completed ranges kept within one run, no retry of permission/rate-limit replies or
// a server-requested wait, and no resumption of an earlier run's partial file.
// — Claude Opus 5.5
struct SpeechModelHTTPResponse: Sendable {
    let status: Int
    let headers: [String: String] // Lower-cased names.
    let body: AsyncThrowingStream<Data, Error>
    var cancel: @Sendable () -> Void = {}
}

protocol SpeechModelTransport: Sendable {
    func send(_ request: URLRequest) async throws -> SpeechModelHTTPResponse
}

struct SpeechModelProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case downloading, verifying, installing }
    var phase: Phase
    var received: Int64
    var total: Int64? // Known only when SpeechModels.json records measured sizes.
}

enum SpeechModelDownloadError: Error, Equatable, LocalizedError {
    case offline, unreachable, interrupted, damaged, incompatible, serverBusy
    case unavailable(status: Int)
    case notEnoughSpace(needed: Int64?, available: Int64?)
    case storage(String)
    case catalog

    var errorDescription: String? {
        switch self {
        case .offline: return "You're offline. Connect to the internet, then try again."
        case .unreachable: return "Couldn't reach Hugging Face. Check your connection, then try again."
        case .interrupted: return "The download kept being interrupted. Try again."
        case .damaged: return "The downloaded files didn't match their pinned checksums, so they weren't used. Try again."
        case .incompatible: return "Hugging Face sent a file this version of Hey Mac doesn't expect, so it wasn't used."
        case .serverBusy: return "Hugging Face asked Hey Mac to wait. Try again later."
        case .unavailable(let status): return "Hugging Face didn't provide a pinned file (HTTP \(status)). Try again later."
        case .notEnoughSpace(let needed, _):
            guard let needed else { return "There isn't enough disk space for this model." }
            return "There isn't enough disk space. This model needs about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) free."
        case .storage(let detail): return "Couldn't save the model. \(detail)"
        case .catalog: return "This build of Hey Mac doesn't include download details for this model."
        }
    }
}

actor SpeechModelDownloader {
    static let defaultRangeBytes: Int64 = 16 << 20 // Bounds memory as well as each transfer.
    static let attemptsPerFile = 3
    static let unpinnedFileLimit: Int64 = 2 << 30 // Only used while sizes aren't recorded.
    static let spaceMargin: Int64 = 256 << 20
    private let transport: SpeechModelTransport
    private let rangeBytes: Int64
    private let now: @Sendable () -> Double

    init(transport: SpeechModelTransport, rangeBytes: Int64 = SpeechModelDownloader.defaultRangeBytes,
         now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.transport = transport; self.rangeBytes = rangeBytes; self.now = now
    }

    private enum Failure: Error {
        case retry(SpeechModelDownloadError) // Counts towards this file's attempts.
        case fatal(SpeechModelDownloadError)
    }
    private struct Transfer { var offset: Int64 = 0; var total: Int64? }

    // Returns the installed folder. Cancellation removes staging and never touches an
    // existing bundled or cached model. On failure, nothing is installed.
    func install(_ asset: SpeechModelAsset, store: SpeechModelStore,
                 progress: @escaping @Sendable (SpeechModelProgress) -> Void) async throws -> URL {
        let staging: URL
        do { staging = try store.makeStaging() } catch { throw SpeechModelDownloadError.storage(error.localizedDescription) }
        do {
            if let total = asset.totalBytes { try checkSpace(store, needed: total) }
            var received: Int64 = 0
            var sizes: [String: Int64] = [:]
            var reporter = Reporter(now: now, total: asset.totalBytes, report: progress)
            reporter.send(.downloading, received: 0, force: true)
            for path in asset.paths {
                try Task.checkCancellation()
                guard let url = asset.remoteURL(for: path), let digest = asset.files[path] else { throw SpeechModelDownloadError.catalog }
                let target = staging.appendingPathComponent(path)
                do {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
                } catch { throw Self.storageError(error) }
                let base = received
                let size = try await fetch(url, to: target, digest: digest, pinnedSize: asset.sizes?[path], store: store) { bytes in
                    reporter.send(.downloading, received: base + bytes)
                } verifying: {
                    reporter.send(.verifying, received: base, force: true)
                }
                received += size; sizes[path] = size
                reporter.send(.downloading, received: received, force: true)
            }
            try Task.checkCancellation()
            reporter.send(.installing, received: received, force: true)
            do { return try store.install(asset, from: staging, sizes: sizes) }
            catch { throw Self.storageError(error) }
        } catch {
            try? FileManager.default.removeItem(at: staging)
            if error is CancellationError { throw error }
            if let failure = error as? SpeechModelDownloadError { throw failure }
            throw Self.storageError(error)
        }
    }

    private func checkSpace(_ store: SpeechModelStore, needed: Int64) throws {
        guard let available = store.availableCapacity(store.cacheRoot) else { return }
        if available < needed + Self.spaceMargin { throw SpeechModelDownloadError.notEnoughSpace(needed: needed, available: available) }
    }

    private func fetch(_ url: URL, to target: URL, digest: String, pinnedSize: Int64?, store: SpeechModelStore,
                       progress: (Int64) -> Void, verifying: () -> Void) async throws -> Int64 {
        let handle: FileHandle
        do { handle = try FileHandle(forUpdating: target) } catch { throw Self.storageError(error) }
        defer { try? handle.close() }
        var transfer = Transfer(total: pinnedSize)
        var failures = 0
        while true {
            try Task.checkCancellation()
            do {
                try await transferRanges(url, handle: handle, transfer: &transfer, pinnedSize: pinnedSize, store: store, progress: progress)
                verifying()
                do { try handle.synchronize() } catch { throw Failure.fatal(Self.storageError(error)) }
                let matches: Bool
                do { matches = try SpeechModelStore.sha256(of: target) == digest }
                catch is CancellationError { throw CancellationError() }
                catch { throw Failure.fatal(Self.storageError(error)) }
                if matches { return transfer.offset }
                // A whole-file mismatch can't say which range was wrong; start over.
                transfer = Transfer(total: pinnedSize)
                throw Failure.retry(.damaged)
            } catch Failure.retry(let reason) {
                try Task.checkCancellation() // A cancelled transfer reports cancellation, never a failure.
                failures += 1
                if failures >= Self.attemptsPerFile { throw reason }
            } catch Failure.fatal(let reason) {
                throw reason
            }
        }
    }

    private func transferRanges(_ url: URL, handle: FileHandle, transfer: inout Transfer, pinnedSize: Int64?,
                                store: SpeechModelStore, progress: (Int64) -> Void) async throws {
        while true {
            try Task.checkCancellation()
            let requestedEnd = transfer.offset + rangeBytes - 1
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
            request.httpShouldHandleCookies = false
            request.setValue("bytes=\(transfer.offset)-\(requestedEnd)", forHTTPHeaderField: "Range")
            let response: SpeechModelHTTPResponse
            do { response = try await transport.send(request) } catch { throw Self.classify(error) }
            defer { response.cancel() }
            let declared: Int64?
            if let length = response.headers["content-length"] {
                guard !length.isEmpty, length.allSatisfy(\.isASCII), length.allSatisfy(\.isNumber), let value = Int64(length) else { throw Failure.retry(.interrupted) }
                declared = value
            } else { declared = nil }
            let expectedLength: Int64?
            switch response.status {
            case 206:
                guard let range = Self.contentRange(response.headers["content-range"]) else { throw Failure.retry(.interrupted) }
                if let pinnedSize, range.total != pinnedSize { throw Failure.fatal(.incompatible) }
                if pinnedSize == nil, range.total > Self.unpinnedFileLimit { throw Failure.fatal(.incompatible) }
                guard range.start == transfer.offset, range.total > transfer.offset, range.end == min(requestedEnd, range.total - 1),
                      transfer.total == nil || range.total == transfer.total else { throw Failure.retry(.interrupted) }
                if transfer.total == nil, pinnedSize == nil {
                    // Sizes aren't recorded yet: check space once the server states this file's size.
                    do { try checkSpace(store, needed: range.total) } catch let error as SpeechModelDownloadError { throw Failure.fatal(error) }
                }
                transfer.total = range.total
                expectedLength = range.end - range.start + 1
                if let declared, declared != expectedLength { throw Failure.retry(.interrupted) }
            case 200 where transfer.offset == 0:
                // Small files may ignore Range. Large files must honor it.
                if let declared, declared > rangeBytes { throw Failure.retry(.interrupted) }
                if let pinnedSize, let declared, declared != pinnedSize { throw Failure.fatal(.incompatible) }
                if let pinnedSize, pinnedSize > rangeBytes { throw Failure.retry(.interrupted) }
                expectedLength = declared ?? pinnedSize
            case 200:
                throw Failure.retry(.interrupted) // An ignored continuation range never joins the file.
            case 408, 500, 502, 503, 504:
                // Transient, unless the server asked for a wait; never bypass that with a quick retry.
                throw response.headers["retry-after"] == nil ? Failure.retry(.interrupted) : Failure.fatal(.serverBusy)
            case 429:
                throw Failure.fatal(.serverBusy)
            default:
                throw Failure.fatal(.unavailable(status: response.status))
            }
            // Keep only complete ranges from this run; drop the unfinished one.
            do { try handle.truncate(atOffset: UInt64(transfer.offset)); try handle.seek(toOffset: UInt64(transfer.offset)) }
            catch { throw Failure.fatal(Self.storageError(error)) }
            let limit = min(expectedLength ?? rangeBytes, rangeBytes)
            var received: Int64 = 0
            do {
                for try await chunk in response.body {
                    try Task.checkCancellation()
                    received += Int64(chunk.count)
                    if received > limit { throw Failure.retry(.interrupted) }
                    do { try handle.write(contentsOf: chunk) } catch { throw Failure.fatal(Self.storageError(error)) }
                    progress(transfer.offset + received)
                }
            } catch let failure as Failure { throw failure }
            catch is CancellationError { throw CancellationError() }
            catch { throw Self.classify(error) }
            try Task.checkCancellation() // A cancelled stream can end early without an error.
            if let expectedLength, received != expectedLength { throw Failure.retry(.interrupted) }
            transfer.offset += received
            if response.status == 200 {
                if let pinnedSize, transfer.offset != pinnedSize { throw Failure.retry(.interrupted) }
                transfer.total = transfer.offset
                return
            }
            if transfer.offset == transfer.total { return }
        }
    }

    static func contentRange(_ value: String?) -> (start: Int64, end: Int64, total: Int64)? {
        guard let value, value.hasPrefix("bytes ") else { return nil }
        let parts = value.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let span = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        func number(_ text: Substring) -> Int64? { text.isEmpty || !text.allSatisfy({ $0.isASCII && $0.isNumber }) ? nil : Int64(text) }
        guard span.count == 2, let start = number(span[0]), let end = number(span[1]), let total = number(parts[1]), start <= end else { return nil }
        return (start, end, total)
    }

    private static func classify(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let failure = error as? Failure { return failure }
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return Task.isCancelled ? CancellationError() : Failure.retry(.interrupted)
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return Failure.fatal(.offline)
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return Failure.retry(.unreachable)
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected, .appTransportSecurityRequiresSecureConnection,
                 .unsupportedURL, .redirectToNonExistentLocation:
                return Failure.fatal(.unreachable)
            default: return Failure.retry(.interrupted)
            }
        }
        return Failure.retry(.interrupted)
    }

    static func storageError(_ error: Error) -> SpeechModelDownloadError {
        if let known = error as? SpeechModelDownloadError { return known }
        let failure = error as NSError
        if (failure.domain == NSCocoaErrorDomain && failure.code == NSFileWriteOutOfSpaceError)
            || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOSPC)) {
            return .notEnoughSpace(needed: nil, available: nil)
        }
        return .storage(failure.localizedDescription)
    }

    // At most about four progress updates a second, plus every phase change.
    private struct Reporter {
        let now: @Sendable () -> Double
        let total: Int64?
        let report: @Sendable (SpeechModelProgress) -> Void
        var last = -Double.infinity
        mutating func send(_ phase: SpeechModelProgress.Phase, received: Int64, force: Bool = false) {
            let time = now()
            guard force || time - last >= 0.25 else { return }
            last = time
            report(SpeechModelProgress(phase: phase, received: received, total: total))
        }
    }
}

// URLSession transport with an ephemeral, cookie-free, cache-free session. Each body
// streams to the downloader as it arrives; HTTPS redirects (Hugging Face's CDN) keep
// the same Range, and any non-HTTPS redirect is refused. — Claude Opus 5.5
final class URLSessionSpeechModelTransport: NSObject, SpeechModelTransport, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = URLSessionSpeechModelTransport()
    private struct Pending {
        var response: CheckedContinuation<SpeechModelHTTPResponse, Error>?
        let stream: AsyncThrowingStream<Data, Error>
        let body: AsyncThrowingStream<Data, Error>.Continuation
        let range: String?
    }
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 30
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    func send(_ request: URLRequest) async throws -> SpeechModelHTTPResponse {
        guard request.url?.scheme == "https" else { throw URLError(.unsupportedURL) }
        let (body, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let task = session.dataTask(with: request)
        let identifier = task.taskIdentifier
        continuation.onTermination = { _ in task.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { response in
                lock.withLock { pending[identifier] = Pending(response: response, stream: body, body: continuation, range: request.value(forHTTPHeaderField: "Range")) }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let entry: Pending? = lock.withLock {
            let entry = pending[dataTask.taskIdentifier]
            pending[dataTask.taskIdentifier]?.response = nil
            return entry
        }
        guard let entry, let continuation = entry.response else { completionHandler(.cancel); return }
        guard let http = response as? HTTPURLResponse else {
            continuation.resume(throwing: URLError(.badServerResponse)); completionHandler(.cancel); return
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String { headers[key.lowercased()] = "\(value)" }
        }
        continuation.resume(returning: SpeechModelHTTPResponse(status: http.statusCode, headers: headers, body: entry.stream,
                                                              cancel: { dataTask.cancel() }))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let entry = lock.withLock { pending[dataTask.taskIdentifier] }
        entry?.body.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let entry = lock.withLock { pending.removeValue(forKey: task.taskIdentifier) }
        entry?.response?.resume(throwing: error ?? URLError(.badServerResponse))
        if let error { entry?.body.finish(throwing: error) } else { entry?.body.finish() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" else { completionHandler(nil); return }
        var redirected = request
        redirected.httpShouldHandleCookies = false
        if let range = lock.withLock({ pending[task.taskIdentifier]?.range }) { redirected.setValue(range, forHTTPHeaderField: "Range") }
        completionHandler(redirected)
    }
}
