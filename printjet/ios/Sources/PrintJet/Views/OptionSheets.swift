import SwiftUI

/// The settings behind each row of the print screen.
struct OptionSheetView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    var which: PrintView.OptionSheet

    var body: some View {
        NavigationStack {
            Form {
                switch which {
                case .pages: PagesOptions()
                case .layout: LayoutOptions()
                case .sides: SidesOptions()
                case .size: SizeOptions()
                case .paper: PaperOptions()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var title: String {
        switch which {
        case .pages: "Pages"
        case .layout: "Multi-page printing"
        case .sides: "Two-sided printing"
        case .size: "Size and layout"
        case .paper: "Paper and quality"
        }
    }
}

/// A list of choices with a checkmark on the selected one. Choices can be disabled with a reason.
struct ChoiceList<T: Hashable>: View {
    var choices: [T]
    @Binding var selection: T
    var label: (T) -> String
    var detail: (T) -> String? = { _ in nil }
    var disabled: (T) -> Bool = { _ in false }

    var body: some View {
        ForEach(choices, id: \.self) { choice in
            Button {
                selection = choice
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(choice)).foregroundStyle(disabled(choice) ? .secondary : .primary)
                        if let d = detail(choice) {
                            Text(d).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if choice == selection {
                        Image(systemName: "checkmark").foregroundStyle(Color.brand).fontWeight(.semibold)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled(choice))
            // One tick, from the row that became selected.
            .sensoryFeedback(.selection, trigger: selection) { _, new in new == choice }
        }
    }
}

// MARK: - Pages

private struct PagesOptions: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        let count = state.document?.pageCount ?? 0
        Section {
            ChoiceList(choices: PageSet.allCases, selection: $state.options.pageSet, label: \.label)
        }
        if state.options.pageSet == .range {
            Section {
                TextField("For example 1-3, 5, 8-", text: $state.options.range)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
            } header: {
                Text("Pages to print")
            } footer: {
                if !state.options.range.isEmpty && Imposition.parseRange(state.options.range, count: count) == nil {
                    Text("Use page numbers from 1 to \(count), with commas and dashes.").foregroundStyle(.red)
                } else {
                    Text("\"8-\" means page 8 to the end. \"3-1\" prints backwards.")
                }
            }
        }
        if state.options.pageSet == .selected, let doc = state.document {
            Section {
                PageGrid(doc: doc)
            } header: {
                HStack {
                    Text("Tap pages to include them")
                    Spacer()
                    Button("All") { state.selectedPages = Set(0..<count) }.font(.footnote)
                    Button("None") { state.selectedPages = [] }.font(.footnote).padding(.leading, 8)
                }
            }
        }
        Section {
            Toggle("Print in reverse order", isOn: $state.options.reverse)
        } footer: {
            Text("Last page first, so the stack comes out in order on printers that stack face up.")
        }
    }
}

private struct PageGrid: View {
    @EnvironmentObject private var state: AppState
    var doc: PrintDocument

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10)], spacing: 10) {
            ForEach(0..<doc.pageCount, id: \.self) { i in
                let on = state.selectedPages.contains(i)
                Button {
                    if on { state.selectedPages.remove(i) } else { state.selectedPages.insert(i) }
                } label: {
                    VStack(spacing: 4) {
                        PageThumbnail(doc: doc, index: i)
                            .opacity(on ? 1 : 0.35)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Color.brand : .secondary)
                                    .background(Circle().fill(.white))
                                    .padding(4)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .shadow(color: .black.opacity(0.12), radius: 2)
                        Text("\(i + 1)").font(.caption).foregroundStyle(.secondary)
                    }
                    .animation(.snappy(duration: 0.2), value: on)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(i + 1), \(on ? "included" : "not included")")
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: state.selectedPages)
    }
}

/// One page of the picker, drawn once rather than on every tap.
private struct PageThumbnail: View {
    var doc: PrintDocument
    var index: Int
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Rectangle().fill(.white).aspectRatio(0.71, contentMode: .fit)
            }
        }
        .frame(height: 100)
        // Drawn again only if the pages change under it.
        .task(id: [index, doc.pageCount]) {
            if let drawn = await doc.thumbnail(index, height: 100) { image = drawn }
        }
    }
}

// MARK: - Multi-page

