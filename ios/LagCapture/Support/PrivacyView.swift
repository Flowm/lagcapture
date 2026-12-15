import SwiftUI

struct PrivacyView: View {
    var body: some View {
        List {
            Section {
                Text("LagCapture analyzes video on your iPhone. It sends no recordings or results to the developer and uses no analytics or tracking.")
                if let address = Bundle.main.object(forInfoDictionaryKey: "PrivacyPolicyURL") as? String,
                    let url = URL(string: address)
                {
                    Link("Privacy policy", destination: url)
                }
            }
            Section("Camera and imports") {
                Text("Live runs record video without microphone audio. Photos access lets LagCapture copy the selected original. Photos may download it from iCloud.")
            }
            Section("Storage and deletion") {
                Text("Videos, notes and results stay in Files under On My iPhone → LagCapture. Your device backup may include them.")
                Text("Delete a run to remove its saved video and results. The source in Photos or Files stays in place. Remove diagnostic copies separately in Files.")
            }
            Section("Sharing") {
                Text("You choose what to share and where to send it. CSV files include run titles. Original videos can contain audio and location information.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
