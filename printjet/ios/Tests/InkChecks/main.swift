import Foundation

// Checks for the ink helpers (Sources/PrintJet/IPP/InkSupply.swift) and how marker-levels are
// read (IppPrinterInfo): friendly names, negative levels, ink-tank printers, outlines.
//   Tests/run-ink-checks.sh

var failures = 0
var checks = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
func expectEqual<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
    expect(got == want, "got \(got), want \(want)", line: line)
}

// MARK: - Names

expectEqual(InkSupply.friendlyName("cyan ink"), "Cyan")
expectEqual(InkSupply.friendlyName("magenta ink"), "Magenta")
expectEqual(InkSupply.friendlyName("yellow ink"), "Yellow")
expectEqual(InkSupply.friendlyName("black ink"), "Black")
expectEqual(InkSupply.friendlyName("Black Cartridge"), "Black")
expectEqual(InkSupply.friendlyName("black ink cartridge"), "Black")
expectEqual(InkSupply.friendlyName("Tri-color Cartridge"), "Tri-colour")
expectEqual(InkSupply.friendlyName("TRI-COLOR"), "Tri-colour")
expectEqual(InkSupply.friendlyName("tricolor ink"), "Tri-colour")
expectEqual(InkSupply.friendlyName("Color"), "Colour")
expectEqual(InkSupply.friendlyName("BLACK"), "Black")
expectEqual(InkSupply.friendlyName("Black Toner"), "Black")
expectEqual(InkSupply.friendlyName("photo black ink"), "Photo black")
expectEqual(InkSupply.friendlyName("PGBK"), "Pigment black")
expectEqual(InkSupply.friendlyName("BK"), "Black")
expectEqual(InkSupply.friendlyName("PGBK ink"), "Pigment black")
expectEqual(InkSupply.friendlyName("  cyan   ink "), "Cyan")
expectEqual(InkSupply.friendlyName("Ink"), "Ink")
expectEqual(InkSupply.friendlyName("ink cartridge"), "Ink")
expectEqual(InkSupply.friendlyName(""), "Ink")
// Unknown names keep their words, with a capital first letter.
expectEqual(InkSupply.friendlyName("waste ink box"), "Waste ink box")
expectEqual(InkSupply.friendlyName("waste ink"), "Waste ink")
expectEqual(InkSupply.friendlyName("Black(BK)"), "Black")
expectEqual(InkSupply.friendlyName("Cyan Toner (C)"), "Cyan")
expectEqual(InkSupply.friendlyName("(BK)"), "(BK)")
expectEqual(InkSupply.friendlyName("maintenance kit"), "Maintenance kit")
expectEqual(InkSupply.friendlyName("HP 63 Black"), "HP 63 Black")
expectEqual(InkSupply.friendlyName("gris clair"), "Gris clair")
expectEqual(InkSupply.fallbackColor(name: "black ink"), "#000000")
expectEqual(InkSupply.fallbackColor(name: "Photo Black"), "#000000")
expectEqual(InkSupply.fallbackColor(name: "light cyan ink"), "#7FFFFF")
expectEqual(InkSupply.fallbackColor(name: "Yellow"), "#FFFF00")
expect(InkSupply.fallbackColor(name: "waste ink box") == nil, "no colour for a waste box")

// MARK: - Levels (RFC 3805: -1 other, -2 unknown, -3 some remaining)

