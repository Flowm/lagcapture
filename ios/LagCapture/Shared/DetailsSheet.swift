import LagCaptureCore
import SwiftUI

struct DetailsSheet: View {
    private enum Field { case title, description, latency }

    @State private var details: RunDetails
    @State private var latency: TimingInput
    let focusTitleOnAppear: Bool
    let save: (RunDetails) async throws -> Void
    @FocusState private var focusedField: Field?
    @State private var problem: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    init(details: RunDetails, focusTitleOnAppear: Bool = true, save: @escaping (RunDetails) async throws -> Void) {
        _details = State(initialValue: details)
        _latency = State(initialValue: TimingInput(details.expectedLatency.map { $0 * 1000 }))
        self.focusTitleOnAppear = focusTitleOnAppear
        self.save = save
    }

    private var invalidLatency: Bool { !latency.text.isEmpty && !latency.isValid }

    var body: some View {
        NavigationStack {
            Form {
                fieldRow(.title) {
                    TextField("Title", text: $details.title)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .description }
                }
                fieldRow(.description) {
                    TextField("Description", text: $details.description, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($focusedField, equals: .description)
                        .accessibilityIdentifier("Description")
                }
                Section("Expected Latency") {
                    fieldRow(.latency) {
                        TextField("Optional", text: $latency.text)
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .latency)
                            .accessibilityLabel("Expected latency in milliseconds")
                            .accessibilityIdentifier("Optional")
                        Text("ms").foregroundStyle(.secondary)
                    }
                    if invalidLatency {
                        Text("Enter zero or a positive number of milliseconds, or leave this field empty.")
                            .foregroundStyle(.red)
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .onAppear { if focusTitleOnAppear { focusedField = .title } }
            .navigationTitle("Run details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        details.expectedLatency = latency.value.map { $0 / 1000 }
                        saving = true
                        Task {
                            do {
                                try await save(details)
                                dismiss()
                            } catch { problem = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(saving || invalidLatency)
                }
            }
        }
    }

    private func fieldRow(_ field: Field, @ViewBuilder content: () -> some View) -> some View {
        HStack(content: content)
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            .contentShape(Rectangle())
            .onTapGesture { focusedField = field }
            .listRowInsets(EdgeInsets())
    }
}
