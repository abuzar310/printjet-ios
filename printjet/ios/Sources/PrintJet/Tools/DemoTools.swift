import SwiftUI

/**
 The sample screens of the tools and My files: `-PJScreen tools`, `files`, `files-grid`, `doc`,
 `ask` and the like. A new tool adds its screens to [home] or [files].
 */
@MainActor
enum DemoTools {
    nonisolated static func inFiles(_ screen: String) -> Bool { screen.hasPrefix("files") || screen.hasPrefix("doc-") }

    /// The first screens of an app without documents stay as they are.
    static var withFiles: Bool { DemoMode.screen != "home-new" }

    private static func file(_ name: String) -> Doc? { Library.shared.tree.docs.first { $0.name == name } }

    /// What is open on Home.
    static var home: [Route] {
        guard let screen = DemoMode.screen else { return [] }
        switch screen {
        case _ where screen.hasPrefix("passport-"): return [.passportPhoto]
        case _ where DocScanDemo.opensFromHome: return [.docScan]
        case _ where DemoMode.scanMode != nil: return [DemoMode.scanMode == .copy ? .tool(ToolStart(tool: .copy)) : .printerScan]
        case "tools": return [.allTools(.scan)]
        case "tools-ai": return [.allTools(.ai)]
        case "ask", "ask-chat": return [.tool(ToolStart(tool: .ask, files: screen == "ask-chat" ? file("Rental agreement").map { [ToolFile($0)] } ?? [] : []))]
        case "ask-task": return [.tool(ToolStart(tool: .ask, part: .summarise, files: file("Rental agreement").map { [ToolFile($0)] } ?? []))]
        default: return []
        }
    }

    /// What is open on the Files tab.
    static var files: [Route] {
        switch DemoMode.screen {
        case "doc-pdf": file("Rental agreement").map { [.doc($0.id)] } ?? []
        case "doc-word": file("Letter to the school").map { [.doc($0.id)] } ?? []
        case "doc-picture": file("Market").map { [.doc($0.id)] } ?? []
        case "files-folder": file("Bills").map { [.folder($0.id)] } ?? []
        default: []
        }
    }
}
