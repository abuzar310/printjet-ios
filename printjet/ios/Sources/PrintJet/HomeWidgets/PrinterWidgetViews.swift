import SwiftUI
import WidgetKit

/*
 The widgets' views: Home Screen small and medium, Lock Screen circular, rectangular and inline.
 Compiled into the widget extension, which draws them, and into the app, whose screenshot mode
 shows them (WidgetGallery.swift). They draw content only: the extension adds the widget
 background with containerBackground, the gallery a rounded tile.
 */
enum WidgetLook {
    /// PrintJet blue, the app's Color.brand (#1F5EDC).
    static let brand = Color(red: 0x1F / 255, green: 0x5E / 255, blue: 0xDC / 255)
    static let ok = Color(red: 0.11, green: 0.5, blue: 0.23)

    static func tint(_ status: PrinterSnapshot.Status) -> Color {
        switch status {
        case .ready: return ok
        case .printing: return brand
        case .stopped, .noAccess: return .orange
        case .offline, .none: return .secondary
        }
    }

    /// marker-colors' "#RRGGBB", grey when missing. White and yellow inks get a hairline so
    /// they show on a light widget.
    static func ink(_ hex: String?) -> Color {
        guard let hex, hex.hasPrefix("#"), hex.count >= 7,
              let v = Int(hex.dropFirst().prefix(6), radix: 16) else { return .gray }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// The printer's name, its status and its ink. The whole of the small widget, and the left half
/// of the medium one.
struct PrinterStatusBlock: View {
    var snapshot: PrinterSnapshot
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: snapshot.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(snapshot.status == .ready || snapshot.status == .printing ? WidgetLook.brand : WidgetLook.tint(snapshot.status))
                    .frame(width: 34, height: 34)
                    .background((snapshot.status == .ready || snapshot.status == .printing ? WidgetLook.brand : WidgetLook.tint(snapshot.status)).opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
            }
            Spacer(minLength: 6)
            Text(snapshot.printer)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            HStack(spacing: 5) {
                Circle().fill(WidgetLook.tint(snapshot.status)).frame(width: 7, height: 7)
                Text(snapshot.statusLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WidgetLook.tint(snapshot.status))
                    .lineLimit(1)
            }
            .padding(.top, 2)
            if let detail = snapshot.detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
            if !snapshot.inks.isEmpty {
                InkBars(inks: snapshot.inks)
                    .padding(.top, 7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One thin bar per ink, filled to its level.
struct InkBars: View {
    var inks: [PrinterSnapshot.Ink]
    @Environment(\.colorScheme) private var scheme

    /// Black ink drawn black vanishes on a dark widget: there it is drawn light.
    private func fill(_ ink: PrinterSnapshot.Ink) -> Color {
        let dark = (ink.color ?? "").uppercased().hasPrefix("#000") || ink.color == nil && ink.name.lowercased().contains("black")
        return dark && scheme == .dark ? Color(white: 0.88) : WidgetLook.ink(ink.color)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(inks.prefix(6).enumerated()), id: \.offset) { _, ink in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.1))
                        Capsule()
                            .fill(fill(ink))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                            .frame(width: max(4, geo.size.width * CGFloat(min(max(ink.level, 0), 100)) / 100))
                    }
                }
                .frame(height: 5)
                .accessibilityElement()
                .accessibilityLabel("\(ink.name) \(ink.level) percent")
            }
        }
    }
}

/// Photos, Documents, Scan and Test page, for the medium widget.
struct QuickLinks: View {
    private let items: [(WidgetDestination, String, String)] = [
        (.photos, "photo.on.rectangle", "Photos"),
        (.documents, "doc", "Docs"),
        (.scan, "doc.viewfinder", "Scan"),
        (.testPage, "printer.dotmatrix", "Test page"),
    ]

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow { link(items[0]); link(items[1]) }
            GridRow { link(items[2]); link(items[3]) }
        }
    }

    private func link(_ item: (WidgetDestination, String, String)) -> some View {
        Link(destination: item.0.url) {
            VStack(spacing: 4) {
                Image(systemName: item.1).font(.system(size: 17, weight: .medium))
                Text(item.2).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(WidgetLook.brand)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WidgetLook.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct PrinterSmallView: View {
    var snapshot: PrinterSnapshot
    var body: some View { PrinterStatusBlock(snapshot: snapshot) }
}

struct PrinterMediumView: View {
    var snapshot: PrinterSnapshot
    var body: some View {
        HStack(spacing: 14) {
            PrinterStatusBlock(snapshot: snapshot)
            QuickLinks().frame(width: 150)
        }
    }
}

// MARK: - Lock Screen

/// The lowest ink as a ring around the printer, or the status symbol when the printer gives no
/// levels or isn't there.
struct PrinterCircularView: View {
    var snapshot: PrinterSnapshot

    var body: some View {
        if let ink = snapshot.lowestInk, snapshot.status == .ready || snapshot.status == .printing {
            Gauge(value: Double(ink.level), in: 0...100) {
                Image(systemName: snapshot.symbol)
            } currentValueLabel: {
                Image(systemName: snapshot.symbol)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel("\(snapshot.printer), \(snapshot.statusLabel), \(ink.name) ink \(ink.level) percent")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: snapshot.symbol)
                    .font(.system(size: 20, weight: .medium))
                    .widgetAccentable()
            }
            .accessibilityLabel("\(snapshot.printer), \(snapshot.statusLabel)")
        }
    }
}

struct PrinterRectangularView: View {
    var snapshot: PrinterSnapshot

    var body: some View {
        // A long printer name takes a second line so its model number shows. Most names need it
        // at this width, so the detail (a low ink, the job) then joins the status line rather
        // than going: "Ready · Magenta ink low".
        ViewThatFits(in: .vertical) {
            lines(detailOwnLine: true)
            lines(detailOwnLine: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver hears the same phrases whichever layout fits, not the "·" of the joined line.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([snapshot.printer, snapshot.statusLabel, snapshot.detail].compactMap { $0 }.joined(separator: ", "))
    }

    private func lines(detailOwnLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: snapshot.symbol).accessibilityHidden(true)
                Text(snapshot.printer).lineLimit(2).minimumScaleFactor(0.8)
            }
            .font(.headline)
            .widgetAccentable()
            if detailOwnLine {
                Text(snapshot.statusLabel).font(.subheadline).lineLimit(1)
                if let detail = snapshot.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                statusAndDetail.lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The status, then the detail in the detail line's smaller grey type.
    private var statusAndDetail: Text {
        let status = Text(snapshot.statusLabel).font(.subheadline)
        guard let detail = snapshot.detail else { return status }
        return status + Text(" · " + detail).font(.caption).foregroundStyle(.secondary)
    }
}

struct PrinterInlineView: View {
    var snapshot: PrinterSnapshot

    var body: some View {
        if snapshot.status == .printing, let job = snapshot.job, job.active {
            Label("Printing \(job.name)", systemImage: snapshot.symbol)
        } else {
            Label("Printer: \(snapshot.statusLabel)", systemImage: snapshot.symbol)
        }
    }
}

/// The view for [family].
struct PrinterWidgetView: View {
    var snapshot: PrinterSnapshot
    var family: WidgetFamily

    var body: some View {
        switch family {
        case .systemMedium: PrinterMediumView(snapshot: snapshot)
        case .accessoryCircular: PrinterCircularView(snapshot: snapshot)
        case .accessoryRectangular: PrinterRectangularView(snapshot: snapshot)
        case .accessoryInline: PrinterInlineView(snapshot: snapshot)
        default: PrinterSmallView(snapshot: snapshot)
        }
    }
}