private struct LayoutOptions: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Section("Pages per sheet") {
            ChoiceList(choices: [Layout.single, .nUp(2), .nUp(4), .nUp(6), .nUp(9)], selection: $state.options.layout, label: \.label)
        }
        Section {
            ChoiceList(choices: [Layout.poster(2), .poster(3), .poster(4)], selection: $state.options.layout, label: \.label,
                       detail: { if case .poster(let k) = $0 { "\(k * k) sheets per page, with cut lines" } else { nil } })
        } header: {
            Text("Poster")
        } footer: {
            Text("Enlarges each page across several sheets you trim and tape together.")
        }
        Section {
            ChoiceList(choices: [Layout.booklet], selection: $state.options.layout, label: \.label,
                       detail: { _ in "Fold the printed stack in half to read it like a book" })
        } footer: {
            Text(state.selected?.duplex == true
                 ? "Booklets print on both sides."
                 : "Your printer prints one side at a time, so PrintJet will ask you to turn the stack over halfway.")
        }
        Section {
            Toggle("Print border lines", isOn: $state.options.borderLines)
        } footer: {
            Text("A thin frame around each page on the sheet.")
        }
    }
}

// MARK: - Two-sided

private struct SidesOptions: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        let duplex = state.selected?.duplex == true
        Section {
            ChoiceList(choices: Sides.allCases, selection: $state.options.sides, label: \.label,
                       detail: { side in
                           switch side {
                           case .one: nil
                           case .printer: duplex ? "Your printer turns the paper itself" : "Your printer can't print the back by itself"
                           case .manual: "PrintJet prints the fronts, you turn the stack over, then it prints the backs"
                           }
                       },
                       disabled: { $0 == .printer && !duplex })
        } footer: {
            if state.options.layout == .booklet {
                Text("Booklets always print on both sides.")
            }
        }
        if state.options.sides != .one && state.options.layout != .booklet {
            Section("Binding") {
                ChoiceList(choices: FlipEdge.allCases, selection: $state.options.flip, label: \.label)
            }
        }
        if state.options.sides == .manual || (state.options.layout == .booklet && !duplex) {
            Section {
                Toggle("Print backs in reverse order", isOn: $state.options.reverseBacks)
                Toggle("Turn backs upside down", isOn: $state.options.rotateBacks)
            } header: {
                Text("Turning over by hand")
            } footer: {
                Text("Most printers need the backs in reverse order. If side 2 comes out on the wrong sheet or upside down, change these and try 2 pages first. PrintJet remembers your choice.")
            }
        }
    }
}

// MARK: - Size and layout

private struct SizeOptions: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        if state.document?.isPhotos == true {
            Section {
                ChoiceList(choices: ImageSize.printSizes.contains(state.options.imageSize) ? ImageSize.printSizes : ImageSize.printSizes + [state.options.imageSize], selection: $state.options.imageSize, label: \.label)
            } header: {
                Text("Photo size")
            }
            if state.options.imageSize != .fullPage {
                Section {
                    Toggle("Fill the sheet with copies", isOn: $state.options.fillSheet)
                } footer: {
                    Text("Repeats each photo as many times as fit on the paper, with cut lines. Handy for passport and ID photos.")
                }
            }
        }
        Section("Scaling") {
            ChoiceList(choices: Scaling.allCases, selection: $state.options.scaling, label: \.label,
                       detail: { s in
                           switch s {
                           case .fit: "Whole page, keeps its shape"
                           case .crop: "Fills the space, trims the edges"
                           case .stretch: "Fills the space, may change its shape"
                           }
                       })
        }
        Section("Orientation") {
            Picker("Orientation", selection: $state.options.orientation) {
                ForEach(Orientation.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: state.options.orientation)
        }
        Section {
            ChoiceList(choices: Margins.allCases, selection: $state.options.margins, label: \.label)
        } header: {
            Text("Margins")
        } footer: {
            Text("Most printers can't print right to the edge; with no margins the outer few millimetres may be cut off.")
        }
        Section("Position") {
            Picker("Position", selection: $state.options.position) {
                ForEach(Position.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: state.options.position)
        }
    }
}

// MARK: - Paper and quality

private struct PaperOptions: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Section("Paper size") {
            ChoiceList(choices: Paper.allCases, selection: $state.options.paper, label: \.label, detail: { $0.detail })
        }
        Section {
            Picker("Paper type", selection: $state.options.paperType) {
                ForEach(PaperType.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: state.options.paperType)
        } header: {
            Text("Paper type")
        } footer: {
            Text("Photo paper and Best quality ask the printer for its photo mode: slower, richer colour.")
        }
        Section("Quality") {
            Picker("Quality", selection: $state.options.quality) {
                ForEach(Quality.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: state.options.quality)
        }
        Section {
            Picker("Colour", selection: $state.options.color) {
                ForEach(ColorMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: state.options.color)
            .disabled(state.selected?.color == false)
        } header: {
            Text("Colour")
        } footer: {
            if state.selected?.color == false {
                Text("This printer prints in black and white.")
            } else {
                Text("Grayscale saves colour ink.")
            }
        }
    }
}
