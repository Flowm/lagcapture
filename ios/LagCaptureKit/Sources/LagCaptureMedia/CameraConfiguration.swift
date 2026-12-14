#if os(iOS)
    import AVFoundation
    import LagCaptureCore

    extension CameraCapture {
        private static var rear: AVCaptureDevice? {
            AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        }

        private static func match(_ requested: CaptureFormat, on device: AVCaptureDevice) -> AVCaptureDevice.Format? {
            let matches = device.formats.filter { format in
                let size = format.formatDescription.dimensions
                let rate = Double(requested.fps)
                return size.width == requested.width && size.height == requested.height
                    && format.videoSupportedFrameRateRanges.contains {
                        $0.minFrameRate <= rate && rate <= $0.maxFrameRate
                    }
            }
            // Prefer a camera format the preview and HEVC encoder can both consume directly.
            for type in CaptureFormat.lumaFormats {
                if let native = matches.first(where: { CMFormatDescriptionGetMediaSubType($0.formatDescription) == type }) {
                    return native
                }
            }
            return matches.first
        }

        @concurrent public static func formats() async -> [CaptureFormat] {
            guard let device = rear else { return [] }
            return CaptureFormat.supported { match($0, on: device) != nil }
        }

        func attachCamera() throws -> OSType {
            guard let device = Self.rear, let selected = Self.match(format, on: device) else {
                throw DiagnosticError.unavailable(
                    "The rear camera does not support \(format.height)p at \(format.fps) fps.")
            }
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw DiagnosticError.unavailable("Cannot attach the rear camera.")
            }
            session.addInput(input)
            session.sessionPreset = .inputPriority
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeFormat = selected
            let period = CMTime(value: 1, timescale: CMTimeScale(format.fps))
            device.activeVideoMinFrameDuration = period
            device.activeVideoMaxFrameDuration = period
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            return CMFormatDescriptionGetMediaSubType(selected.formatDescription)
        }

        private func withCamera<T: Sendable>(_ operation: @escaping @Sendable (AVCaptureDevice) throws -> T)
            async throws -> T
        {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard session.isRunning, let input = session.inputs.first as? AVCaptureDeviceInput else {
                        continuation.resume(
                            throwing: DiagnosticError.unavailable("Camera interrupted. Start a new run."))
                        return
                    }
                    do { continuation.resume(returning: try operation(input.device)) } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }

        public func lock() async throws -> CameraLock {
            // Let continuous metering settle. Never sleep on the capture queue.
            try await Task.sleep(for: .milliseconds(350))
            for _ in 0..<20 {
                let adjusting = try await withCamera {
                    $0.isAdjustingExposure || $0.isAdjustingFocus || $0.isAdjustingWhiteBalance
                }
                if !adjusting { break }
                try await Task.sleep(for: .milliseconds(75))
            }
            try Task.checkCancellation()
            try await withCamera { [format] device in
                guard device.isFocusModeSupported(.locked), device.isExposureModeSupported(.custom),
                    device.isWhiteBalanceModeSupported(.locked)
                else {
                    throw DiagnosticError.unavailable("This camera cannot lock exposure, focus and white balance.")
                }
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let active = device.activeFormat
                let metered = device.exposureDuration.seconds
                let duration = format.exposure(
                    metered: metered, minimum: active.minExposureDuration.seconds,
                    maximum: active.maxExposureDuration.seconds)
                guard duration >= active.minExposureDuration.seconds, duration > 0 else {
                    throw DiagnosticError.unavailable("This camera cannot expose within one frame.")
                }
                let iso = min(active.maxISO, max(active.minISO, device.iso * Float(metered / duration)))
                let time = CMTimeMaximum(
                    active.minExposureDuration, CMTime(seconds: duration, preferredTimescale: 1_000_000_000))
                guard time <= device.activeVideoMaxFrameDuration,
                    active.supportsExposureModeCustom(
                        lensAperture: AVCaptureDevice.currentLensAperture, duration: time, iso: iso)
                else { throw DiagnosticError.unavailable("The camera cannot lock this exposure at the selected rate.") }
                device.focusMode = .locked
                device.whiteBalanceMode = .locked
                device.setExposureModeCustom(duration: time, iso: iso, completionHandler: nil)
            }
            // Read actual quantized values once the device has applied the request.
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(60))
                if let lock = try await withCamera({ [format] device -> CameraLock? in
                    guard device.exposureMode == .custom, device.focusMode == .locked,
                        device.whiteBalanceMode == .locked,
                        !device.isAdjustingExposure, !device.isAdjustingFocus, !device.isAdjustingWhiteBalance,
                        device.exposureDuration.seconds <= 1 / Double(format.fps),
                        device.exposureDuration.seconds > 0
                    else { return nil }
                    let gains = device.deviceWhiteBalanceGains
                    return CameraLock(
                        exposureSeconds: device.exposureDuration.seconds, iso: device.iso,
                        lensPosition: device.lensPosition, lensAperture: device.lensAperture, redGain: gains.redGain,
                        greenGain: gains.greenGain, blueGain: gains.blueGain)
                }) {
                    return lock
                }
            }
            throw DiagnosticError.unavailable("The camera did not confirm the requested lock. Try again.")
        }
    }
#endif
