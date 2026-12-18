import SwiftUI

/// Screenshot mode (`-PJScreen share-sheet`): the share extension's sheet as it opens over
/// Photos, with three sample photos and a printer. App only; the extension has no DemoMode.
struct ShareSheetDemo: View {
    @StateObject private var job: ShareJob = {
        let job = ShareJob(persisting: false)
        var o = PrintOptions()
        o.paper = .a4
        job.options = o
        if let doc = PrintDocument.images([DemoMode.photo(.sunset), DemoMode.photo(.hills), DemoMode.photo(.city)]) {
            job.installDemo(doc, printer: DemoMode.printers[0].name)
        }
        return job
    }()

    var body: some View {
        Color(uiColor: .systemBackground)
            .ignoresSafeArea()
            .sheet(isPresented: .constant(true)) {
                ShareSheetView(job: job).interactiveDismissDisabled()
            }
    }
}
