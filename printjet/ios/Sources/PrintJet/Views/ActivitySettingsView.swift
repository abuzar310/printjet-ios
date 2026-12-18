import SwiftUI

struct ActivityView: View {
    @EnvironmentObject private var state: AppState
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if state.history.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            symbol: "clock.arrow.circlepath",
                            title: "No print jobs yet",
                            message: "Jobs you print from PrintJet are listed here, with whether the printer accepted them."
                        )
                        .padding(.top, 40)
                    }
                } else {
                    List {
                        ForEach(groups, id: \.0) { label, entries in
                            Section(label) {
                                ForEach(entries) { HistoryRow(entry: $0).listRowInsets(EdgeInsets()) }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .background(Color.page)
            .navigationTitle("Activity")
            .toolbar {
                if !state.history.isEmpty {
                    Button { confirmClear = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Clear activity")
                }
            }
            .confirmationDialog("Clear activity?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { state.clearHistory() }
            } message: {
                Text("This removes the list of past jobs from this iPhone. It doesn't affect the printer.")
            }
        }
    }

    private var groups: [(String, [HistoryEntry])] {
        let cal = Calendar.current
        var out: [(String, [HistoryEntry])] = []
        for entry in state.history {
            let label = cal.isDateInToday(entry.date) ? "Today" : cal.isDateInYesterday(entry.date) ? "Yesterday" : "Earlier"
            if let i = out.firstIndex(where: { $0.0 == label }) { out[i].1.append(entry) } else { out.append((label, [entry])) }
        }
        return out
    }
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    /// Settings → Appearance's accent, only to remake the paper menu when it changes (below).
    @AppStorage(ThemeStore.accentKey, store: ThemeStore.defaults) private var accent: AccentChoice = .blue

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (build \(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        NavigationStack {
            List {
                AppearanceSection()
                Section("Printing") {
                    LabeledContent("Default paper") {
                        Picker("Default paper", selection: $state.options.paper) {
                            ForEach(Paper.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        // A menu keeps the tint it was made with: a new one takes a new accent.
                        .id(accent)
                    }
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("Local network access", systemImage: "wifi")
                    }
                }
                Section {
                    LabeledContent("Version", value: version)
                    Link(destination: URL(string: "https://printjet-sable.vercel.app")!) {
                        Label("Website", systemImage: "globe")
                    }
                } header: {
                    Text("App")
                } footer: {
                    Text("PrintJet talks only to printers on your network. No accounts, ads or tracking. New versions arrive in SideStore. With a free Apple ID, refresh PrintJet there every 7 days.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
        }
    }
}
