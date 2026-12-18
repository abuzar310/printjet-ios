import Foundation
import UIKit

/*
 "Check my printer" (CheckPrinterIntent): the printer's state and ink levels, read with one IPP
 Get-Printer-Attributes request, the way the Android app reads them. It runs without opening
 PrintJet, so it has no Bonjour scan to lean on: it asks the printer's IP addresses that PrintJet
 saw last time (IntentPrinterStore), then falls back to AirPrint's own contact check, which
 understands Bonjour names but tells only whether the printer answered.

 Kept small and separate from the print path on purpose. When the direct IPP client
 (branch claude/ios-ipp-direct) is merged, this can call its Get-Printer-Attributes instead.
 */

/// One ink or toner supply, from marker-names, marker-levels and marker-colors.
struct InkLevel: Hashable, Identifiable {
    var name: String
    /// 0-100, or nil when the printer doesn't know (IPP sends -1, -2 or -3).
    var level: Int?
    /// "#RRGGBB" values: one for most supplies, three for a tri-colour cartridge.
    var colors: [String]
    /// The printer's own "low" mark, when it sends marker-low-levels.
    var lowMark: Int?

    var id: String { name + colors.joined() }

    var isLow: Bool {
        guard let level else { return false }
        return level <= (lowMark ?? 10)
    }

    /// "Black", "Cyan", "Tri-color": the printer's name made readable.
    var label: String {
        let lower = name.lowercased()
        for known in ["black", "cyan", "magenta", "yellow"] where lower.contains(known) {
            return known.capitalized
        }
        if lower.contains("tri") || lower.contains("color") || lower.contains("colour") || colors.count > 1 { return "Colour" }
        return name.isEmpty ? "Ink" : name
    }
}

struct PrinterStatus: Hashable {
    enum State: Hashable {
        case idle, printing, stopped
        /// It answered AirPrint's check, but didn't say more.
        case answering
        case unreachable
    }

    var state: State
    /// printer-state-reasons, without "none".
    var reasons: [String] = []
    var inks: [InkLevel] = []

    var isReachable: Bool { state != .unreachable }

    var headline: String {
        switch state {
        case .idle, .answering: return problems.isEmpty ? "Ready" : "Needs attention"
        case .printing: return "Printing"
        case .stopped: return "Stopped"
        case .unreachable: return "Not responding"
        }
    }

    /// printer-state-reasons a person can act on, in plain words.
    var problems: [String] {
        var out: [String] = []
        for reason in reasons {
            let key = reason.replacingOccurrences(of: "-error", with: "")
                .replacingOccurrences(of: "-warning", with: "")
            guard !reason.hasSuffix("-report") else { continue }
            let text: String?
            switch key {
            case "media-empty", "media-needed", "input-tray-missing": text = "Out of paper"
            case "media-jam": text = "Paper jam"
            case "door-open", "cover-open", "interlock-open": text = "A cover is open"
            case "marker-supply-empty", "toner-empty": text = "Out of ink"
            case "marker-supply-low", "toner-low": text = "Ink is low"
            case "offline", "shutdown": text = "Offline"
            case "paused", "moving-to-paused": text = "Paused"
            default: text = nil
            }
            if let text, !out.contains(text) { out.append(text) }
        }
        return out
    }
}

enum PrinterStatusProbe {

    /// Asks [printer] for its state and ink levels: IPP first, then AirPrint's check. Gives up
    /// within about 20 seconds, inside the time iOS allows an intent.
    static func check(_ printer: Printer) async -> PrinterStatus {
        for target in ippTargets(for: printer).prefix(3) {
            if let status = await query(http: target.http, printerURI: target.uri) { return status }
        }
        for url in printer.allURLs.prefix(2) {
            if await contact(url, timeout: 5) { return PrinterStatus(state: .answering) }
        }
        return PrinterStatus(state: .unreachable)
    }

