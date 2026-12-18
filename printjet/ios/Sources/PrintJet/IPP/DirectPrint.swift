import UIKit

/// How the current (or last) job is being sent, for the job's steps.
struct DirectJobStatus: Equatable {
    enum Path: Equatable { case ipp, airPrint }
    var path: Path
    /// "PWG raster, 300 dpi"
    var format: String?
    var line: String
    var percent: Int?
    /// What the printer says about the job afterwards (Get-Job-Attributes).
    var printerState: String?
    /// Why the job went by AirPrint, or what went wrong.
    var note: String?

    var summary: String {
        var parts = [path == .ipp ? "Direct IPP" : "AirPrint"]
        if let format { parts.append(format) }
        parts.append(percent.map { "\(line) \($0)%" } ?? line)
        if let printerState { parts.append(printerState) }
        return parts.joined(separator: " · ") + (note.map { "\n" + $0 } ?? "")
    }
}

/**
 Direct IPP for every printer with a known IP address: status and ink levels for the details
 screen, and jobs sent straight to the printer (PDF, or PWG/Apple raster drawn from the pages),
 the way the Android app prints. AirPrint takes over when the direct path can't be used.
 */
@MainActor
final class IppCenter: ObservableObject {

    static let shared = IppCenter()

    /// The last IPP answer from each printer (by Printer.id).
    struct Report: Equatable {
        var date: Date
        var info: IppPrinterInfo?
        var endpoint: IppEndpoint?
        var attempts: [IppAttempt]
        /// The last direct job's problem, when AirPrint had to take over.
        var lastError: String?
    }

    @Published private(set) var reports: [String: Report] = [:]
    @Published private(set) var job: DirectJobStatus?
    private var asking: [String: Task<IppClient.Found?, Never>] = [:]
    private var watcher: Task<Void, Never>?
    /// The running direct job's progress hook (the Live Activity), and the last 10% step given to it.
    private var onPercent: ((Int) -> Void)?
    private var sentStep = -1

    private init() {}

    // MARK: - Asking the printer

    /// Get-Printer-Attributes at the printer's plain-IPP addresses: status, ink and formats.
    @discardableResult
    func refresh(_ p: Printer) async -> IppClient.Found? {
        if let running = asking[p.id] { return await running.value }
        let endpoints = IppEndpoint.candidates(p.allURLs)
        let task = Task { @MainActor () -> IppClient.Found? in
            var found: IppClient.Found?
            var attempts: [IppAttempt] = []
            if !endpoints.isEmpty { (found, attempts) = await IppClient.find(endpoints) }
            var r = self.reports[p.id] ?? Report(date: Date(), attempts: [])
            r.date = Date()
            r.attempts = attempts
            r.info = found?.info
            r.endpoint = found?.endpoint
            self.reports[p.id] = r
            return found
        }
        asking[p.id] = task
        let found = await task.value
        asking[p.id] = nil
        return found
    }

    // MARK: - Sending

    enum Outcome {
        case sent(String)
        /// The printer may have the job: not sent again by AirPrint.
        case uncertain(String)
        /// Nothing was printed; AirPrint can try.
        case unavailable(String)
    }

    /**
     Sends the job's PDF: direct IPP first, AirPrint if that can't be used. [onPercent] gets the
     share of the job sent (direct IPP only), for the Live Activity.
     */
    func send(_ pdf: URL, title: String, photos: Bool, options: PrintOptions, duplex: FlipEdge?,
              to printer: Printer, onPercent: @escaping (Int) -> Void) async -> (Bool, String) {
        watcher?.cancel()
        job = DirectJobStatus(path: .ipp, line: "Finding the printer")
        let outcome = await sendDirect(pdf, title: title, options: options, duplex: duplex, printer: printer, onPercent: onPercent)
        switch outcome {
        case .sent(let message):
            reports[printer.id]?.lastError = nil
            return (true, message)
        case .uncertain(let message):
            job?.note = message
            reports[printer.id]?.lastError = message
            return (false, message)
        case .unavailable(let why):
            NSLog("PrintJet: direct IPP not used for %@: %@", printer.name, why)
            reports[printer.id]?.lastError = why
            job = DirectJobStatus(path: .airPrint, line: "Sending", note: "Direct IPP: \(why)")
            let (ok, message) = await airPrint(pdf, title: title, photos: photos, options: options, duplex: duplex, printer: printer)
            job?.line = ok ? "Sent" : "Not sent"
            return (ok, message)
        }
    }

