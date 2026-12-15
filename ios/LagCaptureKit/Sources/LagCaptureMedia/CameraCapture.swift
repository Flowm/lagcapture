import AVFoundation
import Foundation
import LagCaptureCore

extension CaptureFormat {
    static let lumaFormats = [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    ]

    static func outputPixelFormat(native: OSType, available: [OSType]) -> OSType? {
        if lumaFormats.contains(native), available.contains(native) { return native }
        return lumaFormats.first(where: available.contains)
    }

    var liveVideoSettings: [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: fps,
                // Avoid keeping frames for out-of-order encoding during real-time capture.
                AVVideoAllowFrameReorderingKey: false,
            ],
        ]
    }
}

public struct CaptureMetrics: Sendable {
    public fileprivate(set) var frames = 0
    public fileprivate(set) var cameraDrops = 0
    public fileprivate(set) var previewDrops = 0
    public fileprivate(set) var writerStalls = 0
    public fileprivate(set) var maxCallbackMS = 0.0
    public fileprivate(set) var elapsed = 0.0
    public fileprivate(set) var peakThermal = ProcessInfo.processInfo.thermalState
    public fileprivate(set) var leftChange = 0.0
    public fileprivate(set) var rightChange = 0.0

    /// A rejected frame still arrived from the camera and advanced its clock.
    mutating func received(elapsed: Double, appended: Bool, previewActive: Bool) {
        frames += 1
        self.elapsed = elapsed
        if !appended {
            writerStalls += 1
            if previewActive { previewDrops += 1 }
        }
    }
}