    /// The printer's addresses that can be asked over plain HTTP: IP addresses and host names,
    /// not Bonjour service names (those only AirPrint can resolve). IPPS addresses are asked on
    /// the plain IPP port, which HP and most AirPrint printers also serve.
    static func ippTargets(for printer: Printer) -> [(http: URL, uri: String)] {
        var out: [(http: URL, uri: String)] = []
        var seen = Set<String>()
        for url in printer.allURLs {
            guard let host = url.host, !host.contains("._tcp"), !host.isEmpty else { continue }
            let port = url.scheme == "ipps" ? 631 : (url.port ?? 631)
            let path = url.path.isEmpty ? "/ipp/print" : url.path
            let hostPart = host.contains(":") ? "[\(host)]" : host
            guard let http = URL(string: "http://\(hostPart):\(port)\(path)"),
                  seen.insert(http.absoluteString).inserted else { continue }
            out.append((http, "ipp://\(hostPart):\(port)\(path)"))
        }
        return out
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func query(http: URL, printerURI: String) async -> PrinterStatus? {
        var request = URLRequest(url: http)
        request.httpMethod = "POST"
        request.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        request.httpBody = IPPStatusMessage.request(printerURI: printerURI)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let attributes = IPPStatusMessage.parse(data) else { return nil }
        return IPPStatusMessage.status(from: attributes)
    }

    /// AirPrint's own "is it there" check, cut off after [timeout] seconds.
    @MainActor
    static func contact(_ url: URL, timeout: Double) async -> Bool {
        await withCheckedContinuation { done in
            var finished = false
            let finish: (Bool) -> Void = { ok in
                guard !finished else { return }
                finished = true
                done.resume(returning: ok)
            }
            UIPrinter(url: url).contactPrinter { ok in
                DispatchQueue.main.async { finish(ok) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}

/// The few bytes of IPP/1.1 this needs: a Get-Printer-Attributes request and its answer.
enum IPPStatusMessage {

    enum Value: Hashable {
        case integer(Int)
        case text(String)
        case other
    }

    static let wanted = ["printer-state", "printer-state-reasons", "marker-names", "marker-levels",
                         "marker-colors", "marker-low-levels", "marker-types"]

    static func request(printerURI: String) -> Data {
        var d = Data([0x01, 0x01, 0x00, 0x0B, 0x00, 0x00, 0x00, 0x01, 0x01])
        func attribute(_ tag: UInt8, _ name: String, _ value: String) {
            d.append(tag)
            let n = Array(name.utf8), v = Array(value.utf8)
            d.append(contentsOf: [UInt8(n.count >> 8), UInt8(n.count & 0xFF)] + n)
            d.append(contentsOf: [UInt8(v.count >> 8), UInt8(v.count & 0xFF)] + v)
        }
        attribute(0x47, "attributes-charset", "utf-8")
        attribute(0x48, "attributes-natural-language", "en")
        attribute(0x45, "printer-uri", printerURI)
        for (i, name) in wanted.enumerated() {
            attribute(0x44, i == 0 ? "requested-attributes" : "", name)
        }
        d.append(0x03)
        return d
    }

    /// The answer's attributes by name, or nil when it isn't a successful IPP response.
    static func parse(_ data: Data) -> [String: [Value]]? {
        let b = [UInt8](data)
        guard b.count >= 9, b[0] >= 1 else { return nil }
        let status = Int(b[2]) << 8 | Int(b[3])
        guard status < 0x0100 else { return nil }
        var out: [String: [Value]] = [:]
        var i = 8, last = ""
        func u16(_ at: Int) -> Int? { at + 1 < b.count ? Int(b[at]) << 8 | Int(b[at + 1]) : nil }
        while i < b.count {
            let tag = b[i]
            i += 1
            if tag == 0x03 { break }
            if tag < 0x10 { continue }   // the start of another attribute group
            guard let nameLength = u16(i), i + 2 + nameLength <= b.count else { return out }
            let name = String(decoding: b[(i + 2)..<(i + 2 + nameLength)], as: UTF8.self)
            i += 2 + nameLength
            guard let valueLength = u16(i), i + 2 + valueLength <= b.count else { return out }
            let raw = b[(i + 2)..<(i + 2 + valueLength)]
            i += 2 + valueLength
            if !name.isEmpty { last = name }
            let value: Value
            switch tag {
            case 0x21 where raw.count == 4, 0x23 where raw.count == 4:
                value = .integer(Int(Int32(bitPattern: raw.reduce(0) { $0 << 8 | UInt32($1) })))
            case 0x41...0x49:
                value = .text(String(decoding: raw, as: UTF8.self))
            default:
                value = .other
            }
            out[last, default: []].append(value)
        }
        return out
    }

    static func status(from a: [String: [Value]]) -> PrinterStatus {
        func ints(_ name: String) -> [Int] { (a[name] ?? []).compactMap { if case let .integer(v) = $0 { v } else { nil } } }
        func texts(_ name: String) -> [String] { (a[name] ?? []).compactMap { if case let .text(v) = $0 { v } else { nil } } }

        let state: PrinterStatus.State
        switch ints("printer-state").first {
        case 4: state = .printing
        case 5: state = .stopped
        default: state = .idle
        }
        let names = texts("marker-names"), levels = ints("marker-levels")
        let colors = texts("marker-colors"), lows = ints("marker-low-levels"), types = texts("marker-types")
        var inks: [InkLevel] = []
        for (i, name) in names.enumerated() {
            // Waste-ink boxes and other non-ink supplies are left out.
            if i < types.count, !(types[i].contains("ink") || types[i].contains("toner")) || types[i].hasPrefix("waste") { continue }
            let level = i < levels.count && levels[i] >= 0 ? min(levels[i], 100) : nil
            let hex = i < colors.count ? colors[i] : ""
            let parts = hex.split(separator: "#").map { "#" + $0 }.filter { $0.count == 7 }
            inks.append(InkLevel(name: name, level: level, colors: parts, lowMark: i < lows.count && lows[i] > 0 ? lows[i] : nil))
        }
        return PrinterStatus(state: state, reasons: texts("printer-state-reasons").filter { $0 != "none" }, inks: inks)
    }
}
