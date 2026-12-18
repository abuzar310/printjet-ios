import SwiftUI
import UIKit

extension View {
    /// The chosen theme and accent for the whole app. On the app's root (PrintJetApp.swift).
    func appTheme() -> some View { modifier(AppThemeRoot()) }

    /// The chosen accent for a sheet or full-screen cover's content. Their light or dark comes
    /// from the window (AppThemeRoot), which every presentation inherits.
    func themedPresentation() -> some View { modifier(ThemedPresentation()) }
}

/**
 Applies Settings → Appearance at the app's root, at once whenever it changes:
 - SwiftUI: preferredColorScheme (nil for System, so iOS decides again), and the accent as the
   environment's tint and accent colour, which Color.brand reads.
 - The window: overrideUserInterfaceStyle and tintColor. Every sheet, full-screen cover, alert
   and UIKit screen (photo and file pickers, the share sheet, the document camera) is presented
   in this window and takes its traits from it, including ones already on screen; .unspecified
   hands light and dark back to iOS.
 */
private struct AppThemeRoot: ViewModifier {
    @AppStorage(ThemeStore.themeKey, store: ThemeStore.defaults) private var theme: ThemeMode = .system
    @AppStorage(ThemeStore.accentKey, store: ThemeStore.defaults) private var accent: AccentChoice = .blue

    func body(content: Content) -> some View {
        content
            .tint(Probe.has("notint") ? nil : accent.color)
            .accentColor(Probe.has("notint") ? nil : accent.color)
            .preferredColorScheme(theme.colorScheme)
            .background {
                if !Probe.has("nostyler") {
                    WindowStyler(theme: theme, accent: accent).accessibilityHidden(true)
                }
            }
            .onChange(of: accent) {
                // The widgets draw with the accent where they can read it (ThemeStore).
                WidgetReload.all()
            }
    }
}

private struct ThemedPresentation: ViewModifier {
    @AppStorage(ThemeStore.accentKey, store: ThemeStore.defaults) private var accent: AccentChoice = .blue

    func body(content: Content) -> some View {
        content.themeAccent(accent)
    }
}

/// Sets the theme on the window the app is in.
private struct WindowStyler: UIViewRepresentable {
    var theme: ThemeMode
    var accent: AccentChoice

    func makeUIView(context: Context) -> StylerView {
        let view = StylerView()
        view.isUserInteractionEnabled = false
        view.isHidden = true
        return view
    }

    func updateUIView(_ view: StylerView, context: Context) {
        view.wanted = (theme, accent)
        // After this update: new window traits start another one.
        Task { @MainActor in view.apply() }
    }

    final class StylerView: UIView {
        var wanted: (theme: ThemeMode, accent: AccentChoice) = (.system, .blue)
        /// What this window was last given, so an update that changes nothing leaves it alone.
        private var applied: (theme: ThemeMode, accent: AccentChoice, window: ObjectIdentifier)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            let id = ObjectIdentifier(window)
            if let applied, applied.theme == wanted.theme, applied.accent == wanted.accent, applied.window == id { return }
            applied = (wanted.theme, wanted.accent, id)
            window.overrideUserInterfaceStyle = wanted.theme.interfaceStyle
            window.tintColor = wanted.accent.uiColor
        }
    }
}