#if os(iOS)
    import QuartzCore

    /// One preview session can span several takes. All mutable AVFoundation state, including
    /// the delegate callbacks and teardown, is confined to the same serial queue.
    public final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        let queue = DispatchQueue(label: "LagCapture.camera", qos: .userInitiated)
        let session = AVCaptureSession()
        private let output = AVCaptureVideoDataOutput()
        private var writer: AVAssetWriter?
        private var receiver: AVAssetWriterInput.SampleBufferReceiver?
        private var updates: AsyncThrowingStream<CaptureMetrics, Error>.Continuation?
        private var metrics = CaptureMetrics()
        private var firstTime: CMTime?
        private var lastUpdate = -1.0
        private var left = RegionProbe()
        private var right = RegionProbe()

        let format: CaptureFormat
        private var feed: LiveFeed?
        private var white: UInt8 = 235
        private var discovery: (id: UUID, scan: RegionDiscovery)?

        /// Sample the preview only. Never open a writer or retain camera buffers.
        @concurrent public func discoverRegions() async throws -> FrameRegions? {
            try Task.checkCancellation()
            let id = UUID()
            queue.async { [self] in
                guard updates == nil, session.isRunning else { return }
                discovery = (id, RegionDiscovery(width: format.width, height: format.height))
            }
            defer {
                queue.async { [self] in
                    if discovery?.id == id { discovery = nil }
                }
            }
            let start = ContinuousClock.now
            var check = RegionDiscovery.firstCheck
            while true {
                try await Task.sleep(until: start + .seconds(check), clock: .continuous)
                // Snapshot the reduced grid by value. Score it off the capture queue
                // while the camera continues sampling the next press.
                let snapshot: RegionDiscovery? = await withCheckedContinuation { continuation in
                    queue.async { [self] in
                        continuation.resume(returning: discovery?.id == id ? discovery?.scan : nil)
                    }
                }
                guard let snapshot else { return nil }
                let early = check < RegionDiscovery.duration
                if let pair = try snapshot.discover(early: early) {
                    // Interruptions can invalidate a scan while its snapshot is scored.
                    try Task.checkCancellation()
                    return await withCheckedContinuation { continuation in
                        queue.async { [self] in
                            let active = discovery?.id == id && session.isRunning && !session.isInterrupted
                            continuation.resume(returning: active ? pair : nil)
                        }
                    }
                }
                if !early { return nil }
                check = min(check + RegionDiscovery.checkInterval, RegionDiscovery.duration)
            }
        }

        public init(format: CaptureFormat = .diagnostic) {
            self.format = format
            super.init()
        }

        public func monitor(_ next: LiveFeed) {
            queue.async { [self] in
                feed?.finish()
                guard session.isRunning else {
                    next.finish()
                    return
                }
                feed = next
            }
        }

        public func shutdown() async {
            await withCheckedContinuation { continuation in
                queue.async {
                    self.finish()
                    continuation.resume()
                }
            }
        }

        public static var hasCamera: Bool {
            AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
        }

        public static func requestAccess() async -> Bool {
            await AVCaptureDevice.requestAccess(for: .video)
        }

        public func startPreview() async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    do {
                        try self.startSession()
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }

        @MainActor public func previewLayer(rotation: CameraRotation) -> AVCaptureVideoPreviewLayer {
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspect
            let angle = CGFloat(rotation.rawValue)
            if let connection = layer.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            return layer
        }

        private func startSession() throws {
            if session.inputs.isEmpty {
                try configure()
            } else if !session.isRunning {
                throw DiagnosticError.unavailable("Camera interrupted. Return to Runs and start again.")
            }
            if !session.isRunning { session.startRunning() }
            guard session.isRunning else { throw DiagnosticError.unavailable("The camera could not start.") }
        }

        public func record(to url: URL, rotation: CameraRotation = .landscapeRight) -> AsyncThrowingStream<
            CaptureMetrics, Error
        > {
            AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                queue.async { [self] in
                    guard self.updates == nil, self.writer == nil else {
                        continuation.finish(
                            throwing: DiagnosticError.unavailable("Start a new camera test for each Recording."))
                        return
                    }
                    discovery = nil
                    self.updates = continuation
                    continuation.onTermination = { [weak self] reason in
                        if case .cancelled = reason { self?.stop() }
                    }
                    do {
                        try self.startSession()
                        try self.prepareWriter(url, rotation: rotation)
                        self.updates?.yield(self.metrics)
                    } catch {
                        self.finish(error)
                    }
                }
            }
        }

        /// Abandon only this writer. Keep the session running so exposure, focus
        /// and white balance stay locked for the next take.
        public func discardTake() {
            queue.async { [self] in
                guard let updates else { return }
                self.updates = nil
                feed?.finish()
                feed = nil
                writer?.cancelWriting()
                receiver = nil
                writer = nil
                firstTime = nil
                lastUpdate = -1
                metrics = CaptureMetrics()
                updates.finish()
            }
        }

        public func stop() {
            queue.async { self.finish() }
        }

        private func configure() throws {
            // Capture is video-only. Leave the app audio session to the rhythm guide.
            session.automaticallyConfiguresApplicationAudioSession = false
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            let native = try attachCamera()

            guard session.canAddOutput(output) else {
                throw DiagnosticError.unavailable("Video output is unavailable.")
            }
            session.addOutput(output)
            guard
                let pixelFormat = CaptureFormat.outputPixelFormat(
                    native: native, available: output.availableVideoPixelFormatTypes)
            else {
                throw DiagnosticError.unavailable("The camera cannot deliver 8-bit 420 YUV video.")
            }
            white = pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 255 : 235
            output.automaticallyConfiguresOutputBufferDimensions = false
            output.deliversPreviewSizedOutputBuffers = false
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            // A 240 fps callback has only 4.17 ms. Let AVFoundation deliver
            // briefly delayed samples with their original timestamps. The
            // bounded preview stream can shed work independently of recording.
            output.alwaysDiscardsLateVideoFrames = false
            output.setSampleBufferDelegate(self, queue: queue)
            guard let connection = output.connection(with: .video) else {
                throw DiagnosticError.unavailable("The video output has no camera connection.")
            }
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
            NotificationCenter.default.addObserver(
                self, selector: #selector(interrupted), name: AVCaptureSession.wasInterruptedNotification,
                object: session)
            NotificationCenter.default.addObserver(
                self, selector: #selector(interrupted), name: AVCaptureSession.runtimeErrorNotification, object: session
            )
        }

        private func prepareWriter(_ url: URL, rotation: CameraRotation) throws {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            let settings = format.liveVideoSettings
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            video.mediaTimeScale = 60_000
            video.transform = rotation.transform(for: format)
            guard writer.canApply(outputSettings: settings, forMediaType: .video), writer.canAdd(video) else {
                throw DiagnosticError.unavailable("Cannot encode this format as HEVC.")
            }
            self.writer = writer
            receiver = writer.inputReceiver(for: video)
            try writer.start()
        }

        public func captureOutput(
            _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
        ) {
            if updates != nil { metrics.cameraDrops += 1 }
        }

        public func captureOutput(
            _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
        ) {
            guard feed != nil || updates != nil || discovery != nil else { return }
            let start = CACurrentMediaTime()
            let time = sampleBuffer.presentationTimeStamp
            do {
                guard let writer, let receiver, let updates else {
                    try? sample(sampleBuffer, time: time.seconds)
                    return
                }
                if firstTime == nil {
                    writer.startSession(atSourceTime: time)
                    firstTime = time
                }
                // Append the original, immutable sample before locking any pixels for
                // preview. Never wait for the encoder or queue a camera buffer for retry.
                nonisolated(unsafe) let immutableSample = sampleBuffer
                let ready = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(unsafeBuffer: immutableSample)
                let appended = try receiver.appendImmediately(ready)
                metrics.received(
                    elapsed: (time - (firstTime ?? time)).seconds, appended: appended, previewActive: feed != nil)
                if appended && (feed != nil || format == .diagnostic) {
                    do {
                        try sample(sampleBuffer, time: time.seconds)
                    } catch {
                        guard feed != nil else { throw error }
                        metrics.previewDrops += 1
                    }
                }
                metrics.maxCallbackMS = max(metrics.maxCallbackMS, (CACurrentMediaTime() - start) * 1000)
                if metrics.elapsed - lastUpdate >= 0.5 {
                    lastUpdate = metrics.elapsed
                    let thermal = ProcessInfo.processInfo.thermalState
                    if thermal.rawValue > metrics.peakThermal.rawValue { metrics.peakThermal = thermal }
                    updates.yield(metrics)
                }
            } catch {
                queue.async { self.finish(error) }
            }
        }

        private func sample(_ buffer: CMSampleBuffer, time: Double) throws {
            guard let image = buffer.imageBuffer, CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
            else {
                throw DiagnosticError.unavailable("Cannot read the camera's brightness channel.")
            }
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0),
                CVPixelBufferGetWidthOfPlane(image, 0) == format.width,
                CVPixelBufferGetHeightOfPlane(image, 0) == format.height
            else { throw DiagnosticError.unavailable("Camera dimensions changed during capture.") }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            discovery?.scan.sample(base, stride: stride, time: time, width: format.width, height: format.height)
            if let feed {
                let regions = feed.regions
                guard regions.input.fits(width: format.width, height: format.height),
                    regions.response.fits(width: format.width, height: format.height)
                else { throw DiagnosticError.unavailable("Both regions must fit in the video frame.") }
                let recording = updates != nil
                let dropped = feed.send(
                    .init(
                        time: time, input: regions.input.samples(base: base, stride: stride),
                        response: regions.response.samples(base: base, stride: stride), recording: recording,
                        white: white,
                        background: feed.needsBackground
                            ? regions.backgroundSamples(
                                base: base, stride: stride, width: format.width, height: format.height) : []))
                if dropped && recording { metrics.previewDrops += 1 }
            } else if format == .diagnostic {
                let row = base.advanced(by: (540 - 64) * stride)
                metrics.leftChange = left.change(at: row.advanced(by: 480 - 64), stride: stride)
                metrics.rightChange = right.change(at: row.advanced(by: 1440 - 64), stride: stride)
            }
        }

        @objc private func interrupted() {
            queue.async {
                self.finish(interrupted: true)
            }
        }

        private func finish(_ error: Error? = nil, interrupted: Bool = false) {
            let updates = self.updates
            self.updates = nil
            feed?.finish()
            feed = nil
            discovery = nil
            NotificationCenter.default.removeObserver(self)
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            guard let updates else { return }
            guard let writer, metrics.frames > metrics.writerStalls, error == nil else {
                writer?.cancelWriting()
                updates.finish(throwing: error ?? DiagnosticError.unavailable("No frames were recorded."))
                return
            }
            receiver?.finish()
            updates.yield(metrics)
            writer.finishWriting {
                self.queue.async {
                    if self.writer?.status == .completed {
                        if interrupted {
                            updates.finish(
                                throwing: DiagnosticError.unavailable(
                                    "Camera interrupted. The partial Recording is in Files."))
                        } else {
                            updates.finish()
                        }
                    } else {
                        updates.finish(
                            throwing: self.writer?.error ?? DiagnosticError.unavailable("Could not save the Recording.")
                        )
                    }
                }
            }
        }
    }
#endif
