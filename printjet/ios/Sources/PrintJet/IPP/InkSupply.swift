import Foundation

/*
 Ink and toner supplies the way a person reads them, from the printer's marker-names,
 marker-levels and marker-colors (RFC 3805, PWG 5100.13). Shared by the printer details screen,
 the Home Screen widget (Widgets/PrinterProbe.swift) and the "Check my printer" card, so they all
 name and draw inks alike. Foundation only: Tests/InkChecks runs it with plain swiftc.
 */
enum InkSupply {

    // MARK: - Names

    /// "cyan ink" -> "Cyan", "Black Cartridge" -> "Black", "Tri-color ink" -> "Tri-colour",
    /// "PGBK" -> "Pigment black". Anything else keeps its words, with a capital first letter.
    static func friendlyName(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespaces)
        // Brother's "Black(BK)" and "Cyan Toner (C)": the code in brackets repeats the name.
        if let code = trimmed.range(of: #"\s*\([A-Za-z]{1,5}\)$"#, options: .regularExpression), code.lowerBound > trimmed.startIndex {
            trimmed.removeSubrange(code)
        }
        var words = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "_" }).map(String.init)
        guard !words.isEmpty else { return "Ink" }
        if let known = abbreviations[words.joined(separator: " ").lowercased()] { return known }
        // "waste ink" is a box, not an ink: keep all its words.
        if words.contains(where: { $0.lowercased().hasPrefix("waste") }) {
            let name = words.joined(separator: " ")
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        // Words that only say what kind of supply it is: "black ink cartridge" is "Black".
        while words.count > 1, let last = words.last, supplyWords.contains(last.lowercased()) {
            words.removeLast()
        }
        if let known = abbreviations[words.joined(separator: " ").lowercased()] { return known }
        let name = words.map { word -> String in
            var w = word
            // "BLACK" and "TRI-COLOR" read as words; short ones (HP, CMY) stay as they are.
            if w.count > 3, w.contains(where: \.isLetter), w.allSatisfy({ $0.isLetter ? $0.isUppercase : $0 == "-" }) {
                w = w.lowercased()
            }
            // The app spells it colour.
            let lower = w.lowercased()
            if lower == "tricolor" || lower == "tricolour" { return "Tri-colour" }
            if lower.contains("color") {
                w = w.replacingOccurrences(of: "color", with: "colour")
                    .replacingOccurrences(of: "Color", with: "Colour")
                    .replacingOccurrences(of: "COLOR", with: "COLOUR")
            }
            return w
        }.joined(separator: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private static let supplyWords: Set<String> = [
        "ink", "inks", "cartridge", "cartridges", "toner", "tank", "tanks", "bottle", "bottles", "supply",
    ]

    /// Short names some Canon and Epson printers send instead of words.
    private static let abbreviations: [String: String] = [
        "k": "Black", "bk": "Black", "blk": "Black", "c": "Cyan", "m": "Magenta", "y": "Yellow",
        "pgbk": "Pigment black", "pbk": "Photo black", "pk": "Photo black", "mbk": "Matte black", "mk": "Matte black",
        "lc": "Light cyan", "lm": "Light magenta", "gy": "Grey", "cmy": "Tri-colour", "cl": "Colour",
    ]

    /// marker-colors for a supply that gave none, from its name: black ink is drawn black.
    static func fallbackColor(name: String) -> String? {
        let n = friendlyName(name).lowercased()
        if n.contains("black") { return "#000000" }
        if n.hasPrefix("light cyan") { return "#7FFFFF" }
        if n.hasPrefix("light magenta") { return "#FF7FFF" }
        if n.contains("cyan") { return "#00FFFF" }
        if n.contains("magenta") { return "#FF00FF" }
        if n.contains("yellow") { return "#FFFF00" }
        return nil
    }

    // MARK: - Levels

    /// A marker-levels value. Negative values aren't levels (RFC 3805 prtMarkerSuppliesLevel):
    /// -1 "other", -2 "unknown", -3 "some remaining".
    enum Level: Hashable {
        case percent(Int)
        /// -3: the printer knows some is left, but not how much.
        case someLeft
        /// -1, -2 or nothing sent.
        case unknown

        init(raw: Int?) {
            guard let raw else { self = .unknown; return }
            if raw >= 0 {
                self = .percent(min(raw, 100))
            } else {
                self = raw == -3 ? .someLeft : .unknown
            }
        }

        /// From PrinterMarker's level (nil for any negative value) and someLeft (-3).
        init(percent: Int?, someLeft: Bool) {
            if let percent {
                self = .percent(min(max(percent, 0), 100))
            } else {
                self = someLeft ? .someLeft : .unknown
            }
        }

        var percent: Int? {
            if case let .percent(p) = self { return p }
            return nil
        }

        /// "72%", "Some ink left", "Unknown": shown where a known level gets its bar.
        var text: String {
            switch self {
            case let .percent(p): return "\(p)%"
            case .someLeft: return "Some ink left"
            case .unknown: return "Unknown"
            }
        }

        /// For VoiceOver: "72 percent".
        var spoken: String {
            switch self {
            case let .percent(p): return "\(p) percent"
            case .someLeft: return "some ink left"
            case .unknown: return "level unknown"
            }
        }
    }

    /// Ink and toner, not waste boxes or other parts. A supply with no type counts as ink.
    static func isInk(type: String?) -> Bool {
        guard let t = type?.lowercased(), !t.isEmpty else { return true }
        return (t.contains("ink") || t.contains("toner")) && !t.hasPrefix("waste")
    }

    // MARK: - Ink-tank printers

    /*
     Refillable ink-tank printers mostly can't measure their ink: they report every tank full (or
     no level at all) until someone resets it, so their levels say nothing. Only the well-known
     families, by the names they give over Bonjour (ty) and IPP (printer-make-and-model):
     */
    private static let inkTankPatterns = [
        // HP Smart Tank, HP Ink Tank, HP DeskJet GT.
        #"\bsmart ?tank\b"#, #"\bhp ink ?tank\b"#, #"\bdeskjet gt\b"#,
        // Epson EcoTank: the name, or ET-2850, ET-M1170, ST-C2100, L3250, M2140.
        #"\beco ?tank\b"#, #"\bepson\b.*\b(et|st)-[cm]?\d{3,5}\b"#, #"\bepson [lm]\d{3,5}\b"#,
        // Canon MegaTank: the name, or G3010, PIXMA G3270, GM2050, MAXIFY GX6050.
        #"\bmega ?tank\b"#, #"\bcanon (pixma |maxify )?g[mx]?\d{3,4}\b"#,
        // Brother InkBenefit Tank: the name, or DCP-T720DW, MFC-T930DW, HL-T4000DW.
        #"\bink ?benefit\b"#, #"\b(dcp|mfc|hl)-t\d{3,4}"#,
    ]

    /// True when any of [names] (the printer's name and model, as Bonjour and IPP give them)
    /// is a known ink-tank family.
    static func isInkTankPrinter(_ names: [String?]) -> Bool {
        names.compactMap { $0?.lowercased() }.contains { name in
            inkTankPatterns.contains { name.range(of: $0, options: .regularExpression) != nil }
        }
    }

    /**
     The note shown under an ink-tank printer's levels when they are all full or unknown, the
     readings such a printer gives whether or not it has ink. Nil for other printers, toner, and
     levels that actually change (some ink tanks estimate from what was printed).
     */
    static func inkTankNote(printer names: [String?], supplies: [(level: Level, type: String?)]) -> String? {
        if supplies.contains(where: { $0.type?.lowercased().contains("toner") == true }) { return nil }
        let inks = supplies.filter { isInk(type: $0.type) }.map(\.level)
        guard !inks.isEmpty, isInkTankPrinter(names),
              inks.allSatisfy({ $0.percent == nil || $0.percent == 100 }) else { return nil }
        if inks.allSatisfy({ $0 == .percent(100) }) {
            return "Ink-tank printers like this one usually can't measure their ink, so these levels may always read full. Check the ink windows on the printer."
        }
        return "Ink-tank printers like this one usually can't measure their ink. Check the ink windows on the printer."
    }

    // MARK: - Colours

    /// "#RRGGBB" as 0...1 components; nil for "none" or anything else.
    static func rgb(_ hex: String?) -> (r: Double, g: Double, b: Double)? {
        guard let hex = hex?.trimmingCharacters(in: .whitespaces), hex.hasPrefix("#") else { return nil }
        let digits = hex.dropFirst()
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let v = UInt32(digits, radix: 16) else { return nil }
        return (Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    static func luminance(_ hex: String?) -> Double? {
        guard let c = rgb(hex) else { return nil }
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    /// Very dark inks (black, dark blue) vanish on a dark card and very light ones (white,
    /// yellow, cyan) on a light one: those get a hairline round their dot and bar.
    static func needsOutline(_ hex: String?) -> Bool {
        guard let l = luminance(hex) else { return false }
        return l < 0.1 || l > 0.7
    }
}
