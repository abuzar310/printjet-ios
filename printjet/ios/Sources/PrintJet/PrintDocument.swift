import UIKit
import PDFKit
import CoreImage

/**
 What is being printed: pages from PDFs and photos, in order, so more files can be added to a job.

 Sheets are laid out by [Imposition] and drawn by [drawFace], for the preview and for the job, so
 what you see is what the printer gets.
 */
final class PrintDocument {

    enum Page {
        case pdf(CGPDFPage)
        case image(UIImage)
    }

    private(set) var title: String
    private(set) var pages: [Page]
    /// Keeps the PDF documents that own the CGPDFPages alive.
    private var owners: [PDFDocument]
    /// True when every page is a photo: photo sizes and layouts apply.
    var isPhotos: Bool { pages.allSatisfy { if case .image = $0 { true } else { false } } }
    var pageCount: Int { pages.count }

    private init(title: String, pages: [Page], owners: [PDFDocument]) {
        self.title = title
        self.pages = pages
        self.owners = owners
    }

    static func pdf(_ data: Data, title: String) -> PrintDocument? {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        let pages = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.pageRef }.map(Page.pdf)
        return pages.isEmpty ? nil : PrintDocument(title: title, pages: pages, owners: [doc])
    }

    static func images(_ images: [UIImage], title: String? = nil) -> PrintDocument? {
        guard !images.isEmpty else { return nil }
        return PrintDocument(title: title ?? (images.count == 1 ? "Photo" : "\(images.count) photos"), pages: images.map(Page.image), owners: [])
    }

    /// Opens a file from Files, Mail or the share sheet.
    static func file(at url: URL) -> PrintDocument? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let title = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf" || data.starts(with: Array("%PDF".utf8)) {
            return pdf(data, title: title)
        }
        guard let image = UIImage(data: data) else { return nil }
        return PrintDocument(title: title, pages: [.image(image)], owners: [])
    }

    static func testPage(printerName: String) -> PrintDocument {
        pdf(TestPage.render(printerName: printerName), title: "Test page")!
    }

    /// Adds another file's pages after these ("+" on the print screen).
    func append(_ other: PrintDocument) {
        pages += other.pages
        owners += other.owners
        if !title.hasSuffix("+ more") { title += " + more" }
    }

    func remove(at index: Int) {
        guard pages.indices.contains(index), pages.count > 1 else { return }
        pages.remove(at: index)
    }

    /// Size of page [index] as displayed, with a PDF page's own rotation applied.
    func size(_ index: Int) -> CGSize {
        guard pages.indices.contains(index) else { return CGSize(width: 1, height: 1) }
        switch pages[index] {
        case .pdf(let page):
            let box = page.getBoxRect(.mediaBox)
            return Self.rotation(page) % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        case .image(let image):
            return image.size
        }
    }

    // MARK: - Layout

    func plan(options: PrintOptions, selected: Set<Int>, printerDuplex: Bool) -> JobPlan {
        let chosen = Imposition.pages(count: pageCount, options: options, selected: selected)
        let faces = Imposition.faces(pages: chosen, size: size, options: options, photos: isPhotos)
        return Imposition.plan(faces: faces, options: options, printerDuplex: printerDuplex)
    }

    /// The faces of the sheets, before copies, for the preview.
    func previewFaces(options: PrintOptions, selected: Set<Int>) -> [Face] {
        let chosen = Imposition.pages(count: pageCount, options: options, selected: selected)
        return Imposition.faces(pages: chosen, size: size, options: options, photos: isPhotos)
    }

    // MARK: - Drawing

    /// A picture of one sheet side, [width] points wide.
    func preview(face: Face, options: PrintOptions, width: CGFloat) -> UIImage {
        let paper = options.paper.size
        let size = CGSize(width: width, height: width * paper.height / paper.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.scaleBy(x: size.width / paper.width, y: size.height / paper.height)
            drawFace(face, in: ctx.cgContext, options: options)
        }
        return options.color == .grayscale ? image.grayscale() : image
    }

    /// One source page on its own, for the page picker.
    func thumbnail(_ index: Int, height: CGFloat) -> UIImage {
        let s = size(index)
        let w = max(1, height * s.width / s.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: height), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: height))
            drawPage(index, in: CGRect(x: 0, y: 0, width: w, height: height), rotate: false, cg: ctx.cgContext)
        }
    }

    /// The job as a PDF, one page per face, on the chosen paper.
    func pdf(faces: [Face], options: PrintOptions) -> Data {
        let bounds = CGRect(origin: .zero, size: options.paper.size)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            for face in faces {
                ctx.beginPage()
                drawFace(face, in: ctx.cgContext, options: options)
            }
        }
    }

    /// Draws one sheet side onto portrait paper (UIKit coordinates, origin top-left).
    func drawFace(_ face: Face, in cg: CGContext, options: PrintOptions) {
        let paper = options.paper.size
        cg.saveGState()
        if face.rotated180 {
            cg.translateBy(x: paper.width, y: paper.height)
            cg.rotate(by: .pi)
        }
        if face.landscape {
            // Logical landscape coordinates onto the portrait sheet.
            cg.translateBy(x: paper.width, y: 0)
            cg.rotate(by: .pi / 2)
        }
        for p in face.placements { draw(p, in: cg, options: options) }

        let photoTiles = isPhotos && options.imageSize != .fullPage && options.layout == .single
        cg.setStrokeColor(UIColor(white: 0.55, alpha: 1).cgColor)
        cg.setLineWidth(0.5)
        if photoTiles {
            // Crop marks in the gap, lined up with each photo's edges, so nothing is printed on
            // the photo itself and a cut on the marks gives the exact size.
            for cell in face.cells { Self.cropMarks(around: cell, in: cg) }
        } else if options.borderLines || options.layout.isPoster {
            for cell in face.cells { cg.stroke(cell) }
        }
        cg.restoreGState()
    }

    /// Short marks just outside each corner, along the photo's edges.
    private static func cropMarks(around r: CGRect, in cg: CGContext) {
        let gap: CGFloat = 1, len: CGFloat = 4
        for (x, sx) in [(r.minX, -1.0), (r.maxX, 1.0)] {
            for (y, sy) in [(r.minY, -1.0), (r.maxY, 1.0)] {
                cg.move(to: CGPoint(x: x + sx * gap, y: y)); cg.addLine(to: CGPoint(x: x + sx * (gap + len), y: y))
                cg.move(to: CGPoint(x: x, y: y + sy * gap)); cg.addLine(to: CGPoint(x: x, y: y + sy * (gap + len)))
            }
        }
        cg.strokePath()
    }

    private func draw(_ p: Placement, in cg: CGContext, options: PrintOptions) {
        // A poster tile shows part of a page scaled up to cover all the tiles.
        let area = CGRect(
            x: p.cell.minX - p.crop.minX / p.crop.width * p.cell.width,
            y: p.cell.minY - p.crop.minY / p.crop.height * p.cell.height,
            width: p.cell.width / p.crop.width,
            height: p.cell.height / p.crop.height
        )
        let s = size(p.item)
        // Turn a page to fit a cell of the other orientation (n-up, photo cells), unless the
        // orientation was chosen by hand.
        let rotate = options.orientation == .auto && s.width != s.height && area.width != area.height
            && (s.width > s.height) != (area.width > area.height)
        let content = rotate ? CGSize(width: s.height, height: s.width) : s

        let rect: CGRect
        switch options.scaling {
        case .stretch:
            rect = area
        case .fit, .crop:
            let scale = options.scaling == .fit
                ? min(area.width / content.width, area.height / content.height)
                : max(area.width / content.width, area.height / content.height)
            let w = content.width * scale, h = content.height * scale
            let y = options.position == .top ? area.minY : area.midY - h / 2
            rect = CGRect(x: area.midX - w / 2, y: y, width: w, height: h)
        }
        cg.saveGState()
        cg.clip(to: p.cell)
        drawPage(p.item, in: rect, rotate: rotate, cg: cg)
        cg.restoreGState()
    }

    /// Draws page [index] filling [rect], turned 90° when [rotate].
    private func drawPage(_ index: Int, in rect: CGRect, rotate: Bool, cg: CGContext) {
        guard pages.indices.contains(index) else { return }
        cg.saveGState()
        cg.translateBy(x: rect.midX, y: rect.midY)
        if rotate { cg.rotate(by: .pi / 2) }
        let w = rotate ? rect.height : rect.width
        let h = rotate ? rect.width : rect.height
        let r = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        switch pages[index] {
        case .image(let image):
            UIGraphicsPushContext(cg)
            image.draw(in: r)
            UIGraphicsPopContext()
        case .pdf(let page):
            let box = page.getBoxRect(.mediaBox)
            let turn = Self.rotation(page)
            let shown = turn % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
            // PDF space is y-up: flip into r, scale the shown page to it, apply the page's
            // own /Rotate (clockwise), then move the media box to the origin.
            cg.translateBy(x: r.minX, y: r.maxY)
            cg.scaleBy(x: 1, y: -1)
            cg.scaleBy(x: w / shown.width, y: h / shown.height)
            cg.concatenate(Self.pageTransform(turn, box.size))
            cg.translateBy(x: -box.minX, y: -box.minY)
            cg.drawPDFPage(page)
        }
        cg.restoreGState()
    }

    private static func rotation(_ page: CGPDFPage) -> Int {
        ((Int(page.rotationAngle) % 360) + 360) % 360
    }

    /// Maps unrotated page space onto the page as shown, for /Rotate 0, 90, 180 or 270.
    private static func pageTransform(_ turn: Int, _ s: CGSize) -> CGAffineTransform {
        switch turn {
        case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: s.width)
        case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: s.width, ty: s.height)
        case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: s.height, ty: 0)
        default: .identity
        }
    }
}

