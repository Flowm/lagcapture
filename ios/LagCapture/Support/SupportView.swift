import SwiftUI

struct SupportView: View {
    private let details = """
        LagCapture \(AppInfo.version) (\(AppInfo.build))
        \(AppInfo.deviceModel) · iOS \(UIDevice.current.systemVersion)
        """

    var body: some View {
        List {
            Section {
                NavigationLink(value: Route.tutorial) {
                    Label("Tutorial", systemImage: "play.circle")
                }
            } footer: {
                Text("Practice with a demo or learn how to record, review and compare runs.")
            }

            Section {
                NavigationLink(value: Route.diagnostics) {
                    Label("Diagnostics", systemImage: "gauge.with.dots.needle.67percent")
                }
                NavigationLink(value: Route.privacy) {
                    Label("Privacy", systemImage: "hand.raised")
                }
            }

            Section("Troubleshooting") {
                DisclosureGroup("Camera or Photos access is blocked") {
                    Text(
                        "Check LagCapture’s permissions in Settings. For limited Photos access, include the video you want to import. Files and the demos work without either permission."
                    )
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: url)
                    }
                }
                DisclosureGroup("Auto-detect misses the button") {
                    Text(
                        "Film the button from the side in steady light. Keep your finger clear of the moving edge and pause between presses. If needed, drag Input over the button and Response over the part of the screen that changes."
                    )
                }
                DisclosureGroup("The meters jump at rest") {
                    Text(
                        "Steady the phone and try brighter, even lighting. If both meters still move together, turn on Reduce lighting flicker in Settings. Leave some stationary background visible outside the boxes."
                    )
                }
                DisclosureGroup("The latency looks wrong") {
                    Text(
                        "In Frame review, check which frames mark the press and the screen change. Check the actuation point in Detection Settings. A press labeled “flagged” has a frame gap that can make timing less precise."
                    )
                    Text("For slow-motion exports, try importing the original. Only adjust the slowdown factor if you know the playback speed.")
                }
                DisclosureGroup("A recording was interrupted") {
                    Text(
                        "Check available storage, then look under Unfinished recordings in Runs. Tap Recover recording to retry analysis. Keep the movie and its matching data file together. Discard deletes both."
                    )
                }
            }

            Section {
                Text(details).font(.subheadline.monospacedDigit()).textSelection(.enabled)
                ShareLink(item: details, subject: Text("LagCapture support")) {
                    Label("Share support details", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("Report a problem")
            } footer: {
                Text(
                    "Only the details above are shared. Include what happened, the steps to reproduce it and the frame rate if relevant. If you’re testing a beta, open LagCapture in TestFlight and choose Send Beta Feedback."
                )
            }
        }
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
    }
}
