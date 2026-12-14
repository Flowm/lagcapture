import LagCaptureCore
import SwiftUI

enum FrameEdit: Equatable {
    case move(Int, Correction.Kind, Int)
    case accept(Int)
    case moveUnpaired(Int)

    var title: String {
        switch self {
        case .move(let number, let kind, let old):
            "Press \(number) · Move \(kind == .input ? "Input" : "Response") from frame \(old)"
        case .accept(let number): "Press \(number) · Choose the Input frame"
        case .moveUnpaired(let old): "Move Response from frame \(old)"
        }
    }

    func changes(at frame: Int) -> [Correction] {
        switch self {
        case .move(let number, let kind, let old):
            frame == old ? [] : [.move(press: number, event: kind, frame: frame)]
        case .accept(let number): [.accept(press: number, inputFrame: frame)]
        case .moveUnpaired(let old): frame == old ? [] : [.moveResponse(from: old, to: frame)]
        }
    }
}

extension ReviewTrace {
    func start(of press: Press) -> Int {
        press.input?.frame ?? frame(atMeasurementTime: press.travel.lowerBound)
    }
}

struct CorrectionPanel: View {
    let run: TestRun
    let trace: ReviewTrace
    @Binding var selected: Int
    let seek: (Int) -> Void
    let begin: (FrameEdit, Int) -> Void
    let apply: ([Correction]) -> Void

    private var presses: [Press] { run.analysis.presses }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if presses.indices.contains(selected) {
                let press = presses[selected]
                let number = selected + 1
                HStack {
                    Menu {
                        ForEach(presses.indices, id: \.self) { i in
                            Button("Press \(i+1) · \(presses[i].displayOutcome)") {
                                selected = i
                                seek(trace.start(of: presses[i]))
                            }
                        }
                    } label: {
                        Label("Press \(number) of \(presses.count)", systemImage: "chevron.up.chevron.down")
                    }
                    Spacer()
                    Text(press.displayOutcome).font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing)
                }
                Divider()
                if case .rejected = press.outcome {
                    if let crossing = trace.suggestedInput(for: press) {
                        Button("Accept at estimated frame \(crossing.frame)") {
                            apply([.accept(press: number, inputFrame: nil)])
                        }
                    } else {
                        Text("No usable Hold. Choose the frame where the button actuated.").font(.subheadline)
                    }
                    Button("Choose Input frame") { begin(.accept(number), trace.start(of: press)) }
                } else if let input = press.input {
                    eventRow("Input", input, .input)
                    if let response = press.response {
                        eventRow("Response", response, .response)
                    } else {
                        Text("Scrub to the first visible change, then tap Add Response.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if run.responses.contains(where: { $0.frame != press.response?.frame }) {
                        Menu("Pair a different Response") {
                            ForEach(run.responses, id: \.frame) { event in
                                if event.frame != press.response?.frame {
                                    let owner = presses.firstIndex { $0.response?.frame == event.frame }
                                    let source = owner.map { "Press \($0 + 1)" } ?? "Unpaired"
                                    Button("Frame \(event.frame) · \(source)") {
                                        apply([.pair(inputFrame: input.frame, responseFrame: event.frame)])
                                    }
                                }
                            }
                        }
                    }
                    if case .measurement = press.outcome {
                        Button(
                            press.excluded ? "Include Measurement" : "Exclude Measurement",
                            systemImage: press.excluded ? "plus.circle" : "minus.circle"
                        ) {
                            apply([press.excluded ? .include(press: number) : .exclude(press: number)])
                        }
                        Text(
                            press.excluded
                                ? "Excluded from statistics. Both events are saved."
                                : "Excluding a measurement keeps its events and removes it from statistics."
                        )
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Scrub to the press and tap Add Input. Then find the screen change and tap Add Response.").font(
                    .subheadline)
            }
            ForEach(run.unpairedResponses ?? [], id: \.frame) { event in
                Menu("Unpaired Response · frame \(event.frame)") {
                    Button("Show frame") { seek(event.frame) }
                    Button("Move Response") { begin(.moveUnpaired(event.frame), event.frame) }
                    Button("Delete Response", role: .destructive) { apply([.removeResponse(frame: event.frame)]) }
                }
            }
        }
        .buttonStyle(.borderless)
        .padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func eventRow(_ label: String, _ event: Event, _ kind: Correction.Kind) -> some View {
        HStack(spacing: 12) {
            Button {
                seek(event.frame)
            } label: {
                HStack {
                    Circle().fill(kind == .input ? Color.mint : .orange).frame(width: 9, height: 9)
                    VStack(alignment: .leading) {
                        Text(label).font(.subheadline.bold()).foregroundStyle(.primary)
                        Text("Show frame \(event.frame)").font(.caption.monospacedDigit())
                    }
                }
            }
            Spacer()
            Button("Move") {
                begin(.move(selected + 1, kind, event.frame), event.frame)
            }.buttonStyle(.bordered).accessibilityLabel("Move \(label)")
            Menu {
                Button("Delete \(label)", role: .destructive) {
                    apply([.delete(press: selected + 1, event: kind)])
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 36, height: 44)
            }.accessibilityLabel("More \(label) options")
        }
    }
}
