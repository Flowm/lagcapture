#if os(iOS)
    import AVFoundation
    import Foundation
    import QuartzCore

    public struct CaptureMetrics: Sendable {
        public fileprivate(set) var frames = 0
        public fileprivate(set) var cameraDrops = 0
        public fileprivate(set) var writerStalls = 0
        public fileprivate(set) var maxCallbackMS = 0.0
        public fileprivate(set) var elapsed = 0.0
        public fileprivate(set) var peakThermal = ProcessInfo.processInfo.thermalState
        public fileprivate(set) var leftChange = 0.0
        public fileprivate(set) var rightChange = 0.0
    }

    /// A single diagnostic recording. All mutable AVFoundation state, including
    /// the delegate callbacks and teardown, is confined to the same serial queue.
    public final class CameraDiagnostic: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        private let queue = DispatchQueue(label: "LagCapture.camera", qos: .userInitiated)
        private let session = AVCaptureSession()
        private let output = AVCaptureVideoDataOutput()
        private var writer: AVAssetWriter?
        private var receiver: AVAssetWriterInput.SampleBufferReceiver?
        private var updates: AsyncThrowingStream<CaptureMetrics, Error>.Continuation?
        private var metrics = CaptureMetrics()
        private var firstTime: CMTime?
        private var lastUpdate = -1.0
        private var left = RegionProbe()
        private var right = RegionProbe()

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

        @MainActor public func previewLayer() -> AVCaptureVideoPreviewLayer {
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspect
            if let connection = layer.connection, connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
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

        public func record(to url: URL) -> AsyncThrowingStream<CaptureMetrics, Error> {
            AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                queue.async { [self] in
                    guard self.updates == nil, self.writer == nil else {
                        continuation.finish(
                            throwing: DiagnosticError.unavailable("Start a new camera test for each Recording."))
                        return
                    }
                    self.updates = continuation
                    continuation.onTermination = { [weak self] _ in self?.stop() }
                    do {
                        try self.startSession()
                        try self.prepareWriter(url)
                        self.updates?.yield(self.metrics)
                    } catch {
                        self.finish(error)
                    }
                }
            }
        }

        public func stop() {
            queue.async { self.finish() }
        }

        private func configure() throws {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                let format = device.formats.first(where: { format in
                    let size = format.formatDescription.dimensions
                    return size.width == 1920 && size.height == 1080
                        && format.videoSupportedFrameRateRanges.contains {
                            $0.minFrameRate <= 240 && $0.maxFrameRate >= 240
                        }
                })
            else {
                throw DiagnosticError.unavailable(
                    "This check requires an iPhone with a rear camera that supports 1080p at 240 fps.")
            }

            session.beginConfiguration()
            defer { session.commitConfiguration() }
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw DiagnosticError.unavailable("Cannot attach the rear camera.")
            }
            session.addInput(input)
            session.sessionPreset = .inputPriority
            try device.lockForConfiguration()
            device.activeFormat = format
            let period = CMTime(value: 1, timescale: 240)
            device.activeVideoMinFrameDuration = period
            device.activeVideoMaxFrameDuration = period
            device.unlockForConfiguration()

            guard session.canAddOutput(output) else {
                throw DiagnosticError.unavailable("Video output is unavailable.")
            }
            session.addOutput(output)
            let formats = [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            ]
            guard let pixelFormat = formats.first(where: output.availableVideoPixelFormatTypes.contains) else {
                throw DiagnosticError.unavailable("The camera cannot deliver 8-bit 420 YUV video.")
            }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard let connection = output.connection(with: .video) else {
                throw DiagnosticError.unavailable("The video output has no camera connection.")
            }
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            NotificationCenter.default.addObserver(
                self, selector: #selector(interrupted), name: AVCaptureSession.wasInterruptedNotification,
                object: session)
            NotificationCenter.default.addObserver(
                self, selector: #selector(interrupted), name: AVCaptureSession.runtimeErrorNotification, object: session
            )
        }

        private func prepareWriter(_ url: URL) throws {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
                AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: 240],
            ]
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            video.mediaTimeScale = 60_000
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
            guard let writer, let receiver, let updates else { return }
            let start = CACurrentMediaTime()
            let time = sampleBuffer.presentationTimeStamp
            if firstTime == nil {
                writer.startSession(atSourceTime: time)
                firstTime = time
            }
            do {
                guard let image = sampleBuffer.imageBuffer,
                    CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
                else {
                    throw DiagnosticError.unavailable("Cannot read the camera's brightness channel.")
                }
                do {
                    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
                    guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0),
                        CVPixelBufferGetWidthOfPlane(image, 0) == 1920, CVPixelBufferGetHeightOfPlane(image, 0) == 1080
                    else { throw DiagnosticError.unavailable("Expected a 1920 × 1080 brightness channel.") }
                    let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
                    let row = base.advanced(by: (540 - 64) * stride)
                    metrics.leftChange = left.change(at: row.advanced(by: 480 - 64), stride: stride)
                    metrics.rightChange = right.change(at: row.advanced(by: 1440 - 64), stride: stride)
                }
                // AVCapture supplies a ready, immutable sample. The read lock has been
                // released and appendImmediately runs on this same delegate queue.
                nonisolated(unsafe) let immutableSample = sampleBuffer
                let ready = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(unsafeBuffer: immutableSample)
                if try !receiver.appendImmediately(ready) { metrics.writerStalls += 1 }
                metrics.frames += 1
                metrics.elapsed = (time - (firstTime ?? time)).seconds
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

        @objc private func interrupted() {
            queue.async {
                self.finish(interrupted: true)
            }
        }

        private func finish(_ error: Error? = nil, interrupted: Bool = false) {
            let updates = self.updates
            self.updates = nil
            NotificationCenter.default.removeObserver(self)
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            guard let updates else { return }
            guard let writer, firstTime != nil, error == nil else {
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