    private func airPrint(_ pdf: URL, title: String, photos: Bool, options: PrintOptions, duplex: FlipEdge?,
                          printer: Printer) async -> (Bool, String) {
        await withCheckedContinuation { done in
            var answered = false
            Printing.send(pdf, title: title, photos: photos, options: options, duplex: duplex, to: printer) { ok, message in
                guard !answered else { return }
                answered = true
                done.resume(returning: (ok, message))
            }
        }
    }

    private func sendDirect(_ pdf: URL, title: String, options: PrintOptions, duplex: FlipEdge?,
                            printer: Printer, onPercent: @escaping (Int) -> Void) async -> Outcome {
        guard let found = await refresh(printer) else {
            let last = reports[printer.id]?.attempts.last
            return .unavailable(last.map { "\($0.detail) at \(Self.show($0.url))" } ?? "no IP address for the printer yet")
        }
        let endpoint = found.endpoint, info = found.info
        let formats = info.formats.isEmpty ? printer.formats : info.formats
        guard let format = DirectFormat.choose(formats) else {
            return .unavailable("it takes only \(formats.joined(separator: ", "))")
        }
        if info.acceptingJobs == false { return .unavailable("the printer isn't accepting jobs") }

        // Validate-Job: settings the printer refuses are dropped (it uses its own defaults).
        var settings = IppJobSettings(options: options, duplex: duplex, info: info)
        let validate = IppRequest.job(.validateJob, endpoint: endpoint, format: format, title: title,
                                      settings: settings, version: found.version)
        job?.line = "Checking the settings"
        switch await IppClient.post(validate.encoded, to: endpoint.httpURL, timeout: 10) {
        case .failure(let f):
            return .unavailable("Validate-Job: \(f.message)")
        case .success(let reply):
            guard reply.http == 200, let ipp = reply.ipp else { return .unavailable("Validate-Job: HTTP \(reply.http)") }
            if ipp.status == IppStatus.attributesNotSupported {
                settings = IppJobSettings()
            } else if !ipp.ok && ipp.status != IppStatus.operationNotSupported {
                return .unavailable("Validate-Job: \(IppStatus.name(ipp.status))")
            }
        }

        // The request and the document go in one file, uploaded with a fixed length.
        let raster = format == .pdf ? nil : RasterChoice.choose(format: format, info: info, wantColor: options.color == .color)
        job?.format = format.label + (raster.map { ", \($0.dpi) dpi" + ($0.color ? "" : ", grey") } ?? "")
        let header = IppRequest.job(.printJob, endpoint: endpoint, format: format, title: title,
                                    settings: settings, version: found.version).encoded
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ipp-job-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            if let raster {
                job?.line = "Preparing pages"
                let paper = options.paper
                try await Task.detached(priority: .userInitiated) {
                    try RasterRenderer.write(pdf: pdf, header: header, to: file, format: format, choice: raster,
                                             paper: paper, duplex: duplex) { page, of in
                        Task { @MainActor in IppCenter.shared.job?.line = "Preparing page \(page) of \(of)" }
                    }
                }.value
            } else {
                // The PDF is streamed from its file after the request, not loaded whole.
                guard FileManager.default.createFile(atPath: file.path, contents: header) else {
                    throw RasterRenderer.Failure(errorDescription: "there wasn't room to keep the job")
                }
                let out = try FileHandle(forWritingTo: file)
                defer { try? out.close() }
                try out.seekToEnd()
                let input = try FileHandle(forReadingFrom: pdf)
                defer { try? input.close() }
                while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try out.write(contentsOf: chunk)
                }
            }
        } catch {
            return .unavailable("couldn't prepare the job: \(error.localizedDescription)")
        }

        job?.line = "Sending"
        job?.percent = 0
        self.onPercent = onPercent
        sentStep = -1
        defer { self.onPercent = nil }
        let progress: @Sendable (Int) -> Void = { percent in
            Task { @MainActor in IppCenter.shared.sent(percent) }
        }
        var version = found.version
        var result = await IppClient.post(file: file, to: endpoint.httpURL, progress: progress)
        if case let .success(reply) = result, reply.ipp?.status == IppStatus.versionNotSupported, version == 0x0101,
           let handle = try? FileHandle(forUpdating: file) {
            // Only the version differs: rewrite the first two bytes and send again.
            version = 0x0200
            try? handle.seek(toOffset: 0)
            try? handle.write(contentsOf: Data([0x02, 0x00]))
            try? handle.close()
            result = await IppClient.post(file: file, to: endpoint.httpURL, progress: progress)
        }
        job?.percent = nil

        switch result {
        case .failure(let f):
            if f.mayHaveArrived {
                job?.line = "No reply"
                return .uncertain("The whole job reached \(printer.name), but it didn't reply (\(f.message)). Check the printer before sending it again.")
            }
            return .unavailable("Print-Job: \(f.message)")
        case .success(let reply):
            guard reply.http == 200 else { return .unavailable("Print-Job: HTTP \(reply.http)") }
            guard let ipp = reply.ipp else {
                job?.line = "Unreadable reply"
                return .uncertain("\(printer.name) took the job but its reply couldn't be read. Check the printer before sending it again.")
            }
            guard ipp.ok else { return .unavailable("Print-Job: \(IppStatus.name(ipp.status)) (\(String(format: "0x%04X", ipp.status)))") }
            let jobID = ipp.int("job-id")
            job?.line = "Accepted" + (jobID.map { " as job \($0)" } ?? "")
            if let jobID { watch(jobID, at: endpoint, version: version) }
            return .sent("Sent to \(printer.name) over IPP. It should come out in a moment.")
        }
    }

    private func sent(_ percent: Int) {
        guard job?.percent != nil else { return }
        job?.percent = percent
        // The Live Activity in 10% steps: iOS limits how often it may change.
        if percent / 10 != sentStep {
            sentStep = percent / 10
            onPercent?(percent)
        }
    }

    /// Follows the job at the printer (Get-Job-Attributes) for a few minutes, while the app runs.
    private func watch(_ jobID: Int, at endpoint: IppEndpoint, version: UInt16) {
        watcher?.cancel()
        watcher = Task { @MainActor [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                let request = IppRequest.jobAttributes(endpoint, jobID: jobID, version: version).encoded
                guard case let .success(reply) = await IppClient.post(request, to: endpoint.httpURL),
                      let ipp = reply.ipp, ipp.ok, let state = ipp.int("job-state") else { continue }
                guard !Task.isCancelled, self?.job?.path == .ipp else { return }
                self?.job?.printerState = IppJobState.label(state)
                if IppJobState.isFinal(state) { return }
            }
        }
    }

    static func show(_ url: URL) -> String {
        "\(url.host ?? url.absoluteString)\(url.port.map { ":\($0)" } ?? "")"
    }

    // MARK: - Screenshot mode

    func installDemo(printerID: String) {
        let url = URL(string: "http://192.168.1.58:631/ipp/print")!
        var info = IppPrinterInfo(IppResponse(version: 0x0200, status: 0, requestID: 1, attributes: [:]))
        info.state = 3
        info.reasons = ["marker-supply-low-warning"]
        info.formats = ["image/urf", "image/pwg-raster", "image/jpeg"]
        info.markers = [
            PrinterMarker(name: "Black ink", level: 72, colors: ["#000000"], type: "ink"),
            PrinterMarker(name: "Cyan ink", level: 45, colors: ["#00FFFF"], type: "ink"),
            PrinterMarker(name: "Magenta ink", level: 8, colors: ["#FF00FF"], type: "ink", lowLevel: 10),
            PrinterMarker(name: "Yellow ink", level: 63, colors: ["#FFFF00"], type: "ink"),
        ]
        reports[printerID] = Report(date: Date(), info: info, endpoint: IppEndpoint(host: "192.168.1.58", port: 631, path: "ipp/print"),
                                    attempts: [IppAttempt(url: url, ok: true, detail: IppClient.summary(info))])
    }

    func installDemoJob() {
        job = DirectJobStatus(path: .ipp, format: "PWG raster, 300 dpi", line: "Sending", percent: 62)
    }
}

