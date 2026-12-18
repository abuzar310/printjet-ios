import SwiftUI

/// Settings → Appearance: System, Light or Dark, and the accent colour. Both apply at once
/// (ThemeRoot.swift) and are kept in ThemeStore.
///
/// Plain stacks and a small custom layout only: the first version, with LazyVGrid, AnyLayout and
/// Grid in these rows, froze the Settings tab on its first layout in the simulator.
struct AppearanceSection: View {
    @AppStorage(ThemeStore.themeKey, store: ThemeStore.defaults) private var theme: ThemeMode = .system
    @AppStorage(ThemeStore.accentKey, store: ThemeStore.defaults) private var accent: AccentChoice = .blue

    var body: some View {
        Section("Appearance") {
            if Probe.has("none") {
                Text("Probe: none")
            } else if Probe.has("theme") {
                ThemeChooser(selection: $theme, accent: accent)
            } else if Probe.has("accent") {
                AccentChooser(selection: $accent)
            } else {
                ThemeChooser(selection: $theme, accent: accent)
                AccentChooser(selection: $accent)
            }
        }
    }
}

/// Three small phones, System (half light, half dark), Light and Dark, each with its name and
/// a checkmark. At accessibility text sizes they become rows.
private struct ThemeChooser: View {
    @Binding var selection: ThemeMode
    var accent: AccentChoice
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ThemeMode.allCases) { option($0, rows: true) }
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(ThemeMode.allCases) { option($0, rows: false) }
                }
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: Probe.has("nofeedback") ? .system : selection)
    }

    private func option(_ mode: ThemeMode, rows: Bool) -> some View {
        let on = selection == mode
        return Button { selection = mode } label: {
            Group {
                if rows {
                    HStack(spacing: 14) {
                        ThemePreview(mode: mode, accent: accent, selected: on).frame(width: 40, height: 72)
                        Text(mode.name)
                        Spacer(minLength: 0)
                        check(on)
                    }
                } else {
                    VStack(spacing: 8) {
                        ThemePreview(mode: mode, accent: accent, selected: on).frame(width: 58, height: 104)
                        Text(mode.name).font(.subheadline)
                        check(on)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.name)
        .accessibilityHint(mode == .system ? "Follows the iPhone's light or dark setting" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func check(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(on ? Color.brand : Color.secondary)
    }
}

/// A phone showing PrintJet's Home in [mode] and [accent]: a title, the printer card and the
/// tiles, with the tab bar at the bottom.
private struct ThemePreview: View {
    var mode: ThemeMode
    var accent: AccentChoice
    var selected: Bool

    var body: some View {
        if Probe.has("plainpreview") {
            RoundedRectangle(cornerRadius: 11).fill(accent.color)
        } else {
            real
        }
    }

    private var real: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return ZStack {
            switch mode {
            case .light: screen(.light)
            case .dark: screen(.dark)
            case .system:
                screen(.light)
                if Probe.has("nomask") {
                    screen(.dark).frame(width: 20)
                } else {
                    screen(.dark).mask {
                        HStack(spacing: 0) {
                            Color.clear
                            Rectangle()
                        }
                    }
                }
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(selected ? Color.brand : Color.primary.opacity(0.18), lineWidth: selected ? 2 : 1)
        }
        .accessibilityHidden(true)
    }

    private func screen(_ scheme: ColorScheme) -> some View {
        let card = Color(uiColor: .secondarySystemGroupedBackground)
        return VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(Color.primary.opacity(0.8)).frame(width: 22, height: 3).padding(.top, 9)
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(card).frame(height: 15)
                .overlay(alignment: .leading) { badge(6).padding(.leading, 4) }
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(card).frame(height: 17)
                            .overlay(alignment: .topLeading) { badge(5).padding(3) }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(i == 0 ? accent.color : Color.secondary.opacity(0.5)).frame(width: 4, height: 4)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 5)
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .environment(\.colorScheme, Probe.has("noenv") ? .light : scheme)
    }

    private func badge(_ size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(accent.color).frame(width: size, height: size)
    }
}

/// A row of colour swatches; the chosen one has a ring and a checkmark. They wrap onto more
/// rows when they don't fit, as the text grows.
private struct AccentChooser: View {
    @Binding var selection: AccentChoice
    @ScaledMetric(relativeTo: .body) private var swatch: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Accent colour")
                Spacer()
                Text(selection.name).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if Probe.has("hstack") {
                HStack(spacing: 0) {
                    ForEach(AccentChoice.allCases) { choice in
                        swatchButton(choice)
                    }
                }
            } else {
                SwatchRows {
                    ForEach(AccentChoice.allCases) { choice in
                        swatchButton(choice)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: Probe.has("nofeedback") ? .blue : selection)
    }

    private func swatchButton(_ choice: AccentChoice) -> some View {
        let on = choice == selection
        return Button { selection = choice } label: {
            Circle()
                .fill(choice.color)
                .overlay {
                    if on {
                        Image(systemName: "checkmark")
                            .font(.system(size: swatch * 0.42, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: swatch, height: swatch)
                .padding(4)
                .overlay { Circle().strokeBorder(on ? choice.color : .clear, lineWidth: 2) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Equal columns, as many as fit the width (each as wide as the widest item), spread across it;
/// the items go on as many rows as they need. Its size depends only on the width it is offered.
/// (SwiftUI.Layout: PrintJet has its own Layout, the pages-per-sheet setting.)
private struct SwatchRows: SwiftUI.Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let item = itemSize(subviews)
        var width = item.width * CGFloat(subviews.count)
        if let offered = proposal.width, offered.isFinite { width = offered }
        let columns = columnCount(width: width, item: item, count: subviews.count)
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: item.height * CGFloat(rows))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        let item = itemSize(subviews)
        let columns = columnCount(width: bounds.width, item: item, count: subviews.count)
        let cell = bounds.width / CGFloat(columns)
        for (i, view) in subviews.enumerated() {
            let column = CGFloat(i % columns), row = CGFloat(i / columns)
            let center = CGPoint(x: bounds.minX + cell * (column + 0.5), y: bounds.minY + item.height * (row + 0.5))
            view.place(at: center, anchor: UnitPoint.center, proposal: ProposedViewSize(item))
        }
    }

    private func itemSize(_ subviews: LayoutSubviews) -> CGSize {
        var size = CGSize.zero
        for view in subviews {
            let fit = view.sizeThatFits(ProposedViewSize.unspecified)
            size = CGSize(width: max(size.width, fit.width), height: max(size.height, fit.height))
        }
        return size
    }

    private func columnCount(width: CGFloat, item: CGSize, count: Int) -> Int {
        guard count > 0 else { return 1 }
        guard item.width > 0 else { return count }
        return min(max(Int(width / item.width), 1), count)
    }
}
