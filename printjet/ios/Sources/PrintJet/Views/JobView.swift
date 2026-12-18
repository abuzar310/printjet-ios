import SwiftUI

/// The job's steps, the turn-over pause for two-sided by hand, then the result.
struct JobView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var ipp = IppCenter.shared
    @Environment(\.hidePrintScreen) private var hidePrintScreen
    var onChangePrinter: () -> Void

    private var done: (ok: Bool, message: String)? {
        if case let .done(ok, message)? = state.job { return (ok, message) }
        return nil
    }

    private var manual: Bool {
        switch state.job {
        case .turnOver?: return true
        case .sending(_, let of)?: return of == 2
        default:
            // Before sending and once done: as the job is planned, so one page ticked on a
            // two-sided job (printed on one side, Imposition.plan) shows no turning over.
            guard let doc = state.document else { return false }
            return doc.plan(options: state.options, selected: state.selectedPages, printerDuplex: state.selected?.duplex == true).isManual
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        icon.padding(.top, 28)
                        Text(title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        Text(subtitle)
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)

                        if case let .turnOver(sheets)? = state.job {
                            TurnOverGuide(sheets: sheets, options: state.options)
                        }

                        Card {
                            if manual {
                                Step(title: "Print side 1", state: stepState(0), detail: sendDetail(0))
                                Divider().padding(.leading, 52)
                                Step(title: "Turn the stack over", state: stepState(1))
                                Divider().padding(.leading, 52)
                                Step(title: "Print side 2", state: stepState(2), detail: sendDetail(2))
                            } else {
                                Step(title: "Prepare pages", state: stepState(0))
                                Divider().padding(.leading, 52)
                                Step(title: "Send to \(state.selected?.name ?? "printer")", state: stepState(2), detail: sendDetail(2))
                            }
                        }
                        .padding(.top, 8)
                    }
                    .padding(24)
                }
                footer
            }
            .background(Color.page)
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(done == nil)
            // Turn over (warning), side 2 starting, sent (success) or failed (error).
            .sensoryFeedback(trigger: state.job) { old, new in JobFeedback.feedback(from: old, to: new) }
            .toolbar {
                // While it runs, the job can carry on behind the tabs; the tab bar shows it.
                if let hidePrintScreen, state.job != nil, done == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Hide", action: hidePrintScreen)
                            .accessibilityHint("The job carries on. Tap it above the tab bar to come back.")
                    }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if case .turnOver? = state.job {
            bar {
                Button { state.cancelBacks() } label: { Text("Skip side 2").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                Button { Task { await state.printBacks() } } label: { Text("Print side 2").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        } else if let done {
            bar {
                if done.ok {
                    Button { state.job = nil } label: { Text("Print again").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button { state.closeDocument() } label: { Text("Done").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button { onChangePrinter() } label: { Text("Change printer").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button {
                        // Side 2 failed: send the backs again, not the whole document.
                        if state.pendingBacks != nil { Task { await state.printBacks() } } else { state.job = nil }
                    } label: { Text("Try again").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) { content() }
                .controlSize(.large)
                .padding(16)
        }
        .background(.bar)
    }

    private var navTitle: String {
        switch state.job {
        case .turnOver?: return "Turn the pages over"
        case .done(let ok, _)?: return ok ? "Sent to printer" : "Print failed"
        default: return "Printing"
        }
    }

    private var title: String {
        switch state.job {
        case .turnOver?: return "Side 1 is printing"
        case .done(let ok, _)?: return ok ? "Your document is on its way" : "The printer didn't take the job"
        case .sending(let side, let of)? where of == 2: return "Printing side \(side)"
        default: return "Sending to \(state.selected?.name ?? "printer")"
        }
    }

    private var subtitle: String {
        switch state.job {
        case .turnOver?: return "When every sheet is out, turn the stack over and put it back, then tap Print side 2 here or on the Lock Screen."
        case .done(_, let message)?: return message
        default: return "You can leave PrintJet. The job keeps going, and the Lock Screen shows how it's doing."
        }
    }

    private var iconStyle: (symbol: String, tint: Color) {
        switch state.job {
        case .turnOver?: return ("arrow.triangle.2.circlepath", Color.orange)
        case .done(let ok, _)?: return ok ? ("checkmark", Color.ok) : ("exclamationmark", Color.red)
        default: return ("printer.fill", Color.brand)
        }
    }

    private var icon: some View {
        let (symbol, tint) = iconStyle
        return Image(systemName: symbol)
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 84, height: 84)
            .background(tint.opacity(0.14), in: Circle())
    }

    private enum StepState { case waiting, active, done, failed }

    /// Steps: 0 first send (or prepare), 1 turn over (manual only), 2 last send.
    private func stepState(_ index: Int) -> StepState {
        switch state.job {
        case .preparing?: return index == 0 ? .active : .waiting
        case .sending(let side, let of)?:
            if of == 1 { return index == 0 ? .done : (index == 2 ? .active : .waiting) }
            if side == 1 { return index == 0 ? .active : .waiting }
            return index < 2 ? .done : .active
        case .turnOver?: return index == 0 ? .done : (index == 1 ? .active : .waiting)
        case .done(let ok, _)?: return ok ? .done : (index == 2 ? .failed : .done)
        case nil: return .waiting
        }
    }

    /// Direct IPP or AirPrint, and how far it got, under the step that is sending (or sent last).
    private func sendDetail(_ index: Int) -> String? {
        guard let line = ipp.job?.summary else { return nil }
        switch state.job {
        case .sending(let side, let of)?: return index == (of == 2 && side == 1 ? 0 : 2) ? line : nil
        case .turnOver?: return index == 0 ? line : nil
        case .done?: return index == 2 ? line : nil
        default: return nil
        }
    }

    private struct Step: View {
        var title: String
        var state: StepState
        var detail: String? = nil

        var body: some View {
            HStack(spacing: 14) {
                Group {
                    switch state {
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.ok)
                    case .active: ProgressView()
                    case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                    case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
                    }
                }
                .font(.title3)
                .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(state == .waiting ? .secondary : .primary)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, detail == nil ? 0 : 8)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
        }
    }
}

/// How to reload the stack for side 2, and what to change if the backs come out wrong.
private struct TurnOverGuide: View {
    var sheets: Int
    var options: PrintOptions

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                row(1, "Wait until all \(sheets) \(sheets == 1 ? "sheet has" : "sheets have") come out.")
                row(2, "Pick up the stack without changing its order.")
                // Always left-to-right: for short-edge binding the backs are already
                // drawn turned 180° (see Imposition.plan), so the stack turns the same way.
                row(3, "Turn it over left-to-right, like a page in a book.")
                row(4, "Put it back in the paper tray the way you load blank paper, then tap Print side 2.")
                Divider()
                Label {
                    Text("Backs in the wrong order or upside down? Change “Print backs in reverse order” or “Turn backs upside down” in Two-sided settings. Try 2 pages first.")
                        .font(.footnote).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "lightbulb").foregroundStyle(.orange)
                }
            }
            .padding(16)
        }
    }

    private func row(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.brand)
                .frame(width: 26, height: 26)
                .background(Color.brand.opacity(0.12), in: Circle())
            Text(text).font(.subheadline)
            Spacer(minLength: 0)
        }
    }
}
