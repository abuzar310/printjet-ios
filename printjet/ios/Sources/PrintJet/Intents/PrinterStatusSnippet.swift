import SwiftUI

/// The card Siri and Shortcuts show for "Check my printer": the printer, its state and its ink.
struct PrinterStatusSnippet: View {
    /// Nil when no printer is known yet.
    var name: String?
    var status: PrinterStatus?

    private var tint: Color {
        guard let status else { return .secondary }
        switch status.state {
        case .unreachable: return .orange
        case .stopped: return .red
        default: return status.problems.isEmpty ? .ok : .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconBadge(symbol: "printer", size: 40, tint: .brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name ?? "No printer yet").font(.headline).lineLimit(2)
                    if let status {
                        HStack(spacing: 5) {
                            Circle().fill(tint).frame(width: 7, height: 7)
                            Text(([status.headline] + status.problems.filter { $0 != status.headline })
                                .joined(separator: " · "))
                                .font(.subheadline.weight(.medium)).foregroundStyle(tint)
                        }
                    } else {
                        Text("Open PrintJet to find your printer").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if let inks = status?.inks, !inks.isEmpty {
                VStack(spacing: 8) {
                    ForEach(inks) { InkRow(ink: $0) }
                }
            } else if status?.state == .answering {
                Text("This printer didn't report its ink levels.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        // Siri draws the card on its own, outside the app's views: give it the accent here.
        .themeAccent(.current)
    }
}

/// One supply: its name, a level bar in its own colour, and the percentage.
private struct InkRow: View {
    var ink: InkLevel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            Text(ink.label).font(.footnote).frame(width: 64, alignment: .leading).lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    if let level = ink.level {
                        HStack(spacing: 0) {
                            ForEach(Array(fills.enumerated()), id: \.offset) { _, color in color }
                        }
                        .frame(width: max(geo.size.width * CGFloat(level) / 100, level > 0 ? 6 : 0))
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 8)
            Text(ink.level.map { "\($0)%" } ?? "–")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(ink.isLow ? Color.orange : Color.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ink.label) ink")
        .accessibilityValue(ink.level.map { "\($0) percent\(ink.isLow ? ", low" : "")" } ?? "Unknown")
    }

    /// The supply's colours; black shows as the text colour, so it stays visible in dark mode.
    private var fills: [Color] {
        let colors = ink.colors.compactMap { Self.color(hex: $0) }
        if colors.isEmpty { return [.primary] }
        return colors
    }

    private static func color(hex: String) -> Color? {
        guard hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        let r = Double(v >> 16 & 0xFF) / 255, g = Double(v >> 8 & 0xFF) / 255, b = Double(v & 0xFF) / 255
        if r + g + b < 0.3 { return .primary }
        return Color(red: r, green: g, blue: b)
    }
}

/// Screenshot mode (`-PJScreen intent-check-printer`): the snippet as Siri shows it, for an HP
/// with ink levels, one that needs paper, and one that doesn't answer.
struct IntentSnippetGallery: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Check my printer").font(.title2.weight(.bold)).padding(.top, 24)
                sample(name: "HP Smart Tank 580-590 series", status: PrinterStatus(state: .idle, inks: [
                    InkLevel(name: "Black ink", level: 72, colors: ["#000000"]),
                    InkLevel(name: "Cyan ink", level: 45, colors: ["#00FFFF"]),
                    InkLevel(name: "Magenta ink", level: 58, colors: ["#FF00FF"]),
                    InkLevel(name: "Yellow ink", level: 8, colors: ["#FFFF00"], lowMark: 10),
                ]))
                sample(name: "HP DeskJet 2700 series", status: PrinterStatus(state: .stopped, reasons: ["media-empty-error"], inks: [
                    InkLevel(name: "Black Cartridge", level: 30, colors: ["#000000"]),
                    InkLevel(name: "Tri-color Cartridge", level: 64, colors: ["#00FFFF", "#FF00FF", "#FFFF00"]),
                ]))
                sample(name: "Brother HL-L2350DW", status: PrinterStatus(state: .unreachable))
            }
            .padding(16)
        }
        .background(Color.page)
        .tint(.brand)
    }

    private func sample(name: String, status: PrinterStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CheckPrinterIntent.sentence(name: name, status: status))
                .font(.subheadline).foregroundStyle(.secondary)
            Card { PrinterStatusSnippet(name: name, status: status) }
        }
    }
}