expectEqual(InkSupply.Level(raw: 100), .percent(100))
expectEqual(InkSupply.Level(raw: 0), .percent(0))
expectEqual(InkSupply.Level(raw: 140), .percent(100))
expectEqual(InkSupply.Level(raw: -1), .unknown)
expectEqual(InkSupply.Level(raw: -2), .unknown)
expectEqual(InkSupply.Level(raw: -3), .someLeft)
expectEqual(InkSupply.Level(raw: -7), .unknown)
expectEqual(InkSupply.Level(raw: nil), .unknown)
expectEqual(InkSupply.Level(raw: 72).text, "72%")
expectEqual(InkSupply.Level(raw: -3).text, "Some ink left")
expectEqual(InkSupply.Level(raw: -2).text, "Unknown")
expect(InkSupply.Level(raw: -3).percent == nil, "no bar for some left")
expect(InkSupply.Level(raw: -1).percent == nil, "no bar for unknown")
expectEqual(InkSupply.Level(percent: nil, someLeft: true), .someLeft)
expectEqual(InkSupply.Level(percent: nil, someLeft: false), .unknown)
expectEqual(InkSupply.Level(percent: 55, someLeft: false), .percent(55))

// The same values as the printer sends them, through IppPrinterInfo.
var attributes: [String: [IppValue]] = [
    "printer-make-and-model": [.string("HP Smart Tank 580-590 series")],
    "marker-names": ["black ink", "cyan ink", "magenta ink", "yellow ink", "waste ink"].map { IppValue.string($0) },
    "marker-levels": [100, -1, -2, -3, 40].map { IppValue.integer($0) },
    "marker-colors": ["#000000", "#00FFFF", "#FF00FF", "#FFFF00", "none"].map { IppValue.string($0) },
    "marker-types": ["ink", "ink", "ink", "ink", "waste-ink"].map { IppValue.string($0) },
]
var info = IppPrinterInfo(IppResponse(version: 0x0101, status: 0, requestID: 1, attributes: attributes))
let levels = info.markers.map { InkSupply.Level(percent: $0.level, someLeft: $0.someLeft) }
expectEqual(levels, [.percent(100), .unknown, .unknown, .someLeft, .percent(40)])
expect(info.markers[4].colors.isEmpty, "\"none\" is no colour")
expect(!info.markers[3].isLow, "some left isn't low")
// One fewer level than names: the last counts as unknown.
attributes["marker-levels"] = [100, 100, 100, 100].map { IppValue.integer($0) }
info = IppPrinterInfo(IppResponse(version: 0x0101, status: 0, requestID: 1, attributes: attributes))
expectEqual(InkSupply.Level(percent: info.markers[4].level, someLeft: info.markers[4].someLeft), .unknown)

// MARK: - Ink-tank printers

for name in ["HP Smart Tank 580-590 series", "HP Smart Tank Plus 550", "HP Ink Tank Wireless 410 series",
             "HP DeskJet GT 5820 series", "EPSON ET-2850 Series", "EPSON ET-M1170 Series", "EPSON L3250 Series",
             "EPSON M2140 Series", "Epson EcoTank ET-4760", "Canon G3010 series", "Canon PIXMA G3270",
             "Canon GX6000 series", "Canon GM2000 series", "Canon MegaTank", "Brother DCP-T720DW",
             "Brother MFC-T930DW", "Brother HL-T4000DW"] {
    expect(InkSupply.isInkTankPrinter([nil, name]), "\(name) is an ink-tank printer")
}
for name in ["HP OfficeJet Pro 9010 series", "HP DeskJet 2700 series", "HP ENVY 6000 series", "HP LaserJet M110we",
             "EPSON XP-4200 Series", "EPSON WF-M5799 Series", "EPSON WF-2930 Series", "Canon TS8350 series",
             "Canon MG3600 series", "Canon MF743C", "Brother MFC-J4335DW", "Brother HL-L2350DW series",
             "Brother DCP-L2550DW", "Kyocera ECOSYS M2540dn"] {
    expect(!InkSupply.isInkTankPrinter([name, nil]), "\(name) isn't an ink-tank printer")
}

