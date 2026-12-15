import SwiftUI

struct SupportView: View {
    @State private var copied = false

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
                        "Check LagCapture’s permissions in Settings. For limited Photos access, include the video you want to import. Files and the demo work without either permission."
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

            Section("Support") {
                if let project = URL(string: "https://github.com/Flowm/lagcapture") {
                    Link(destination: project.appending(path: "issues")) {
                        Label("Report an issue", systemImage: "exclamationmark.bubble")
                    }
                    Link(destination: project) {
                        Label("View project on GitHub", systemImage: "arrow.up.right.square")
                    }
                }
                Button(copied ? "Diagnostics copied" : "Copy diagnostics", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = details
                    copied = true
                }
                .accessibilityHint("Copies the app version and build, device model and iOS version.")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
        }
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
    }
}
