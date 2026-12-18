import Foundation
import Network

/// Finds IPP printers on the local network with Bonjour (_ipp._tcp and _ipps._tcp), the same
/// way iOS finds AirPrint printers. The TXT record gives the model, location and features.
final class PrinterDiscovery {

    private struct Service {
        var txt: [String: String]
        var endpoint: NWEndpoint
    }

    private static let types = ["_ipps._tcp", "_ipp._tcp"]
    private var browsers: [NWBrowser] = []
    /// Bonjour name -> service type -> what it advertised.
    private var services: [String: [String: Service]] = [:]
    /// "name|type" -> "192.168.1.20:631", the printer's own address for that service.
    private var resolved: [String: String] = [:]
    private var resolving: Set<String> = []
    private let onChange: ([Printer]) -> Void
    private let onScanning: (Bool) -> Void

    init(onChange: @escaping ([Printer]) -> Void, onScanning: @escaping (Bool) -> Void) {
        self.onChange = onChange
        self.onScanning = onScanning
    }

    func start() {
        stop()
        services = [:]
        onScanning(true)
        for type in Self.types {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                self?.update(type: type, results: results)
            }
            browser.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    NSLog("PrintJet: browse %@ failed: %@", type, "\(error)")
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
        // Bonjour answers arrive within a few seconds; the list keeps updating after this.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.onScanning(false) }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
    }

    private func update(type: String, results: Set<NWBrowser.Result>) {
        // Drop this type's old entries, then add what is visible now.
        for name in services.keys { services[name]?[type] = nil }
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            var txt: [String: String] = [:]
            if case let .bonjour(record) = result.metadata { txt = record.dictionary }
            services[name, default: [:]][type] = Service(txt: txt, endpoint: result.endpoint)
            resolve(name: name, type: type, endpoint: result.endpoint)
        }
        services = services.filter { !$0.value.isEmpty }
        publish()
    }

    /// One printer per Bonjour name: IPPS first when it has both (AirPrint printers expect it),
    /// with its plain IPP service and its IP address as the addresses to fall back on.
    private func publish() {
        var list: [Printer] = []
        for (name, byType) in services {
            let secure = byType["_ipps._tcp"], plain = byType["_ipp._tcp"]
            guard let main = secure ?? plain else { continue }
            var txt = plain?.txt ?? [:]
            txt.merge(main.txt) { _, new in new }
            var printer = Self.printer(name: name, secure: secure != nil, txt: txt)
            var alternates: [URL] = []
            if secure != nil, plain != nil { alternates.append(Self.bonjourURL(name: name, secure: false)) }
            for (type, service) in [("_ipp._tcp", plain), ("_ipps._tcp", secure)] {
                guard let service, let address = resolved["\(name)|\(type)"] else { continue }
                let path = (service.txt["rp"] ?? "ipp/print").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if let url = URL(string: "\(type == "_ipps._tcp" ? "ipps" : "ipp")://\(address)/\(path)") { alternates.append(url) }
            }
            printer.alternates = alternates
            list.append(printer)
        }
        onChange(list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
    }

    /// Finds the printer's IPv4 address and port for a Bonjour service by opening (and at once
    /// closing) a TCP connection to it.
    private func resolve(name: String, type: String, endpoint: NWEndpoint) {
        let key = "\(name)|\(type)"
        guard resolved[key] == nil, !resolving.contains(key) else { return }
        resolving.insert(key)
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: params)
        var done = false
        let finish: (String?) -> Void = { [weak self] address in
            guard !done else { return }
            done = true
            connection.cancel()
            self?.resolving.remove(key)
            if let address {
                self?.resolved[key] = address
                self?.publish()
            }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case let .hostPort(host, port)? = connection.currentPath?.remoteEndpoint, case let .ipv4(ip) = host {
                    let address = "\(ip)".components(separatedBy: "%")[0]
                    finish("\(address):\(port.rawValue)")
                } else {
                    finish(nil)
                }
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { finish(nil) }
    }

    /// The address AirPrint itself uses for a Bonjour printer: the service name, percent-encoded
    /// (spaces, the brackets HP puts round its code), then ._ipps._tcp.local.
    static func bonjourURL(name: String, secure: Bool) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_~")
        let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
        let service = secure ? "_ipps._tcp" : "_ipp._tcp"
        return URL(string: "\(secure ? "ipps" : "ipp")://\(encoded).\(service).local.")
            ?? URL(string: "\(secure ? "ipps" : "ipp")://printer.\(service).local.")!
    }

    static func printer(name: String, secure: Bool, txt: [String: String]) -> Printer {
        let url = bonjourURL(name: name, secure: secure)
        func flag(_ key: String) -> Bool? { txt[key].map { $0.uppercased() == "T" } }
        let title = txt["ty"]?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? name
        return Printer(
            id: name,
            name: title,
            url: url,
            location: txt["note"]?.nilIfEmpty,
            model: txt["ty"]?.nilIfEmpty,
            color: flag("Color"),
            duplex: flag("Duplex"),
            formats: (txt["pdl"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() },
            isManual: false
        )
    }

    /// A printer typed in by IP address, e.g. "192.168.1.20" or "192.168.1.20:631".
    static func manualPrinter(address: String) -> Printer? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard let host = parts.first, !host.isEmpty, parts.count <= 2,
              host.allSatisfy({ $0.isNumber || $0 == "." || $0.isLetter || $0 == "-" }) else { return nil }
        let port = parts.count == 2 ? Int(parts[1]) : 631
        guard let port, (1...65535).contains(port),
              let url = URL(string: "ipp://\(host):\(port)/ipp/print") else { return nil }
        return Printer(id: "manual:\(host):\(port)", name: String(host), url: url, location: "Added by IP",
                       model: nil, color: nil, duplex: nil, formats: [], isManual: true)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
