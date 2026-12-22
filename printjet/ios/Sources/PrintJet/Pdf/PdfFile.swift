import CryptoKit
import PDFKit
import UIKit

/// A PDF that opens only with a password; [wrong]: the one that was tried isn't it.
struct LockedPdf: Error {
    var wrong = false
}

/// Whole PDFs, for all tools: opening, taking pages out, writing.
enum PdfFile {
    /// Throws LockedPdf if it needs a password, or another one.
    static func open(_ file: URL, password: String = "") throws -> PDFDocument {
        guard let doc = PDFDocument(url: file) else { throw LibraryError("This PDF can't be opened. It may be damaged.") }
        if doc.isLocked, !doc.unlock(withPassword: password) { throw LockedPdf(wrong: !password.isEmpty) }
        guard doc.pageCount > 0 else { throw LibraryError("This PDF has no pages.") }
        return doc
    }

    /// Pages of [doc], counted from 0, as a document of their own without a password.
    static func taking(_ pages: [Int], from doc: PDFDocument) -> PDFDocument {
        let out = PDFDocument()
        for i in pages { if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) } }
        return out
    }

    static func write(_ doc: PDFDocument, to file: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard doc.write(to: file, withOptions: options) else { throw LibraryError("The PDF couldn't be written. The iPhone may be full.") }
    }

    /// Pictures as a PDF, each on a page of the paper that is usual here, turned if the picture lies.
    static func write(pictures: [URL], to file: URL) throws {
        let pages = pictures.map { DocScanPage(url: $0) }
        do { try ScanImaging.pdf(pages, filter: .original, paper: Paper.localDefault.size).write(to: file) } catch { throw LibraryError("The PDF couldn't be written. The iPhone may be full.") }
    }

    /// Tells a file again, whatever its name.
    static func mark(_ files: [URL]) -> String? {
        var sum = SHA256()
        for file in files {
            guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? handle.close() }
            while let part = try? handle.read(upToCount: 1 << 20), !part.isEmpty { sum.update(data: part) }
        }
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
