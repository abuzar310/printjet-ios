// Checks for the eSCL layer (Sources/PrintJet/Scan/ESCL.swift): capability and status parsing
// against HP samples, and the ScanSettings documents sent to the scanner.
//   Tests/run-scan-checks.sh
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

var failures = 0
var checks = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tests/ScanChecks/samples"
func sample(_ name: String) -> Data {
    guard let data = FileManager.default.contents(atPath: "\(dir)/\(name)") else {
        print("FAIL: missing sample \(name)"); exit(1)
    }
    return data
}

/// Every element's text by local name (last one wins), and the order the elements came in.
final class Flatten: NSObject, XMLParserDelegate {
    var values: [String: String] = [:]
    var order: [String] = []
    var namespaces: [String: String] = [:]
    private var text = ""
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        order.append(elementName)
        for (k, v) in attributes where k.hasPrefix("xmlns") { namespaces[k] = v }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { values[elementName] = t }
        text = ""
    }
}
func flatten(_ xml: String) -> Flatten? {
    let f = Flatten()
    let p = XMLParser(data: Data(xml.utf8))
    p.delegate = f
    return p.parse() ? f : nil
}

// MARK: - Capabilities: HP OfficeJet with a two-sided feeder (eSCL 2.63)

let officejet = ESCL.parseCapabilities(sample("hp-officejet-adf-capabilities.xml"))
expect(officejet != nil, "OfficeJet capabilities parse")
if let c = officejet {
    expect(c.version == "2.63", "version, not the brightness or config elements")
    expect(c.makeAndModel == "HP OfficeJet Pro 9010 series", "make and model")
    expect(c.uuid == "1c852a4d-b800-1f08-abcd-a0481c1a2b3c", "uuid")
    expect(c.sources == [.platen, .feeder], "glass and feeder")
    expect(c.feederDuplex, "two-sided feeder")
    expect(c.platen?.colorModes == ["BlackAndWhite1", "Grayscale8", "RGB24"], "glass colour modes")
    expect(c.platen?.formats == ["application/octet-stream", "image/jpeg", "application/pdf"], "formats, Ext not repeated")
    expect(c.platen?.resolutions == [75, 100, 200, 300, 600, 1200], "glass resolutions")
    expect(c.platen?.maxWidth == 2550 && c.platen?.maxHeight == 3508, "glass size")
    // The feeder's simplex caps, not the duplex block's (which lists other values on purpose).
    expect(c.feeder?.colorModes == ["Grayscale8", "RGB24"], "feeder colours from the simplex caps")
    expect(c.feeder?.resolutions == [150, 300], "feeder resolutions from the simplex caps")
    expect(c.feeder?.formats == ["image/jpeg", "application/pdf"], "feeder formats")
    expect(c.feeder?.maxHeight == 4200, "feeder takes long pages")
    expect(c.resolutions(.platen) == [150, 300, 600] || c.resolutions(.platen) == [300, 600], "offered glass resolutions")
    expect(c.resolutions(.platen) == [300, 600], "150 is not in the glass's list, so it isn't offered")
    expect(c.resolutions(.feeder) == [150, 300], "feeder: no 600")
    expect(c.colorModes(.feeder) == [.color, .gray, .blackWhite], "feeder: black & white offered (scanned in grey)")
}

// MARK: - Capabilities: flatbed-only Smart Tank (eSCL 2.0, resolution range)

let tank = ESCL.parseCapabilities(sample("hp-smarttank-flatbed-capabilities.xml"))
expect(tank != nil, "Smart Tank capabilities parse")
if let c = tank {
    expect(c.version == "2.0", "2.0")
    expect(c.sources == [.platen], "glass only")
    expect(!c.feederDuplex, "no feeder, no duplex")
    expect(c.platen?.resolutions == [150, 300, 600], "range 75-600 offers 150, 300, 600")
    expect(c.platen?.maxHeight == 3510, "max height")
    expect(c.resolutions(.feeder) == ESCL.resolutions, "no feeder caps: defaults")
}

expect(ESCL.parseCapabilities(Data("not xml".utf8)) == nil, "garbage is nil")
expect(ESCL.parseCapabilities(Data("<html><body>404</body></html>".utf8)) == nil, "an HTML page is nil")

// MARK: - Status

if let s = ESCL.parseStatus(sample("status-adf-empty.xml")) {
    expect(s.state == "Idle", "scanner state, not the job's")
    expect(s.adfState == "ScannerAdfEmpty", "feeder state after the job list")
    expect(s.isIdle && s.feederEmpty, "idle, feeder empty")
    expect(s.problem(for: .platen) == nil, "glass can scan with the feeder empty")
    expect(s.problem(for: .feeder)?.contains("feeder is empty") == true, "feeder empty message")
} else {
    expect(false, "status parses")
}
if let s = ESCL.parseStatus(sample("status-processing.xml")) {
    expect(s.state == "Processing" && !s.isIdle, "processing")
    expect(s.problem(for: .platen)?.contains("busy") == true, "busy message")
} else {
    expect(false, "processing status parses")
}

// MARK: - ScanSettings

