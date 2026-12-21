import SwiftUI
import PDFKit

/**
 Screenshot mode only (`-PJScreen word-checks`): the converter's checks (WordChecks, the same as
 Tests/run-word-checks.sh) run on the iPhone simulator, then the sample notice is converted with
 WebKit and the PDF measured, so a screenshot shows whether the pages come out as Word lays them:
 paper size, text column edges, header, footer and its page count. Not reachable in normal use.
 */
struct WordChecksScreen: View {
    struct Line: Identifiable {
        let id = UUID()
        let name: String
        let ok: Bool
        let detail: String
    }

    @State private var lines: [Line] = []
    @State private var summary = "Running…"

    var body: some View {
        NavigationStack {
            List {
                Section("Word to PDF on this iPhone") {
                    Text(summary).font(.footnote.monospaced())
                }
                Section("Checks") {
                    ForEach(lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: line.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(line.ok ? Color.ok : Color.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name).font(.footnote.weight(.semibold))
                                if !line.detail.isEmpty {
                                    Text(line.detail).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Word checks")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await run() }
    }

    private func run() async {
        let checks = await withCheckedContinuation { (c: CheckedContinuation<[WordChecks.Result], Never>) in
            let t = Thread { c.resume(returning: WordChecks.run()) }
            t.stackSize = 16 << 20
            t.start()
        }
        let failed = checks.filter { !$0.passed }
        var out: [Line] = failed.map { Line(name: $0.name, ok: false, detail: $0.detail) }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PrintJetWordChecks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let docx = dir.appendingPathComponent("notice.docx")
        let pdfURL = dir.appendingPathComponent("notice.pdf")
        var info = ""
        do {
            try WordSamples.demo().write(to: docx)
            let started = Date()
            let engine = WordToPdf()
            let result = try await engine.convert(docx, kind: .docx, options: WordOptions(), to: pdfURL)
            let seconds = Date().timeIntervalSince(started)
            info = String(format: "%d pages in %.1f s\n", result.pages, seconds) + result.diagnostics
            out += Self.measure(pdfURL)
        } catch {
            out.append(Line(name: "Convert the sample notice", ok: false, detail: error.localizedDescription))
        }
        out.append(Line(name: "\(checks.count - failed.count) of \(checks.count) converter checks passed", ok: failed.isEmpty, detail: ""))
        lines = out
        let bad = out.filter { !$0.ok }.count
        summary = (bad == 0 ? "All passed" : "\(bad) failed") + "\n" + info
    }

    /// Where WebKit and the renderer put things on the sample's pages (A4, 1-inch margins:
    /// the text column runs from 72 to 523.3 pt; header and footer 35.4 pt from the edges).
    static func measure(_ url: URL) -> [Line] {
        guard let pdf = PDFDocument(url: url) else { return [Line(name: "Open the PDF", ok: false, detail: "")] }
        var lines: [Line] = []
        func near(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat) -> Bool { abs(a - b) <= tolerance }
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }

        lines.append(Line(name: "Two pages", ok: pdf.pageCount == 2, detail: "\(pdf.pageCount) pages"))
        guard let first = pdf.page(at: 0) else { return lines }
        let box = first.bounds(for: .mediaBox)
        lines.append(Line(name: "A4 paper (595.3 × 841.9 pt)", ok: near(box.width, 595.3, 1) && near(box.height, 841.9, 1),
                          detail: "\(f(box.width)) × \(f(box.height)) pt"))
        let height = box.height

        func found(_ text: String, page index: Int) -> [CGRect] {
            guard let page = pdf.page(at: index) else { return [] }
            return pdf.findString(text, withOptions: []).compactMap { sel in
                sel.pages.contains(page) ? sel.bounds(for: page) : nil
            }
        }

        if let r = found("Class 7B", page: 0).first {
            lines.append(Line(name: "Text column starts at the left margin (72 pt)", ok: near(r.minX, 72, 2.5),
                              detail: "x \(f(r.minX)), top \(f(height - r.maxY)) pt from the top edge"))
            lines.append(Line(name: "First line at the top margin (72 pt)", ok: (height - r.maxY) > 68 && (height - r.maxY) < 84,
                              detail: "\(f(height - r.maxY)) pt"))
        } else {
            lines.append(Line(name: "Find \"Class 7B\" on page 1", ok: false, detail: ""))
        }
        if let r = found("12 March", page: 0).first {
            lines.append(Line(name: "Right tab ends at the right margin (523.3 pt)", ok: near(r.maxX, 523.3, 2.5), detail: "x \(f(r.maxX))"))
        } else {
            lines.append(Line(name: "Find \"12 March\" on page 1", ok: false, detail: ""))
        }
        for index in 0..<min(2, pdf.pageCount) {
            if let r = found("Greenfield School", page: index).first {
                lines.append(Line(name: "Header on page \(index + 1)", ok: near(r.minX, 72, 2.5) && (height - r.maxY) > 30 && (height - r.maxY) < 44,
                                  detail: "x \(f(r.minX)), top \(f(height - r.maxY))"))
            } else {
                lines.append(Line(name: "Header on page \(index + 1)", ok: false, detail: "not found"))
            }
            let label = "Page \(index + 1) of 2"
            // The footer, not the body text that mentions it: near the bottom edge.
            if let r = found(label, page: index).first(where: { $0.minY < 60 }) {
                lines.append(Line(name: "Footer \"\(label)\" centred", ok: near(r.midX, 297.65, 3) && r.minY > 30 && r.minY < 44,
                                  detail: "centre \(f(r.midX)), bottom \(f(r.minY)) pt above the edge"))
            } else {
                lines.append(Line(name: "Footer \"\(label)\"", ok: false, detail: "not found"))
            }
        }
        if let r = found("Term 2 notice", page: 0).first {
            lines.append(Line(name: "Header's right part at the right margin", ok: near(r.maxX, 523.3, 2.5), detail: "x \(f(r.maxX))"))
        }
        return lines
    }
}
