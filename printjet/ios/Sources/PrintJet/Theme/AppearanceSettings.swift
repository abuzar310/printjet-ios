import SwiftUI

/// Settings → Appearance: System, Light or Dark, and the accent colour. Both apply at once
/// (ThemeRoot.swift) and are kept in ThemeStore.
struct AppearanceSection: View {
    @AppStorage(ThemeStore.themeKey, store: ThemeStore.defaults) private var theme: ThemeMode = .system
    @AppStorage(ThemeStore.accentKey, store: ThemeStore.defaults) private var accent: AccentChoice = .blue

    var body: some View {
        Section("Appearance") {
            ThemeChooser(selection: $theme, accent: accent)
            AccentChooser(selection: $accent)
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
        let rows = typeSize.isAccessibilitySize
        let layout = rows ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                          : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            ForEach(ThemeMode.allCases) { mode in
                option(mode, rows: rows)
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: selection)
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
                        Text(mode.name).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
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
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack {
            switch mode {
            case .light: screen(.light)
            case .dark: screen(.dark)
            case .system:
                screen(.light)
                screen(.dark).mask {
                    HStack(spacing: 0) {
                        Color.clear
                        Rectangle()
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
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<2, id: \.self) { _ in
                    GridRow {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(card).frame(height: 17)
                                .overlay(alignment: .topLeading) { badge(5).padding(3) }
                        }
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
        .environment(\.colorScheme, scheme)
    }

    private func badge(_ size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(accent.color).frame(width: size, height: size)
    }
}

/// A row of colour swatches; the chosen one has a ring and a checkmark. They wrap onto more
/// rows as the text grows.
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: max(44, swatch + 14)), spacing: 4)], spacing: 4) {
                ForEach(AccentChoice.allCases) { choice in
                    swatchButton(choice)
                }
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: selection)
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