func supplies(_ raw: [Int], type: String = "ink") -> [(level: InkSupply.Level, type: String?)] {
    raw.map { (InkSupply.Level(raw: $0), type) }
}
let tank = ["HP Smart Tank 580-590 series"]
let full = InkSupply.inkTankNote(printer: tank, supplies: supplies([100, 100, 100, 100]))
expect(full?.contains("may always read full") == true, "all full on a Smart Tank gets the note")
let unknown = InkSupply.inkTankNote(printer: tank, supplies: supplies([-2, -2, -3, -1]))
expect(unknown != nil && unknown?.contains("read full") == false, "all unknown gets the short note")
expect(InkSupply.inkTankNote(printer: tank, supplies: supplies([100, -3, 100, 100])) != nil, "full and some left")
expect(InkSupply.inkTankNote(printer: tank, supplies: supplies([100, 72, 100, 100])) == nil, "a measured level: no note")
expect(InkSupply.inkTankNote(printer: tank, supplies: []) == nil, "no inks: no note")
expect(InkSupply.inkTankNote(printer: ["HP OfficeJet Pro 9010 series"], supplies: supplies([100, 100])) == nil, "cartridges: no note")
expect(InkSupply.inkTankNote(printer: tank, supplies: supplies([100, 100], type: "toner-cartridge")) == nil, "toner: no note")
// A waste-ink box's level doesn't count.
expect(InkSupply.inkTankNote(printer: tank, supplies: supplies([100, 100]) + [(.percent(40), "waste-ink")]) != nil, "waste box ignored")
expect(InkSupply.inkTankNote(printer: [nil, "EPSON ET-2850 Series"], supplies: supplies([100, 100, 100, 100])) != nil, "model from IPP")

// MARK: - Colours

expect(InkSupply.needsOutline("#000000"), "black gets an outline")
expect(InkSupply.needsOutline("#1A1A1A"), "near black gets an outline")
expect(InkSupply.needsOutline("#0000FF"), "dark blue gets an outline")
expect(InkSupply.needsOutline("#FFFFFF"), "white gets an outline")
expect(InkSupply.needsOutline("#FFFF00"), "yellow gets an outline")
expect(InkSupply.needsOutline("#FFFF80"), "light yellow gets an outline")
expect(!InkSupply.needsOutline("#FF00FF"), "magenta doesn't")
expect(!InkSupply.needsOutline("#808080"), "grey doesn't")
expect(!InkSupply.needsOutline("none"), "no colour, no outline")
expect(InkSupply.rgb("#00FF00")?.g == 1, "green")
expect(InkSupply.rgb("#00FF0") == nil && InkSupply.rgb("00FF00") == nil && InkSupply.rgb("#GG0000") == nil, "bad hex")
expect(abs((InkSupply.luminance("#FFFFFF") ?? 0) - 1) < 0.0001, "white is 1")
expect(InkSupply.luminance("#000000") == 0, "black is 0")

// MARK: - Widget snapshot (HomeWidgets/PrinterSnapshot.swift)

// Inks without a level stay in the widget's snapshot, but the Lock Screen gauge only takes a
// measured one.
let mixed = PrinterSnapshot(printer: "HP DeskJet 2700 series", status: .ready, inks: [
    .init(name: "Black", level: 72, color: "#000000", isLow: false),
    .init(name: "Tri-colour", level: -3, color: nil, isLow: false),
    .init(name: "Cyan", level: -2, color: "#00FFFF", isLow: false),
], updated: Date())
expectEqual(mixed.lowestInk?.name, "Black")
let unmeasured = PrinterSnapshot(printer: "Canon G3010", status: .ready, inks: [
    .init(name: "Black", level: -3, color: "#000000", isLow: false),
], updated: Date())
expect(unmeasured.lowestInk == nil, "no gauge for an ink without a level")
expect(PrinterSnapshot.sampleStopped.inks.contains { InkSupply.Level(raw: $0.level) == .someLeft },
       "the widget gallery shows an unmeasured ink")
expect(!PrinterSnapshot.sampleStopped.inks.contains { $0.level < 0 && $0.isLow }, "an unmeasured ink isn't low")

print("ink checks: \(checks - failures)/\(checks) passed")
exit(failures == 0 ? 0 : 1)
