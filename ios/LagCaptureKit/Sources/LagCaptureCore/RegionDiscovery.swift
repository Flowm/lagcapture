/// A short, spatially reduced preview. Only placement uses these samples.
/// Event timing always comes from a new pass over the original frames.
public struct RegionDiscovery: Sendable {
    public static let duration = 8.0
    package static let firstCheck = 2.0
    package static let checkInterval = 0.5
    private let width, height, columns, rows: Int
    private var frames = [[UInt8]]()
    private var times = [Double]()

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        let scale = max(1, (max(width, height) + 159) / 160)
        columns = width / scale
        rows = height / scale
    }

    /// Movie readers can skip the plane lock between grid samples.
    package func needsSample(at time: Double) -> Bool {
        time.isFinite && time - (times.last ?? -.infinity) >= 1 / 65.0
            && time - (times.first ?? time) <= Self.duration
    }

    /// The caller owns and locks the encoded luma plane. Subsample in place
    /// so the capture queue never retains buffers from the camera pool.
    public mutating func sample(_ base: UnsafeRawPointer, stride: Int, time: Double, width: Int, height: Int) {
        guard width == self.width, height == self.height, columns >= 4, rows >= 4,
            stride >= width, needsSample(at: time)
        else { return }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let cols = columns
        let lines = rows
        let pixels = [UInt8](unsafeUninitializedCapacity: cols * lines) { out, count in
            for y in 0..<lines {
                let top = bytes + ((4 * y + 1) * height / (4 * lines)) * stride
                let bottom = bytes + ((4 * y + 3) * height / (4 * lines)) * stride
                for x in 0..<cols {
                    let a = (4 * x + 1) * width / (4 * cols)
                    let b = (4 * x + 3) * width / (4 * cols)
                    let sum = Int(top[a]) + Int(top[b]) + Int(bottom[a]) + Int(bottom[b])
                    out[y * cols + x] = UInt8(sum / 4)
                }
            }
            count = cols * lines
        }
        times.append(time)
        frames.append(pixels)
    }

    private struct Patch {
        let x, y, w, h: Int
        var area: Int { w * h }
        var center: Patch {
            let dx = w / 4
            let dy = h / 4
            return Patch(x: x + dx, y: y + dy, w: w - 2 * dx, h: h - 2 * dy)
        }
        func intersects(_ other: Patch, margin: Int = 0) -> Bool {
            x < other.x + other.w + margin && other.x < x + w + margin
                && y < other.y + other.h + margin && other.y < y + h + margin
        }
        func stable(comparedWith other: Patch) -> Bool {
            let width = max(0, min(x + w, other.x + other.w) - max(x, other.x))
            let height = max(0, min(y + h, other.y + other.h) - max(y, other.y))
            return width * height * 4 >= max(area, other.area) * 3
        }
    }

    private struct Flash {
        let box: Patch
        let strength: Int
        let edges: [Int]
        // Favor a coherent area over tiny fragments of a moving hand.
        static let fullWeightArea = 50
        var score: Int { strength * min(12, edges.count) * min(Self.fullWeightArea, box.area) }
    }

    /// Require two separate, sustained rises. This discards isolated motion,
    /// single-frame glitches and stationary bright objects.
    private func rises() throws -> [Int] {
        let count = rows * columns
        var best = [Int](repeating: 0, count: count)
        var second = best
        var last = [Int](repeating: -1, count: count)
        for t in 2..<(frames.count - 1) {
            try Task.checkCancellation()
            let a = frames[t - 2]
            let b = frames[t]
            let c = frames[t + 1]
            for i in 0..<count {
                let change = Int(min(b[i], c[i])) - Int(a[i])
                guard change >= 32 else { continue }
                if last[i] < 0 || times[t] - times[last[i]] > 0.3 {
                    // Score the initial rise, not the greatest displacement
                    // later in a sweep of the hand.
                    second[i] = max(second[i], min(best[i], change))
                    best[i] = max(best[i], change)
                    last[i] = t
                }
            }
        }
        return second
    }

    private func components(_ levels: [Int], threshold: Int) -> [Patch] {
        var on = levels.map { $0 >= threshold }
        // A cell straddling two steps of a filling bar may see only half
        // the change at once. Bridge straight seams inside a solid target.
        for i in columns..<(levels.count - columns) where levels[i] >= threshold / 2 {
            guard i % columns > 0, i % columns != columns - 1 else { continue }
            let neighbors = [i - columns - 1, i - columns + 1, i + columns - 1, i + columns + 1]
            guard neighbors.allSatisfy({ levels[$0] >= threshold }) else { continue }
            if (levels[i - columns] >= threshold && levels[i + columns] >= threshold)
                || (levels[i - 1] >= threshold && levels[i + 1] >= threshold)
            {
                on[i] = true
            }
        }
        var result = [Patch]()
        for seed in on.indices where on[seed] {
            var stack = [seed]
            on[seed] = false
            var left = columns
            var right = 0
            var top = rows
            var bottom = 0
            var count = 0
            while let i = stack.popLast() {
                let x = i % columns
                let y = i / columns
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                count += 1
                for n in [i - 1, i + 1, i - columns, i + columns]
                where on.indices.contains(n) && on[n] && abs(n % columns - x) <= 1 {
                    stack.append(n)
                    on[n] = false
                }
            }
            let box = Patch(x: left, y: top, w: right - left + 1, h: bottom - top + 1)
            if box.w >= 2, box.h >= 2, count >= 5, count * 2 >= box.area,
                box.area * 2 < levels.count
            {
                result.append(box)
            }
        }
        return result.sorted { $0.area > $1.area }
    }

    private func means(_ box: Patch) -> [Int] {
        frames.map { frame in
            var sum = 0
            for y in box.y..<(box.y + box.h) {
                for x in box.x..<(box.x + box.w) { sum += Int(frame[y * columns + x]) }
            }
            return sum / box.area
        }
    }

    private func flash(_ box: Patch) -> Flash? {
        let values = means(box)
        let low = values.min()!
        let high = values.max()!
        let span = high - low
        guard span >= 32 else { return nil }
        let mid = low + span / 2
        var edges = [Int]()
        var steps = [Int]()
        for t in 2..<(values.count - 2) {
            guard values[t - 1] < mid, values[t] >= mid, values[t + 1] >= mid, values[t + 2] >= mid,
                times[t] - times[0] >= 0.15,
                times[t] - (edges.last.map { times[$0] } ?? -.infinity) > 0.3
            else { continue }
            edges.append(t)
            steps.append(values[t + 1] - values[t - 2])
        }
        guard edges.count >= 2 else { return nil }
        let step = steps.sorted()[steps.count / 2]
        guard step >= 30 else { return nil }
        return Flash(box: box, strength: step, edges: edges)
    }

    // A temporal contrast map finds both brightening and darkening targets
    // without assuming a cycle length or which state is visible at startup.
    private func temporalContrast() throws -> [Int] {
        var sums = [Int](repeating: 0, count: rows * columns)
        var squares = sums
        for frame in frames {
            try Task.checkCancellation()
            for i in frame.indices {
                let value = Int(frame[i])
                sums[i] += value
                squares[i] += value * value
            }
        }
        let count = Double(frames.count)
        return sums.indices.map { i in
            let mean = Double(sums[i]) / count
            // Twice the standard deviation is the swing at equal duty.
            return Int(2 * max(0, Double(squares[i]) / count - mean * mean).squareRoot())
        }
    }

    private struct Bar {
        let box: Patch
        let midpoint: UInt8
        let contrast: UInt8
        let pulses: [Range<Int>]
        let abrupt: Bool

        // Prefer coverage of the whole bar. Squaring the mean contrast
        // penalizes expanding into a stationary border or a dim halo.
        var score: Int { box.area * Int(contrast) * Int(contrast) }

        // Only compare rises within the same lit interval. Releases are
        // close together even when the time between presses varies.
        func leads(_ other: Bar, times: [Double]) -> Bool {
            guard other.abrupt else { return false }
            var matches = 0
            var next = 0
            for input in pulses {
                while next < other.pulses.count && other.pulses[next].upperBound <= input.lowerBound { next += 1 }
                guard next < other.pulses.count else { break }
                let response = other.pulses[next]
                guard input.overlaps(response) else { continue }
                if response.lowerBound < input.lowerBound { return false }
                let delay = times[response.lowerBound] - times[input.lowerBound]
                if delay > 0, delay <= 0.5, abs(input.upperBound - response.upperBound) <= 2 {
                    matches += 1
                }
                next += 1
            }
            return matches >= 2 && matches * 2 >= max(pulses.count, other.pulses.count)
        }
    }

    private func bar(_ box: Patch) -> Bar? {
        let values = means(box)
        let sorted = values.sorted()
        // Trim short outliers before estimating the two light levels.
        let tail = sorted.count / 20
        let low = sorted[tail]
        let high = sorted[sorted.count - tail - 1]
        let span = high - low
        guard span >= 32 else { return nil }
        let mid = low + span / 2
        var pulses = [Range<Int>]()
        var start: Int?
        var dark = false
        for t in 0..<(values.count - 2) {
            if values[t] < mid, values[t + 1] < mid {
                if let onset = start {
                    pulses.append(onset..<t)
                    start = nil
                }
                if values[t] <= low + span / 3 { dark = true }
            } else if dark, values[t] >= mid, values[t + 1] >= mid, values[t + 2] >= mid {
                start = t
                dark = false
            }
        }
        if let start { pulses.append(start..<values.count) }
        guard pulses.count >= 2 else { return nil }
        // The screen changes in a step even when Input fills gradually.
        // A slow exposure sweep can move unrelated patches through their
        // midpoints in sequence without either one actually flashing.
        let abrupt = pulses.count { pulse in
            let t = pulse.lowerBound
            return (values[t + 1] - values[t - 1]) * 3 >= span
        }
        return Bar(box: box, midpoint: UInt8(mid), contrast: UInt8(span), pulses: pulses, abrupt: abrupt >= 2)
    }

    private func calibration(_ patches: [Patch], early: Bool) throws -> (regions: FrameRegions, score: Int)? {
        let bars = patches.prefix(20).compactMap(bar)
        var selected: (input: Bar, response: Bar)?
        for input in bars {
            try Task.checkCancellation()
            for response in bars {
                let a = input.box
                let b = response.box
                guard !a.intersects(b), min(a.w, b.w) * 2 >= max(a.w, b.w),
                    min(a.h, b.h) * 2 >= max(a.h, b.h),
                    input.leads(response, times: times)
                else { continue }
                if selected != nil {
                    if early { return nil }
                    continue
                }
                selected = (input, response)
            }
        }
        guard let (input, response) = selected else { return nil }
        if early {
            guard min(input.box.area, response.box.area) >= Flash.fullWeightArea,
                let edge = response.pulses.last?.lowerBound, times.last! - times[edge] >= 0.15
            else { return nil }
        }
        guard let center = bar(response.box.center), input.leads(center, times: times) else { return nil }
        let regions = FrameRegions(
            input: encoded(input.box, contrast: input.contrast, midpoint: input.midpoint),
            response: encoded(center.box, contrast: center.contrast, midpoint: center.midpoint))
        return (regions, min(input.score, response.score))
    }

    /// Score local motion that repeats before a screen transition and
    /// persists through it. Reflections that start with the flash score zero.
    private func motion(before screen: Flash, excludingLast: Bool = false) throws -> Patch? {
        var sums = [Double](repeating: 0, count: columns * rows)
        var squares = sums
        var events = 0
        for edge in screen.edges.dropLast(excludingLast ? 1 : 0) {
            try Task.checkCancellation()
            func at(_ offset: Double) -> [UInt8]? {
                times.lastIndex { $0 <= times[edge] + offset }.map { frames[$0] }
            }
            guard let before = at(-0.22), let quiet = at(-0.32),
                times.last! >= times[edge] + 0.07, let held = at(0.055), let later = at(0.07)
            else { continue }
            events += 1
            let moving = frames[edge - 1]
            let approach = [-0.04, -0.08, -0.12, -0.16].compactMap(at)
            for i in sums.indices {
                let rest = Int(before[i])
                let down = Int(held[i])
                let residual = abs(down - Int(moving[i])) + abs(down - Int(later[i]))
                let drift = abs(rest - Int(quiet[i])) + abs(rest - Int(frames[0][i]))
                // Prefer the last moving edge at contact over a hand entering
                // the frame early. Cap contrast so a bright finger can't win
                // solely by being brighter than a moving key.
                var early = 0
                for frame in approach { early += abs(Int(frame[i]) - rest) }
                let vote = Double(min(100, abs(down - rest)) - residual - drift) - Double(early) * 0.16
                sums[i] += vote
                squares[i] += vote * vote
            }
        }
        guard events >= 2 else { return nil }
        for i in sums.indices {
            let mean = sums[i] / Double(events)
            let deviation = max(0, squares[i] / Double(events) - mean * mean).squareRoot()
            sums[i] = max(0, mean - 0.35 * deviation)
        }
        var best = 25.0
        var result: Patch?
        // Thin moving keys can have a much stronger signal along one
        // edge than over a square containing stationary surroundings.
        for (w, h) in [(5, 5), (2, 10), (10, 2)] where w <= columns && h <= rows {
            for y in 0...(rows - h) {
                for x in 0...(columns - w) {
                    let box = Patch(x: x, y: y, w: w, h: h)
                    guard !box.intersects(screen.box, margin: 4) else { continue }
                    var sum = 0.0
                    for row in y..<(y + h) {
                        for col in x..<(x + w) { sum += sums[row * columns + col] }
                    }
                    let score = sum / Double(box.area)
                    if score > best {
                        best = score
                        result = box
                    }
                }
            }
        }
        return result
    }

    private func region(_ box: Patch, edges: [Int], early: Bool) -> FrameRegion? {
        var deltas = [Int]()
        for t in edges {
            guard let before = times.lastIndex(where: { $0 <= times[t] - 0.2 }) else { continue }
            var sum = 0
            for y in box.y..<(box.y + box.h) {
                for x in box.x..<(box.x + box.w) {
                    let i = y * columns + x
                    sum += abs(Int(frames[t + 2][i]) - Int(frames[before][i]))
                }
            }
            deltas.append(sum / box.area)
        }
        guard !deltas.isEmpty else { return nil }
        if early && (deltas.count != edges.count || deltas.contains(where: { $0 < 24 })) { return nil }
        let contrast = deltas.sorted()[deltas.count / 2]
        guard contrast >= 24 else { return nil }
        return encoded(box, contrast: UInt8(contrast))
    }

    private func encoded(_ box: Patch, contrast: UInt8, midpoint: UInt8? = nil) -> FrameRegion {
        let x = box.x * width / columns
        let y = box.y * height / rows
        return FrameRegion(
            x: x, y: y, width: (box.x + box.w) * width / columns - x,
            height: (box.y + box.h) * height / rows - y,
            detectedContrast: contrast, flashMidpoint: midpoint)
    }

    /// During a scan, accept only strong repeated evidence.
    public func discover(early: Bool = false) throws -> FrameRegions? {
        try Task.checkCancellation()
        guard frames.count >= 10 else { return nil }
        let contrast = try temporalContrast()
        let peak = contrast.max() ?? 0
        // Compare masks by their weaker bar. A single cutoff can merge
        // glare into a bar or leave only its brightest fragment.
        var best: (regions: FrameRegions, score: Int)?
        for percent in [75, 55, 30] {
            let patches = components(contrast, threshold: max(32, peak * percent / 100))
            if let pair = try calibration(patches, early: early), pair.score > (best?.score ?? 0) {
                best = pair
            }
        }
        if let best { return best.regions }

        // A physical key may darken or move without changing mean brightness.
        let levels = try rises()
        let threshold = max(32, (levels.max() ?? 0) * 55 / 100)
        let patches = components(levels, threshold: threshold)
        let flashes = patches.prefix(20).compactMap(flash)
        guard let screen = flashes.max(by: { $0.score < $1.score }) else { return nil }
        if early {
            guard screen.box.area >= Flash.fullWeightArea, screen.edges.count >= 3,
                let edge = screen.edges.last, times.last! - times[edge] >= 0.15
            else { return nil }
        }
        guard let button = try motion(before: screen) else { return nil }
        if early {
            guard let prior = try motion(before: screen, excludingLast: true),
                button.stable(comparedWith: prior)
            else { return nil }
        }
        guard let input = region(button, edges: screen.edges, early: early),
            let response = region(screen.box.center, edges: screen.edges, early: early)
        else { return nil }
        return FrameRegions(input: input, response: response)
    }
}
