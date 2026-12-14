import Charts
import LagCaptureCore
import SwiftUI
import UniformTypeIdentifiers

private struct CSVDocument: Transferable {
    let runs: [TestRun]
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in
            Data(RunExport.csv(file.runs).utf8)
        }.suggestedFileName("LagCapture.csv")
    }
}

private struct OriginalMovie: Transferable {
    let entry: LibraryEntry

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .movie) { movie in
            SentTransferredFile(movie.entry.movie)
        }.suggestedFileName { "LagCapture-\($0.entry.id).mov" }
    }
}

struct ExportButton: View {
    let entries: [LibraryEntry]

    var body: some View {
        Menu {
            ShareLink(item: CSVDocument(runs: entries.map(\.run)), preview: SharePreview("LagCapture.csv")) {
                Label("Export CSV", systemImage: "tablecells")
            }
            ShareLink(items: entries.map(OriginalMovie.init), preview: { SharePreview($0.entry.run.displayTitle) }) {
                Label(entries.count == 1 ? "Share original video" : "Share original videos", systemImage: "film")
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }.accessibilityLabel("Export")
    }
}

struct CompareView: View {
    let entries: [LibraryEntry]
    private var runs: [TestRun] { entries.map(\.run) }
    private let colors: [Color] = [.lagoon, .orange, .indigo, .pink, .blue, .brown]

    var body: some View {
        let series = RunComparison.ordered(runs)
        List {
            if Set(runs.map { $0.analysis.algorithmVersion }).count > 1 {
                Text("These runs use different timing rules. Reprocess older runs before comparing small differences.")
                    .foregroundStyle(.orange)
            }
            Section("Selected runs") {
                ForEach(series.indices, id: \.self) { i in
                    HStack {
                        Text("\(i+1)").font(.headline).foregroundStyle(.white)
                            .frame(width: 26, height: 26).background(colors[i], in: Circle())
                        let run = series[i].run
                        VStack(alignment: .leading) {
                            Text(run.displayTitle)
                            if run.details.isDemo == true {
                                Text("Synthetic calibration").font(.caption).foregroundStyle(.secondary)
                            }
                            if !run.hasTitle {
                                Text(run.createdAt.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if i == 0 { Text("Baseline").font(.caption).foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("Comparison run \(i+1)")
                }
            }
            if let minimum = series.compactMap({ $0.sorted.first }).min(),
                let maximum = series.compactMap({ $0.sorted.last }).max()
            {
                // Keep a visible step and median even for identical calibration runs.
                let padding = max(1, (maximum - minimum) * 1000 * 0.05)
                let domain = max(0, minimum * 1000 - padding)...(maximum * 1000 + padding)
                Section("Individual measurements") {
                    Chart {
                        ForEach(series.indices, id: \.self) { i in
                            let samples = series[i].sorted
                            ForEach(samples.indices, id: \.self) { j in
                                PointMark(x: .value("Latency", samples[j] * 1000), y: .value("Run", "Run \(i+1)"))
                                    .foregroundStyle(colors[i].opacity(0.65))
                            }
                        }
                    }
                    .chartXScale(domain: domain).frame(height: CGFloat(series.count) * 36 + 32)
                    .chartXAxisLabel("Latency (ms)")
                }
                Section("Cumulative distribution") {
                    distribution(series, domain: domain)
                }
                Section {
                    Chart {
                        ForEach(series.indices, id: \.self) { i in
                            let item = series[i]
                            if let stats = item.stats, let q1 = item.quantile(0.25), let q3 = item.quantile(0.75) {
                                let key = "Run \(i+1)"
                                RuleMark(
                                    xStart: .value("Min", stats.minimum * 1000),
                                    xEnd: .value("Max", stats.maximum * 1000),
                                    y: .value("Run", key)
                                ).foregroundStyle(colors[i])
                                BarMark(
                                    xStart: .value("Q1", q1 * 1000), xEnd: .value("Q3", q3 * 1000),
                                    y: .value("Run", key), height: .fixed(22)
                                ).foregroundStyle(colors[i].opacity(0.55))
                                PointMark(x: .value("Median", stats.median * 1000), y: .value("Run", key))
                                    .symbol { Rectangle().fill(colors[i]).frame(width: 3, height: 28) }
                            }
                        }
                    }.chartXScale(domain: domain).frame(height: CGFloat(series.count) * 50 + 36).chartXAxisLabel(
                        "Latency (ms)")
                } header: {
                    Text("Latency spread")
                } footer: {
                    Text(
                        "Boxes span the middle 50%. The vertical line is the median. Whiskers extend to the minimum and maximum."
                    )
                }
            }
            Section("Statistics") {
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 10) {
                        GridRow {
                            Text("Metric").gridColumnAlignment(.leading)
                            ForEach(series.indices, id: \.self) { i in Text("Run \(i+1)").foregroundStyle(colors[i]) }
                        }.fontWeight(.semibold)
                        GridRow {
                            Text("Included")
                            ForEach(series.indices, id: \.self) { i in Text("\(series[i].sorted.count)") }
                        }
                        stat("Median", series) { $0.stats?.median }
                        stat("Δ vs Run 1", series) { $0.medianDifference }
                        stat("P95", series) { $0.stats?.p95 }
                        stat("Minimum", series) { $0.stats?.minimum }
                        stat("Maximum", series) { $0.stats?.maximum }
                        stat("Mean", series) { $0.stats?.mean }
                        stat("Jitter", series) { $0.stats?.jitter }
                    }.font(.subheadline.monospacedDigit()).padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ExportButton(entries: entries) } }
    }

    private struct Step {
        let run: Int
        let ms, fraction: Double
    }

    private func distribution(_ series: [RunComparison], domain: ClosedRange<Double>) -> some View {
        var points: [Step] = []
        for (i, item) in series.enumerated() where !item.sorted.isEmpty {
            points.append(Step(run: i, ms: domain.lowerBound, fraction: 0))
            for (j, latency) in item.sorted.enumerated() {
                let fraction = Double(j + 1) / Double(item.sorted.count)
                points.append(Step(run: i, ms: latency * 1000, fraction: fraction))
            }
            points.append(Step(run: i, ms: domain.upperBound, fraction: 1))
        }
        return Chart(points.indices, id: \.self) { i in
            let point = points[i]
            LineMark(
                x: .value("Latency", point.ms), y: .value("Share", point.fraction),
                series: .value("Run", point.run)
            ).foregroundStyle(colors[point.run]).interpolationMethod(.stepEnd)
        }
        .chartXScale(domain: domain)
        .chartYAxis {
            AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) {
                AxisGridLine()
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent.percent)
            }
        }
        .chartYScale(domain: 0.0...1.0).chartXAxisLabel("Latency (ms)").frame(height: 220)
    }

    private func stat(_ label: String, _ series: [RunComparison], _ value: @escaping (RunComparison) -> Double?)
        -> some View
    {
        GridRow {
            Text(label)
            ForEach(series.indices, id: \.self) { i in Text(value(series[i]).map(milliseconds) ?? "—") }
        }
    }
}
