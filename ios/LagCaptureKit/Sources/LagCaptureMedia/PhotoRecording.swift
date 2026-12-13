#if os(iOS)
    import Photos

    public enum PhotoRecording {
        /// Copy the original video resource, including for edited slow-motion assets.
        /// The caller still needs to check the track's timing against a known recording.
        @discardableResult
        public static func copyOriginal(identifier: String, to url: URL) async throws -> Date? {
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard status == .authorized || status == .limited,
                let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
            else {
                throw DiagnosticError.unavailable(
                    "Allow access to the selected video in Photos settings and try again.")
            }
            guard let original = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video }) else {
                throw DiagnosticError.unavailable("Photos did not provide an original video resource.")
            }
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            do {
                try await PHAssetResourceManager.default().writeData(for: original, toFile: url, options: options)
                return asset.creationDate
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }
#endif
