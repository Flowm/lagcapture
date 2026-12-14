import LagCaptureCore
import LagCaptureMedia
import SwiftUI

/// The paused image and live camera layer both fill the same transformed plane.
struct RegionEditor<Content: View>: View {
    let size: CGSize
    let orientation: CGAffineTransform
    @Binding var regions: FrameRegions
    var fullScreen = false
    var fill = false
    @ViewBuilder let content: () -> Content

    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var translation = CGSize.zero
    @State private var selected = PlacedRegion.Role.input

    var body: some View {
        GeometryReader { proxy in
            let map = VideoGeometry(
                size: size, orientation: orientation, viewport: proxy.size,
                zoom: min(6, max(1, zoom * magnification)),
                pan: CGSize(width: pan.width + translation.width, height: pan.height + translation.height),
                fill: fill)
            ZStack(alignment: .topLeading) {
                Color.black
                content()
                    .frame(width: map.image.width, height: map.image.height)
                    .position(x: map.image.midX, y: map.image.midY)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture().updating($translation) { value, state, _ in
                            state = value.translation
                        }.onEnded { _ in
                            pan = CGSize(
                                width: map.image.midX - proxy.size.width / 2,
                                height: map.image.midY - proxy.size.height / 2)
                        }, including: zoom > 1 || fill ? .all : .none)
                forRole(.input, map: map)
                forRole(.response, map: map)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .coordinateSpace(name: "frame")
            .clipped()
            .simultaneousGesture(
                MagnifyGesture().updating($magnification) { value, state, _ in
                    state = value.magnification
                }.onEnded { value in
                    zoom = min(6, max(1, zoom * value.magnification))
                    if zoom == 1 { pan = .zero }
                }
            )
            .onTapGesture(count: 2) {
                zoom = 1
                pan = .zero
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 15))
        .onChange(of: regions) { old, next in
            if (old.input != next.input && next.input.detectedContrast != nil)
                || (old.response != next.response && next.response.detectedContrast != nil)
            {
                zoom = 1
                pan = .zero
            }
        }
        .onChange(of: fill) { _, _ in
            zoom = 1
            pan = .zero
        }
    }

    private func forRole(_ role: PlacedRegion.Role, map: VideoGeometry) -> some View {
        let input = role == .input
        return RegionHandle(
            name: input ? "Input" : "Response", color: input ? .mint : .orange,
            map: map, region: input ? regions.input : regions.response
        ) { changed in
            selected = role
            regions = FrameRegions(input: input ? changed : regions.input, response: input ? regions.response : changed)
        }
        .zIndex(selected == role ? 1 : 0)
    }
}

private struct RegionHandle: View {
    let name: String
    let color: Color
    let map: VideoGeometry
    let region: FrameRegion
    let update: (FrameRegion) -> Void
    @State private var start: CGRect?

    var body: some View {
        let rect = map.display(region)
        Rectangle()
            .fill(color.opacity(0.13))
            .overlay(Rectangle().strokeBorder(color, lineWidth: 2))
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                Text(name).font(.caption2.bold()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(color, in: Capsule())
                    .fixedSize().offset(y: rect.minY > 24 ? -21 : 2).allowsHitTesting(false)
            }
            .gesture(drag(resize: false))
            .accessibilityElement().accessibilityLabel("Move \(name)")
            .accessibilityValue("\(region.x),\(region.y),\(region.width),\(region.height)")
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(color).frame(width: 14, height: 14).overlay(Circle().stroke(.black.opacity(0.45)))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
                    .gesture(drag(resize: true))
                    .accessibilityElement().accessibilityLabel("Resize \(name)")
                    .offset(x: 18, y: 18)
            }
            .position(x: rect.midX, y: rect.midY)
    }

    private func drag(resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("frame"))
            .onChanged { value in
                let base = start ?? map.display(region)
                start = base
                var rect = base
                if resize {
                    rect.size.width = min(map.image.maxX - base.minX, max(22, base.width + value.translation.width))
                    rect.size.height = min(map.image.maxY - base.minY, max(22, base.height + value.translation.height))
                } else {
                    rect = base.offsetBy(dx: value.translation.width, dy: value.translation.height)
                }
                update(map.encoded(rect))
            }
            .onEnded { _ in start = nil }
    }
}

/// Keep the current boxes usable until a complete pair is available.
@Observable
final class RegionSearch {
    private(set) var started = Date.now
    private(set) var request: UUID?
    private(set) var previous: FrameRegions?
    private(set) var message: String?
    var searching: Bool { request != nil }

    func start() {
        started = .now
        request = UUID()
        message = nil
    }

    func cancel() { request = nil }

    func undo(_ regions: Binding<FrameRegions>) {
        if let previous { regions.wrappedValue = previous }
        clear()
    }

    func clear() {
        previous = nil
        message = nil
        cancel()
    }

    func run(_ regions: Binding<FrameRegions>, find: () async throws -> FrameRegions?) async -> Bool {
        guard let request else { return false }
        let original = regions.wrappedValue
        defer { if self.request == request { self.request = nil } }
        do {
            let found = try await find()
            guard !Task.isCancelled, self.request == request, original == regions.wrappedValue else { return false }
            guard let found else {
                message = "Couldn’t find both regions. Try several presses with a bright screen response, or place the boxes by hand."
                return false
            }
            if found != original { previous = original }
            regions.wrappedValue = found
            message = "Check both boxes and adjust if needed."
            return true
        } catch {
            if !Task.isCancelled && self.request == request { message = error.localizedDescription }
            return false
        }
    }
}