// MARK: - Drawing raster pages

/// Draws the job's PDF pages into PWG or Apple raster, one page in memory at a time.
enum RasterRenderer {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    /// Writes [header] then the raster to [file]. Blocking: run it off the main thread.
    static func write(pdf: URL, header: Data, to file: URL, format: DirectFormat, choice: RasterChoice,
                      paper: Paper, duplex: FlipEdge?, onPage: (Int, Int) -> Void) throws {
        guard let doc = CGPDFDocument(pdf as CFURL), doc.numberOfPages > 0 else {
            throw Failure(errorDescription: "the pages couldn't be read")
        }
        // Whole points and pixels, as on Android (300 dpi A4: 2479 × 3508).
        let widthPt = Int(paper.size.width.rounded()), heightPt = Int(paper.size.height.rounded())
        let w = widthPt * choice.dpi / 72, h = heightPt * choice.dpi / 72
        let color = choice.color
        let space = color ? CGColorSpace(name: CGColorSpace.sRGB) : CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
        let bytesPerRow = color ? w * 4 : w
        guard let space,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space,
                                  bitmapInfo: color ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else {
            throw Failure(errorDescription: "there wasn't enough memory for a \(w) × \(h) page")
        }
        let base = data.assumingMemoryBound(to: UInt8.self)
        ctx.interpolationQuality = .high

        func draw(_ number: Int) {
            autoreleasepool {
                ctx.saveGState()
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                if let page = doc.page(at: number) {
                    let box = page.getBoxRect(.mediaBox)
                    ctx.scaleBy(x: CGFloat(w) / box.width, y: CGFloat(h) / box.height)
                    ctx.translateBy(x: -box.minX, y: -box.minY)
                    ctx.drawPDFPage(page)
                }
                ctx.restoreGState()
            }
        }

        guard FileManager.default.createFile(atPath: file.path, contents: header) else {
            throw Failure(errorDescription: "there wasn't room to keep the job")
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let sink = RasterSink { try handle.write(contentsOf: Data($0)) }

        let count = doc.numberOfPages
        let pages = (1...count).map { number in
            RasterPage(width: w, height: h, dpi: choice.dpi, color: color) { y, into in
                // The encoder asks for row 0 first on every page.
                if y == 0 { draw(number) }
                let row = base + y * bytesPerRow
                if color {
                    for x in 0..<w {
                        into[x * 3] = row[x * 4]
                        into[x * 3 + 1] = row[x * 4 + 1]
                        into[x * 3 + 2] = row[x * 4 + 2]
                    }
                } else {
                    memcpy(into.baseAddress!, row, w)
                }
            }
        }
        let sheet = RasterSheet(widthPoints: widthPt, heightPoints: heightPt, mediaKeyword: paper.pwgKeyword,
                                duplex: duplex != nil, tumble: duplex == .short)
        if format == .pwg {
            try Raster.writePwg(sink, sheet: sheet, pages: pages) { onPage($0 + 1, count) }
        } else {
            try Raster.writeUrf(sink, sheet: sheet, pages: pages) { onPage($0 + 1, count) }
        }
    }
}
