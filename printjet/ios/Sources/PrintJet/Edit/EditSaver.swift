import PDFKit
import UIKit

/**
 Writes the changes of a document into a new PDF: text as text, lines as lines. A page with Hide or Blur
 becomes a picture up to the topmost of these; what stands above is written as on any page. Off the main
 thread; it stops when its task is stopped.
 */
enum EditSaver {
    /**
     Writes [marks] on [from] to [out], and to [base] the document with what can't be undone any more. Gives
     back the objects that aren't in [base]. [sizes]: the pages as the objects were placed on them.
     */
    static func write(_ from: PdfRaw, _ marks: EditMarks, sizes: [CGSize], to out: URL, base: URL, far: (Double) -> Void) throws -> [EditItem] {
        func step() throws { try Task.checkCancellation() }
        let pdf = try EditPdf(from, step: step), covered = marks.covered.sorted()
        far(0.1)
        var items = marks.items
        if !covered.isEmpty {
            let seen = base.deletingLastPathComponent().appendingPathComponent("seen.pdf")
            // It still has what is covered.
            defer { try? FileManager.default.removeItem(at: seen) }
            try PdfFile.write(pdf.pdf, to: seen)
            let doc = try PdfFile.open(seen)
            var flat: [EditCovered] = []
            for (i, page) in covered.enumerated() {
                try step()
                let own = marks.on(page), below = Array(own.prefix((own.lastIndex { $0.look.covers } ?? -1) + 1)), gone = Set(below.map(\.id))
                flat.append(EditCovered(page: page, picture: try autoreleasepool { try picture(doc, page, below, sizes[page]) }, covers: covers(below, sizes[page], pdf.size(page))))
                items.removeAll { gone.contains($0.id) }
                far(0.1 + 0.6 * Double(i + 1) / Double(covered.count))
            }
            try pdf.replace(flat)
        }
        try PdfFile.write(pdf.pdf, to: base)
        far(0.8)
        if !items.isEmpty { try add(items, to: pdf, sizes: sizes) }
        try PdfFile.write(pdf.pdf, to: out)
        far(1)
        return items
    }

    private static func covers(_ items: [EditItem], _ size: CGSize, _ own: CGSize) -> [CGRect] { items.filter(\.look.covers).map { scaled($0.bounds, size, own) } }

    /// The screen's size of a page and the PDF's are the same but for what rounding makes of them.
    private static func scaled(_ r: CGRect, _ from: CGSize, _ to: CGSize) -> CGRect { r.applying(CGAffineTransform(scaleX: to.width / from.width, y: to.height / from.height)) }

    // MARK: - Pictures of pages

    /// A page as it looks, with [items] on it, to be printed.
    private static func drawn(_ doc: PDFDocument, _ page: Int, _ items: [EditItem], _ size: CGSize) throws -> UIImage {
        let edge = min(EditArt.most, max(size.width, size.height) * EditArt.print / 72)
        guard let paper = doc.page(at: page).flatMap({ DocText.image(of: $0, edge: edge) }) else { throw LibraryError("Page \(page + 1) can't be drawn.") }
        return try EditArt.flat(paper, size, items)
    }

    private static func picture(_ doc: PDFDocument, _ page: Int, _ items: [EditItem], _ size: CGSize) throws -> PdfPicture {
        guard let jpeg = try drawn(doc, page, items, size).jpegData(compressionQuality: 0.92), let (w, h, parts) = PdfShrinker.jpegSize(jpeg) else { throw LibraryError("Page \(page + 1) couldn't be saved.") }
        return PdfPicture(data: jpeg, isJpeg: true, width: w, height: h, parts: parts)
    }

    /// The part [area] of a page as it looks now, with everything on it.
    static func part(_ from: PdfRaw, _ marks: EditMarks, _ page: Int, _ size: CGSize, _ area: CGRect) throws -> CGImage {
        try cut(from, marks.gone[page] ?? [], page) { doc in
            let whole = try drawn(doc, 0, marks.on(page), size)
            guard let picture = whole.cgImage?.cropping(to: scaled(area, size, whole.size).integral) else { throw LibraryError("This part can't be taken as a picture.") }
            return picture
        }
    }

    /// Page [page] alone and without [places], opened for as long as [use] needs it.
    static func cut<T>(_ from: PdfRaw, _ places: Set<EditPlace>, _ page: Int, _ use: (PDFDocument) throws -> T) throws -> T {
        let pdf = try EditPdf(from, only: page), folder = ToolFolder.new()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("page.pdf")
        try PdfFile.write(pdf.pdf, to: file)
        return try use(PdfFile.open(file))
    }

    /// A PDF of one page, [size] in points, with nothing but [picture] on it.
    static func sheet(_ picture: CGImage, _ size: CGSize, to file: URL) throws {
        let page = try PdfCanvas.page(PdfSize(width: size.width, height: size.height)) { _ in
            let jpeg = UIImage(cgImage: picture).jpegData(compressionQuality: 0.92).flatMap(UIImage.init) ?? UIImage(cgImage: picture)
            jpeg.draw(in: CGRect(origin: .zero, size: size))
        }
        try PdfFile.write(page, to: file)
    }

    // MARK: - Objects

    private static func add(_ items: [EditItem], to pdf: EditPdf, sizes: [CGSize]) throws {
        let pages = Dictionary(grouping: items, by: \.page), order = pages.keys.sorted()
        var problem: (any Error)?
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: sizes[order[0]])).pdfData { context in
            for page in order where problem == nil {
                let own = pdf.size(page), size = sizes[page], cg = context.cgContext
                context.beginPage(withBounds: CGRect(origin: .zero, size: own), pageInfo: [:])
                cg.scaleBy(x: own.width / size.width, y: own.height / size.height)
                for item in pages[page] ?? [] where problem == nil {
                    autoreleasepool {
                        do {
                            try Task.checkCancellation()
                            try EditArt.write(item, in: cg)
                        } catch { problem = error }
                    }
                }
            }
        }
        if let problem { throw problem }
        for page in order { try pdf.flatten(page, under: (pages[page] ?? []).map { scaled($0.bounds, sizes[page], pdf.size(page)) }, draft: draft) }
        try pdf.draw(PdfRaw(data), on: order)
    }

    /// What was typed in a field that has no looks of its own, as [style] says: "/Helv 12 Tf 0 g".
    private static func draft(_ typed: String, _ size: PdfSize, _ style: String) -> PdfRaw? {
        var letters = 0.0, colour = UIColor.black
        EditCommands(Data(style.utf8)).each { command, operands in
            let n = operands.compactMap(\.number)
            switch command {
            case "Tf": letters = n.last ?? 0
            case "g" where n.count == 1: colour = UIColor(white: n[0], alpha: 1)
            case "rg" where n.count == 3: colour = UIColor(red: n[0], green: n[1], blue: n[2], alpha: 1)
            default: break
            }
            return true
        }
        let lines = typed.contains(where: \.isNewline)
        // 0: as large as fits.
        if letters <= 0 { letters = lines ? 12 : min(12, max(4, size.height * 0.7)) }
        let text = NSAttributedString(string: typed, attributes: [.font: PageFont.sans.font(letters), .foregroundColor: colour])
        return try? PdfCanvas.page(size) { _ in
            let high = text.size().height, top = lines ? 2 : max(0, (size.height - high) / 2)
            text.draw(with: CGRect(x: 2, y: top, width: max(1, size.width - 4), height: max(high, size.height - top)), options: .usesLineFragmentOrigin, context: nil)
        }
    }
}
