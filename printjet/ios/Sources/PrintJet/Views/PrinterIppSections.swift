import SwiftUI

/// The printer details screen's IPP part: what the printer reports about itself, and its ink.
struct PrinterIppSections: View {
    @ObservedObject private var ipp = IppCenter.shared
    var printer: Printer

    var body: some View {
        let report = ipp.reports[printer.id]
        if let info = report?.info {
            Section {
                if let s = info.stateLabel { LabeledContent("Printer says", value: s) }
                ForEach(info.reasonLabels, id: \.self) { reason in
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if let message = info.stateMessage, !message.isEmpty, message != info.stateLabel {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                if info.markers.isEmpty {
                    Text("The printer doesn't report its ink levels.").foregroundStyle(.secondary)
                } else {
                    ForEach(info.markers, id: \.self) { InkRow(marker: $0) }
                }
            } header: {
                Text("Ink")
            } footer: {
                if let date = report?.date {
                    Text("As the printer reported it over IPP at \(date.formatted(date: .omitted, time: .shortened)). Levels are the printer's estimate.")
                }
            }
        }
    }
}

/// The plain-IPP addresses asked, shown with the AirPrint ones under "Addresses tried".
struct IppAttemptRows: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var ipp = IppCenter.shared
    var printer: Printer

    var body: some View {
        let report = ipp.reports[printer.id]
        Group {
            ForEach(report?.attempts ?? [], id: \.self) { attempt in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: attempt.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(attempt.ok ? Color.ok : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attempt.url.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                        Text("IPP: \(attempt.detail)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error = report?.lastError {
                Label {
                    Text("Last job: direct IPP didn't work (\(error)), so it went by AirPrint.")
                        .font(.caption).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
            } else if report != nil, report?.attempts.isEmpty == true {
                Text("IPP: no IP address yet. It appears once the printer's address is found.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        // Asked when the screen opens and again after each Check again.
        .task(id: state.lastCheck[printer.id]?.first?.date) {
            guard !DemoMode.isOn else { return }
            await ipp.refresh(printer)
        }
    }
}

private struct InkRow: View {
    var marker: PrinterMarker

    private var levelText: String {
        if let level = marker.level { return "\(level)%" }
        return marker.someLeft ? "Some left" : "Not reported"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(Array(marker.colors.enumerated()), id: \.offset) { _, hex in
                        Circle().fill(Color(hex: hex)).frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5))
                    }
                }
                Text(marker.name).lineLimit(1)
                Spacer(minLength: 8)
                if marker.isLow {
                    Text("Low").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                Text(levelText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            LevelBar(level: marker.level, colors: marker.colors)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(marker.name), \(levelText)\(marker.isLow ? ", low" : "")")
    }
}

/// A thin bar filled to the level; a three-colour cartridge shows its three colours side by side.
private struct LevelBar: View {
    var level: Int?
    var colors: [String]

    var body: some View {
        GeometryReader { geo in
            let fraction = CGFloat(level ?? 0) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color(uiColor: .tertiarySystemFill))
                HStack(spacing: 0) {
                    ForEach(Array((colors.isEmpty ? ["#808080"] : colors).enumerated()), id: \.offset) { _, hex in
                        Rectangle().fill(Color(hex: hex))
                    }
                }
                .frame(width: geo.size.width * fraction)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(.secondary.opacity(0.25), lineWidth: 0.5))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private extension Color {
    /// "#RRGGBB" from marker-colors.
    init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x808080
        self.init(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