do {
    var s = ESCL.Settings()
    s.source = .platen; s.color = .color; s.resolution = 300; s.size = .a4
    let xml = ESCL.scanSettingsXML(s, caps: officejet)
    let f = flatten(xml)
    expect(f != nil, "settings are well-formed XML")
    if let f {
        expect(f.order.first == "scan:ScanSettings", "root element")
        expect(f.namespaces["xmlns:scan"] == ESCL.scanNS && f.namespaces["xmlns:pwg"] == ESCL.pwgNS, "namespaces")
        expect(f.values["pwg:Version"] == "2.63", "the scanner's own version")
        expect(f.values["pwg:InputSource"] == "Platen", "platen")
        expect(f.values["scan:ColorMode"] == "RGB24", "colour")
        expect(f.values["scan:Intent"] == "Photo", "colour scans use the photo intent")
        expect(f.values["scan:XResolution"] == "300" && f.values["scan:YResolution"] == "300", "300 dpi")
        expect(f.values["pwg:Width"] == "2480" && f.values["pwg:Height"] == "3508", "A4 in 300ths")
        expect(f.values["pwg:ContentRegionUnits"] == "escl:ThreeHundredthsOfInches", "units")
        expect(f.values["pwg:DocumentFormat"] == "image/jpeg", "JPEG pages")
        expect(f.values["scan:DocumentFormatExt"] == "image/jpeg", "2.63 gets DocumentFormatExt")
        expect(f.values["scan:Duplex"] == nil, "no duplex from the glass")
        // ScanRegion's children come before InputSource, as in the spec's examples.
        let region = f.order.firstIndex(of: "pwg:ScanRegions") ?? 99, input = f.order.firstIndex(of: "pwg:InputSource") ?? -1
        expect(region < input, "element order")
    }
}

do {
    var s = ESCL.Settings()
    s.source = .feeder; s.color = .blackWhite; s.resolution = 600; s.size = .letter; s.duplex = true
    let f = flatten(ESCL.scanSettingsXML(s, caps: officejet))
    expect(f?.values["pwg:InputSource"] == "Feeder", "feeder")
    expect(f?.values["scan:ColorMode"] == "Grayscale8", "B&W in grey when the feeder has no 1-bit mode")
    expect(f?.values["scan:Intent"] == "Document", "document intent")
    expect(f?.values["scan:XResolution"] == "300", "600 moved to the feeder's nearest, 300")
    expect(f?.values["pwg:Width"] == "2550" && f?.values["pwg:Height"] == "3300", "Letter")
    expect(f?.values["scan:Duplex"] == "true", "two-sided")
}

do {
    var s = ESCL.Settings()
    s.source = .platen; s.color = .blackWhite; s.resolution = 150; s.size = .a4
    let f = flatten(ESCL.scanSettingsXML(s, caps: officejet))
    expect(f?.values["scan:ColorMode"] == "BlackAndWhite1", "1-bit on the glass, which has it")
    expect(f?.values["scan:XResolution"] == "200" || f?.values["scan:XResolution"] == "100", "150 moved to a listed one")
}

do {
    var s = ESCL.Settings()
    s.source = .platen; s.color = .gray; s.resolution = 600; s.size = .a4
    let f = flatten(ESCL.scanSettingsXML(s, caps: tank))
    expect(f?.values["pwg:Version"] == "2.0", "2.0")
    expect(f?.values["scan:DocumentFormatExt"] == nil, "no DocumentFormatExt before 2.1")
    expect(f?.values["scan:ColorMode"] == "Grayscale8", "grey")
    expect(f?.values["scan:XResolution"] == "600", "600 inside the range")
    expect(f?.values["pwg:Height"] == "3508", "A4 fits under 3510")
}

do {
    // A smaller glass clips the region; no capabilities sends the request as asked.
    var narrow = ESCL.Capabilities()
    narrow.platen = ESCL.InputCaps(colorModes: ["RGB24"], formats: ["application/pdf"], resolutions: [300], maxWidth: 2400, maxHeight: 3300)
    let f = flatten(ESCL.scanSettingsXML(ESCL.Settings(source: .platen, color: .gray, resolution: 600, size: .a4, duplex: false), caps: narrow))
    expect(f?.values["pwg:Width"] == "2400" && f?.values["pwg:Height"] == "3300", "clipped to the glass")
    expect(f?.values["pwg:DocumentFormat"] == "application/pdf", "PDF when there's no JPEG")
    expect(f?.values["scan:ColorMode"] == "RGB24", "the only mode")
    expect(f?.values["scan:XResolution"] == "300", "the only resolution")
    let none = flatten(ESCL.scanSettingsXML(ESCL.Settings(source: .feeder, color: .blackWhite, resolution: 150, size: .a4, duplex: true), caps: nil))
    expect(none?.values["scan:ColorMode"] == "BlackAndWhite1" && none?.values["scan:XResolution"] == "150", "no caps: as asked")
    expect(none?.values["scan:Duplex"] == nil, "no caps: no duplex")
}

// MARK: - Helpers

expect(ESCL.versionAtLeast("2.63", 2, 1) && ESCL.versionAtLeast("2.1", 2, 1) && !ESCL.versionAtLeast("2.0", 2, 1), "versions")
expect(ESCL.versionAtLeast("3", 2, 1), "major only")
expect(ESCL.closest(150, in: [75, 100, 200, 300]) == 100 || ESCL.closest(150, in: [75, 100, 200, 300]) == 200, "closest")
let base = URL(string: "https://192.168.1.58:443/eSCL")!
expect(ESCL.jobURL(location: "/eSCL/ScanJobs/abc", base: base)?.absoluteString == "https://192.168.1.58:443/eSCL/ScanJobs/abc", "relative Location")
expect(ESCL.jobURL(location: "http://localhost:8080/eSCL/ScanJobs/abc", base: base)?.absoluteString == "https://192.168.1.58:443/eSCL/ScanJobs/abc", "absolute Location on another origin")
expect(ESCL.jobURL(location: "eSCL/ScanJobs/x", base: base)?.path == "/eSCL/ScanJobs/x", "no leading slash")
expect(ESCL.jobURL(location: "  ", base: base) == nil, "empty Location")

print("\(checks - failures)/\(checks) scan checks passed")
exit(failures == 0 ? 0 : 1)