private extension UIImage {
    func grayscale() -> UIImage {
        guard let ci = CIImage(image: self), let filter = CIFilter(name: "CIPhotoEffectMono") else { return self }
        filter.setValue(ci, forKey: kCIInputImageKey)
        guard let out = filter.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return self }
        return UIImage(cgImage: cg, scale: scale, orientation: imageOrientation)
    }
}

/// The built-in test page: colour swatches, a grey ramp and line detail.
enum TestPage {
    static func render(printerName: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext
            let ink = UIColor(red: 0.06, green: 0.1, blue: 0.19, alpha: 1)
            let margin: CGFloat = 48
            func text(_ s: String, _ y: CGFloat, size: CGFloat, bold: Bool = false, color: UIColor = ink) {
                let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
                (s as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: [.font: font, .foregroundColor: color])
            }
            cg.setStrokeColor(ink.cgColor)
            cg.stroke(page.insetBy(dx: 24, dy: 24))
            text("PrintJet", margin, size: 34, bold: true)
            UIColor(red: 0.12, green: 0.37, blue: 0.86, alpha: 1).setFill()
            cg.fill(CGRect(x: margin, y: margin + 46, width: 80, height: 4))
            text("Test page", margin + 70, size: 20, bold: true)
            text("Printer: \(printerName)", margin + 100, size: 13)
            text("Sent: " + Date().formatted(date: .abbreviated, time: .shortened), margin + 120, size: 13)
            text("If you can read this, PrintJet reached your printer.", margin + 140, size: 11, color: .darkGray)

            var y = margin + 180
            text("Colour", y, size: 13, bold: true); y += 22
            let swatches: [UIColor] = [.cyan, .magenta, .yellow, .black, .red, .green, .blue]
            let sw = (page.width - 2 * margin) / CGFloat(swatches.count)
            for (i, c) in swatches.enumerated() {
                c.setFill(); cg.fill(CGRect(x: margin + CGFloat(i) * sw, y: y, width: sw - 6, height: 50))
            }
            y += 80
            text("Greyscale", y, size: 13, bold: true); y += 22
            let steps = 11
            let gw = (page.width - 2 * margin) / CGFloat(steps)
            for i in 0..<steps {
                UIColor(white: 1 - CGFloat(i) / CGFloat(steps - 1), alpha: 1).setFill()
                cg.fill(CGRect(x: margin + CGFloat(i) * gw, y: y, width: gw, height: 30))
            }
            cg.stroke(CGRect(x: margin, y: y, width: page.width - 2 * margin, height: 30))
            y += 60
            text("Line detail", y, size: 13, bold: true); y += 24
            for i in 0..<20 {
                cg.setLineWidth(0.25 + CGFloat(i) * 0.1)
                cg.move(to: CGPoint(x: margin + CGFloat(i) * 24, y: y))
                cg.addLine(to: CGPoint(x: margin + CGFloat(i) * 24 + 12, y: y + 60))
                cg.strokePath()
            }
            text("PrintJet for iPhone", page.height - margin - 14, size: 10, color: .darkGray)
        }
    }
}
