import LagCaptureCore
import SwiftUI

extension Color {
    static let lagoon = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.26, green: 0.90, blue: 0.79, alpha: 1)
                : UIColor(red: 0, green: 0.43, blue: 0.40, alpha: 1)
        })
}

extension TestRun {
    var hasTitle: Bool {
        !details.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayTitle: String {
        if hasTitle { return details.title }
        return recording.source == .liveCamera ? "Live run" : "Imported video"
    }
}

func milliseconds(_ value: Double) -> String {
    (value * 1000).formatted(.number.precision(.fractionLength(2))) + " ms"
}
