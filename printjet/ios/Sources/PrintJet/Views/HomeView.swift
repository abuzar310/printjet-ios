import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Binding var tab: Tab
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importing = false
    /// The document picker shows Word files only (Word to PDF).
    @State private var importingWord = false
    @State private var showHelp = false
    @State private var loadingPhotos = false
    /// The photo library, opened by the "Print photos" intent.
    @State private var pickingPhotos = false
    @State private var passport = DemoMode.screen?.hasPrefix("passport-") == true
    @State private var scanning = DocScanDemo.opensFromHome
    @State private var scanMode: ScanMode? = DemoMode.scanMode
    /// Narrowest tile; grows with the text size, so big text gets one tile per row.
    @ScaledMetric(relativeTo: .headline) private var tileWidth: CGFloat = 160

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    SideTwoCard()
                    PrinterCard { tab = .printers }

                    SectionTitle(text: "Print")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 12)], spacing: 12) {
                        PhotosPicker(selection: $photoItems, maxSelectionCount: 20, matching: .images, preferredItemEncoding: .current) {
                            ActionTile(symbol: "photo.on.rectangle", title: "Photos", subtitle: "From your library")
                        }
                        Button { importing = true } label: {
                            ActionTile(symbol: "doc", title: "Documents", subtitle: "PDF, Word and text files")
                        }
                        Button { WebText.shared.show(.web(""), state: state) } label: {
                            ActionTile(symbol: "globe", title: "Web page", subtitle: "From a link")
                        }
                        Button { WebText.shared.show(.text(""), state: state) } label: {
                            ActionTile(symbol: "text.alignleft", title: "Text", subtitle: "Type or paste")
                        }
                        Button { passport = true } label: {
                            ActionTile(symbol: "person.crop.square", title: "Passport photo", subtitle: "ID and visa photos")
                        }
                        Button { state.openTestPage() } label: {
                            ActionTile(symbol: "printer.dotmatrix", title: "Test page", subtitle: "Check print quality")
                        }
                    }
                    .buttonStyle(.plain)

                    WordHomeRow {
                        importingWord = true
                        importing = true
                    }

                    SectionTitle(text: "Scan")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 12)], spacing: 12) {
                        Button { scanMode = .scan } label: {
                            ActionTile(symbol: "scanner", title: "Scan", subtitle: "To PDF or pictures")
                        }
                        Button { scanMode = .copy } label: {
                            ActionTile(symbol: "doc.on.doc", title: "Copy", subtitle: "Scan and print")
                        }
                        Button { scanning = true } label: {
                            ActionTile(symbol: "doc.viewfinder", title: "Scan document", subtitle: "With the camera")
                        }
                    }
                    .buttonStyle(.plain)

                    Button { showHelp = true } label: {
                        Card {
                            HStack(spacing: 14) {
                                IconBadge(symbol: "square.and.arrow.up", size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Print from other apps").font(.subheadline.weight(.semibold))
                                    Text("Share or Open in PrintJet from Files, Mail and Safari").font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(14)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack {
                        SectionTitle(text: "Recent activity")
                        if !state.history.isEmpty {
                            Button("See all") { tab = .activity }.font(.subheadline.weight(.semibold)).padding(.top, 8)
                        }
                    }
                    Card {
                        if state.history.isEmpty {
                            Text("Your print jobs will appear here.")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .padding(16)
                        } else {
                            ForEach(Array(state.history.prefix(3).enumerated()), id: \.element.id) { i, entry in
                                if i > 0 { Divider().padding(.leading, 52) }
                                HistoryRow(entry: entry)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.page)
            .navigationTitle("PrintJet")
            .navigationDestination(isPresented: $passport) { PassportView() }
            .navigationDestination(isPresented: $scanning) { DocScanView(paper: state.options.paper) }
            .navigationDestination(item: $scanMode) { ScanView(mode: $0) }
            .overlay {
                if loadingPhotos { ProgressView().controlSize(.large) }
            }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            loadingPhotos = true
            Task {
                let photos = await PhotoImport.sources(items)
                loadingPhotos = false
                photoItems = []
                state.open(PrintDocument.photos(photos))
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: importingWord ? WordImport.types : [.pdf, .image, .plainText] + WordImport.types) { result in
            importingWord = false
            if case .success(let url) = result { WebText.shared.handle(url, state: state) }
        }
        .onChange(of: importing) { _, now in if !now { importingWord = false } }
        .sheet(isPresented: $showHelp) { OtherAppsHelp() }
        .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 20, matching: .images)
        .intentRoutes(photos: $pickingPhotos, passport: $passport, scan: $scanning, documents: $importing,
                      printerScan: Binding(get: { scanMode == .scan }, set: { scanMode = $0 ? .scan : nil }))
    }
}

/**
 Side 2 of a two-sided-by-hand job, when no document is open: PrintJet was closed while the job
 waited for the stack to be turned over (or side 2 failed). Prints or skips the backs, then shows
 how it went. Also where a side 2 sent from the Live Activity reports back.
 */
struct SideTwoCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        if state.document == nil {
            if let pending = state.pendingBacks {
                waiting(pending)
            } else if case let .done(ok, message)? = state.job {
                result(ok: ok, message: message)
            } else if case let .cancelled(_, _, message)? = state.job {
                result(ok: nil, message: message)
            }
        }
    }

    private var sending: Bool {
        if case .sending? = state.job { return true }
        return false
    }

    private func waiting(_ pending: AppState.PendingBacks) -> some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                IconBadge(symbol: sending ? "printer.fill" : "arrow.triangle.2.circlepath", size: 44,
                          tint: sending ? .brand : .orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sending ? "Printing side 2 of \(pending.title)" : "Side 2 of \(pending.title) is waiting")
                        .font(.headline)
                    Text(sending ? "Sending to \(pending.printer.displayName)."
                         : "Turn the stack over, put it back in the tray, then print side 2 on \(pending.printer.displayName).")
                        .font(.footnote).foregroundStyle(.secondary)
                    if case .done(false, let message)? = state.job {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            HStack(spacing: 12) {
                if sending {
                    // Side 2 going out from here (no print screen open): stopped here too.
                    CancelPrintButton()
                } else {
                    Button { state.cancelBacks() } label: { Text("Skip").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button { Task { await state.printBacks() } } label: {
                        Text("Print side 2").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    /// [ok] nil: stopped with Cancel print.
    private func result(ok: Bool?, message: String) -> some View {
        Card {
            HStack(spacing: 14) {
                IconBadge(symbol: ok == true ? "checkmark" : ok == nil ? "xmark" : "exclamationmark", size: 44,
                          tint: ok == true ? .ok : ok == nil ? .secondary : .red)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ok == true ? "Printed" : ok == nil ? "Print cancelled" : "Didn't print").font(.headline)
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("OK") { state.job = nil }.font(.subheadline.weight(.semibold))
            }
            .padding(16)
        }
    }
}

/// The chosen printer, its status and what it can do.
struct PrinterCard: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dynamicTypeSize) private var typeSize
    var onChange: () -> Void

    var body: some View {
        // At accessibility text sizes the status goes under the name, which keeps its room.
        let stacked = typeSize.isAccessibilitySize
        Card {
            HStack(spacing: 14) {
                IconBadge(symbol: "printer", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.selected?.displayName ?? (state.scanning ? "Looking for printers" : "No printer selected"))
                        .font(.headline).lineLimit(stacked ? 3 : 2)
                    Text(state.selected?.subtitle.nilIfEmpty
                         ?? (state.selected == nil ? "Same Wi-Fi as this iPhone" : "On this network"))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(stacked ? 3 : 1)
                    if stacked { status.padding(.top, 4) }
                }
                Spacer(minLength: 8)
                if !stacked { status }
            }
            .padding(16)
            Divider()
            HStack {
                Text(state.selected?.capabilities ?? "")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(state.selected == nil ? "Find printers" : "Change printer", action: onChange)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var status: some View {
        Button {
            state.checkReachable(showChecking: true)
        } label: {
            StatusPill(readiness: state.readiness)
        }
        .buttonStyle(.plain)
        .disabled(state.selected == nil)
        .accessibilityHint("Checks the printer again")
    }
}

private struct OtherAppsHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Files, Mail and Safari").font(.headline)
                            Text("Share a PDF or picture and choose PrintJet in the row of apps (or Open in… → PrintJet).")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "square.and.arrow.up") }
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("WhatsApp and Word files").font(.headline)
                            Text("Share a .docx, then choose PrintJet in the row of apps. PrintJet turns it into a PDF on your phone, with the file's own pages.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "doc.text") }
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Photos").font(.headline)
                            Text("Tap Photos on PrintJet's Home to pick several pictures at once. iPhone's own Share → Print also works with your printer.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "photo.on.rectangle") }
                }
            }
            .navigationTitle("Print from other apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
