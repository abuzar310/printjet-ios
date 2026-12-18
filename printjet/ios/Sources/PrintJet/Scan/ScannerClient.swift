import Foundation

/// A scanner's eSCL root, e.g. https://192.168.1.58:443/eSCL.
struct Scanner: Identifiable, Hashable {
    /// Bonjour service name, or "printer:<host>" when found through the chosen printer.
    var id: String
    var name: String
    var base: URL
    /// Other roots for the same scanner (its other Bonjour service, plain HTTP), tried in turn.
    var alternates: [URL] = []
    /// From Bonjour's TXT record: "platen", "adf" or "platen,adf". Empty when unknown.
    var inputs: String = ""
    var host: String { base.host ?? "" }

    var allBases: [URL] {
        var seen = Set<String>()
        return ([base] + alternates).filter { seen.insert($0.absoluteString).inserted }
    }
}

enum ScanError: LocalizedError {
    case unreachable
    case busy
    case refused(Int)
    case notReady(String)
    case nothingScanned
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unreachable: "The scanner didn't answer. Check that the printer is on and on the same Wi-Fi."
        case .busy: "The scanner is busy with another job. Try again in a moment."
        case .refused(let code): "The scanner refused these settings (HTTP \(code)). Try another resolution or colour."
        case .notReady(let why): why
        case .nothingScanned: "The scanner finished without sending a page."
        case .cancelled: "Scan cancelled."
        }
    }
}

/**
 Talks eSCL to one scanner over HTTP or HTTPS. Printers and scanners on a home network use
 self-signed certificates, so a certificate is accepted only for a local address (a private IP or
 a .local name); anything else gets the normal checks.
 */
final class ScannerClient {

    let base: URL
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        // Each request sets its own; this is the longest (NextDocument while a page is scanned).
        config.timeoutIntervalForRequest = 300
        // A 600 dpi page from the glass can take a minute and more before its first byte.
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 2
        // A separate delegate object: the session keeps its delegate alive, so the client can go.
        return URLSession(configuration: config, delegate: LocalTrust(), delegateQueue: nil)
    }()

    init(base: URL) {
        self.base = base
    }

    deinit { session.invalidateAndCancel() }

    private func url(_ path: String) -> URL { base.appendingPathComponent(path) }

    func capabilities(timeout: TimeInterval = 6) async throws -> ESCL.Capabilities {
        var request = URLRequest(url: url("ScannerCapabilities"))
        request.timeoutInterval = timeout
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let caps = ESCL.parseCapabilities(data) else {
            throw ScanError.unreachable
        }
        return caps
    }

    func status() async -> ESCL.Status? {
        var request = URLRequest(url: url("ScannerStatus"))
        request.timeoutInterval = 6
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return ESCL.parseStatus(data)
    }

    /// Starts a job; returns where its pages are.
    func start(_ xml: String) async throws -> URL {
        var request = URLRequest(url: url("ScanJobs"))
        request.httpMethod = "POST"
        request.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(xml.utf8)
        request.timeoutInterval = 30
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            if (error as? URLError)?.code == .cancelled { throw ScanError.cancelled }
            throw ScanError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw ScanError.unreachable }
        switch http.statusCode {
        case 200, 201:
            guard let location = http.value(forHTTPHeaderField: "Location"),
                  let job = ESCL.jobURL(location: location, base: base) else { throw ScanError.refused(http.statusCode) }
            return job
        case 503: throw ScanError.busy
        // HP answers 409 Conflict when the feeder is empty or the scanner is in use.
        case 409: throw ScanError.notReady("The scanner couldn't start. If you're using the feeder, check that it has paper, then try again.")
        default: throw ScanError.refused(http.statusCode)
        }
    }

    /**
     The job's next page, written to a file in [folder]. Nil when there are no more pages (404,
     or 410 on some models). The scanner answers 503 while the page is still being scanned on
     some models: that is retried for up to a minute.
     */
    func nextDocument(_ job: URL, into folder: URL) async throws -> (file: URL, mime: String)? {
        var request = URLRequest(url: job.appendingPathComponent("NextDocument"))
        request.timeoutInterval = 300
        for attempt in 0..<30 {
            try Task.checkCancellation()
            let file: URL, response: URLResponse
            do {
                (file, response) = try await session.download(for: request)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw ScanError.cancelled }
                throw ScanError.unreachable
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200:
                let mime = (response.mimeType ?? "").lowercased()
                let ext = mime.contains("pdf") ? "pdf" : "jpg"
                let dest = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                try FileManager.default.moveItem(at: file, to: dest)
                return (dest, mime)
            case 404, 410:
                try? FileManager.default.removeItem(at: file)
                return nil
            case 503 where attempt < 29:
                try? FileManager.default.removeItem(at: file)
                try await Task.sleep(for: .seconds(2))
            default:
                try? FileManager.default.removeItem(at: file)
                throw ScanError.refused(code)
            }
        }
        return nil
    }

    func cancel(_ job: URL) async {
        var request = URLRequest(url: job)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 6
        _ = try? await session.data(for: request)
    }

    /// A private IPv4 address (10/8, 172.16/12, 192.168/16, 169.254/16), an IPv6 link-local or
    /// unique-local one, or a Bonjour .local name.
    static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            switch (parts[0], parts[1]) {
            case (10, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        return h.hasPrefix("fe80:") || h.hasPrefix("fd") || h.hasPrefix("fc")
    }
}

/// Accepts the self-signed certificate of a scanner on the local network.
private final class LocalTrust: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              ScannerClient.isLocal(challenge.protectionSpace.host) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
