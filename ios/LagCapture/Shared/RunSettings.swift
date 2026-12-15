import LagCaptureCore
import SwiftUI

struct RunSetupActions: View {
    let actuationPoint: Double
    var locked = false
    let editDetails: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: editDetails) {
                Label("Run details", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            Divider().frame(height: 20)
            Button(action: openSettings) {
                Group {
                    if locked {
                        Label("Setup Check", systemImage: "checklist")
                    } else {
                        Label("Settings · \(actuationPoint.formatted(.percent))", systemImage: "slider.horizontal.3")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier(locked ? "Setup Check" : "Settings")
        }
        .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
        .buttonStyle(.plain)
    }
}

struct RunSettingsSheet: View {
    @Binding var settings: DetectionSettings
    let source: TimingSource
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                DetectionControls(settings: $settings)
                if source != .liveCamera {
                    Section {
                        LabeledContent("Timing Source", value: source.label)
                        LabeledContent("Time Scale", value: scaleText(settings.timeScale))
                    }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DetectionControls: View {
    @Binding var settings: DetectionSettings
    @State private var customSelected = false

    private var custom: Bool {
        customSelected || (settings.actuationPoint != 0.5 && settings.actuationPoint != 0.9)
    }

    // Round here so SwiftUI doesn't draw a tick for every percentage point.
    private var actuationPercent: Binding<Double> {
        Binding(
            get: { settings.actuationPoint * 100 },
            set: { settings.actuationPoint = $0.rounded() / 100 })
    }

    var body: some View {
        Section("Actuation Point") {
            Picker(
                "Actuation Point",
                selection: Binding(
                    get: { custom ? 2 : settings.actuationPoint == 0.5 ? 0 : 1 },
                    set: { choice in
                        customSelected = choice == 2
                        if choice != 2 { settings.actuationPoint = choice == 0 ? 0.5 : 0.9 }
                    }
                )
            ) {
                Text("Key · 50%").tag(0)
                Text("Button · 90%").tag(1)
                Text("Custom").tag(2)
            }.pickerStyle(.segmented)
            if custom {
                HStack {
                    Slider(value: actuationPercent, in: 1...100)
                        .accessibilityLabel("Actuation Point")
                        .accessibilityValue(settings.actuationPoint.formatted(.percent))
                        .accessibilityAdjustableAction { direction in
                            let step = direction == .increment ? 1.0 : -1.0
                            actuationPercent.wrappedValue = min(100, max(1, actuationPercent.wrappedValue + step))
                        }
                    // Keep the track still as the value changes from one to three digits.
                    Text(1.0, format: .percent).hidden()
                        .overlay(alignment: .trailing) { Text(settings.actuationPoint, format: .percent) }
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
            }
        }
        Section {
            sensitivity("Input", color: .mint, value: $settings.inputSensitivity)
            sensitivity("Response", color: .orange, value: $settings.responseSensitivity)
            Toggle("Reduce lighting flicker", isOn: $settings.flickerCompensation)
        } header: {
            Text("Sensitivity")
        } footer: {
            Text("For pulsing room lights, keep some still background outside both boxes. Screen bands may remain.")
        }
    }

    private func sensitivity(_ label: String, color: Color, value: Binding<Double>) -> some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(label).font(.subheadline).frame(width: 78, alignment: .leading)
            Slider(value: value, in: 0...1, step: 0.01).accessibilityLabel(label + " Sensitivity")
            Text(value.wrappedValue.formatted(.percent)).font(.caption.monospacedDigit()).frame(width: 41)
        }
    }
}

/// A formatted TextField can accept just the numeric prefix of a malformed entry.
/// Keep the draft visible for correction and preserve untouched values at full precision.
struct TimingInput {
    private static let format = FloatingPointFormatStyle<Double>.number.grouping(.never)
    private(set) var value: Double?
    var text: String {
        didSet {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.wholeMatch(of: Self.format)?.output
        }
    }

    init(_ value: Double?) {
        self.value = value
        text = value?.formatted(Self.format) ?? ""
    }

    var isValid: Bool {
        guard let value else { return false }
        return value.isFinite && value >= 0
    }
}

extension TimingSource {
    var label: String {
        switch self {
        case .photosResource: "Photos · timing unverified"
        case .file: "File"
        case .liveCamera: "Live camera"
        }
    }
}

func scaleText(_ scale: Double) -> String {
    scale.formatted(.number.precision(.fractionLength(0...3))) + "×"
}
