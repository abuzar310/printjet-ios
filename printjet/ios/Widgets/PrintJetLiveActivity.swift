import ActivityKit
import SwiftUI
import WidgetKit

/*
 The PrintJetLiveActivity widget extension: draws the print job's Live Activity on the Lock Screen
 and in the Dynamic Island. The app starts and updates it (PrintActivityController.swift); the
 views and the Print side 2 / Skip intents are shared with the app (Sources/PrintJet/LiveActivity).
 The same extension holds the Printer widget and the Control Center buttons (PrinterWidget.swift):
 one extension, so a free Apple ID still signs only two App IDs.
 */

@main
struct PrintJetWidgets: WidgetBundle {
    var body: some Widget {
        PrintJobLiveActivity()
        PrinterStatusWidget()
        if #available(iOS 18.0, *) {
            PrintPhotosControl()
            TestPageControl()
            ScanControl()
        }
    }
}

struct PrintJobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrintActivityAttributes.self) { context in
            PrintActivityLockScreen(attributes: context.attributes, state: context.state, stale: context.isStale)
                .activitySystemActionForegroundColor(PrintActivityLook.brand)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PrintActivityIsland.ExpandedLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PrintActivityIsland.ExpandedTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    PrintActivityIsland.ExpandedCenter(attributes: context.attributes)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PrintActivityIsland.ExpandedBottom(state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                PrintActivityIsland.CompactLeading(state: context.state)
            } compactTrailing: {
                PrintActivityIsland.CompactTrailing(state: context.state)
            } minimal: {
                PrintActivityIsland.Minimal(state: context.state)
            }
            .keylineTint(PrintActivityLook.brand)
        }
    }
}
