import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct EditorView: View {
    @Bindable var session: ReplaySession
    let library: RunLibrary
    @State private var image: CGImage?
    @State private var showDetails = false
    @State private var showSettings = false
    @State private var search = RegionSearch()

    var body: some View {
        let info = session.info
        Form {
            if session.details.isDemo == true {
                Text("Tap Analyze to measure 12 simulated key presses. Try both demos to compare Standard and Game Mode.")
                    .font(.subheadline)
            }
            RecordingPlacement(info: info, url: session.draft.movie, regions: $session.regions, image: $image, search: search)
            if info.source == .photosResource {
                Text("Imported the original Photos resource. Check the playback speed before trusting its timing.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if info.fps < 60 {
                Label("Below 60 fps. Frame sampling limits timing accuracy.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        }
        .navigationTitle("Place regions")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { library.discard() } }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                RunSetupActions(
                    actuationPoint: session.settings.actuationPoint,
                    editDetails: { showDetails = true }, openSettings: { showSettings = true })
                Button {
                    library.analyze(session)
                } label: {
                    Label("Analyze", systemImage: "waveform.path.ecg").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(image == nil)
            }
            .disabled(library.activity != nil || search.searching)
            .padding(.horizontal).padding(.bottom, 8).background(.bar)
        }
        .sheet(isPresented: $showSettings) {
            RunSettingsSheet(settings: $session.settings, source: info.source)
        }
        .sheet(isPresented: $showDetails) {
            DetailsSheet(details: session.details) { session.details = $0 }
        }
        .alert(
            "Was this video slowed down?",
            isPresented: Binding(
                get: { session.slowMotionHint != nil }, set: { if !$0 { session.slowMotionHint = nil } }
            ), presenting: session.slowMotionHint
        ) { hint in
            Button("Keep file timing", role: .cancel) { library.analyze(session, keepOriginal: true) }
            ForEach(hint.slowdownFactors, id: \.self) { factor in
                let hold = hint.rawValue * 1000 / factor
                Button("\(factor)× slowdown · \(hold) ms Hold") {
                    session.settings.timeScale = 1 / Double(factor)
                    library.analyze(session)
                }
            }
        } message: { hint in
            Text(
                "Most Holds last about \(hint.rawValue) seconds in this file. Only correct a known slow-motion export. The live guide uses a 500 ms Hold and calibration uses about 1 second."
            )
        }
    }

}
