import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import UIKit

/// Pure aspect-ratio and center-crop geometry for iOS 26+ `MPMediaItemAnimatedArtwork`.
/// Apple requires 1:1 (`MPNowPlayingInfoProperty1x1AnimatedArtwork`) and 3:4
/// (`MPNowPlayingInfoProperty3x4AnimatedArtwork`) videos and preview images to strictly match.
enum LockScreenAnimatedArtworkGeometry {
    enum Slot: String, Sendable, Equatable {
        case square1x1 = "1x1"
        case tall3x4 = "3x4"

        var targetAspectRatio: CGFloat {
            switch self {
            case .square1x1: 1.0
            case .tall3x4: 0.75
            }
        }

        var aspectTolerance: CGFloat {
            switch self {
            case .square1x1: 0.08
            case .tall3x4: 0.06
            }
        }
    }

    static func displaySize(naturalSize: CGSize, preferredTransform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    static func matchesAspectRatio(_ size: CGSize, slot: Slot) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        let aspect = size.width / size.height
        return abs(aspect - slot.targetAspectRatio) <= slot.aspectTolerance
    }

    /// Computes an even-pixel centered crop rectangle matching `slot.targetAspectRatio`.
    static func targetCropRect(displaySize: CGSize, slot: Slot) -> CGRect {
        guard displaySize.width >= 2, displaySize.height >= 2 else { return .zero }
        let target = slot.targetAspectRatio
        let current = displaySize.width / displaySize.height
        let rawWidth: CGFloat
        let rawHeight: CGFloat
        if current > target {
            rawHeight = displaySize.height
            rawWidth = rawHeight * target
        } else {
            rawWidth = displaySize.width
            rawHeight = rawWidth / target
        }
        let width = CGFloat(max(2, Int(rawWidth.rounded(.down)) & ~1))
        let height = CGFloat(max(2, Int(rawHeight.rounded(.down)) & ~1))
        let x = ((displaySize.width - width) * 0.5).rounded(.down)
        let y = ((displaySize.height - height) * 0.5).rounded(.down)
        return CGRect(x: max(0, x), y: max(0, y), width: width, height: height)
    }
}

/// Converts and caches Apple Music editorial animated covers (`1:1` and `3:4`) into local muted `.mp4`
/// files plus matching first-frame preview images suitable for iOS 26+ `MPMediaItemAnimatedArtwork`.
/// Operates independently from `ArtworkMediaDownload`'s single-slot in-app HLS downloader so neither cancels the other.
actor LockScreenAnimatedArtworkStore {
    static let shared = LockScreenAnimatedArtworkStore()
    static let maximumBytes: Int64 = 60 * 1024 * 1024
    static let maxClipDurationSeconds: Double = 30.0

    nonisolated let rootDirectory: URL
    private var inFlight: [String: Task<LockScreenAnimatedArtworkItem?, Never>] = [:]

    init(rootDirectory: URL? = nil) {
        let base = rootDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AnimatedArtwork/LockScreenMP4", isDirectory: true)
        self.rootDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
    }

    nonisolated static func cacheKey(for url: URL, slot: LockScreenAnimatedArtworkGeometry.Slot) -> String {
        let digest = SHA256.hash(data: Data("\(slot.rawValue)|\(url.absoluteString)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated func byteCount() -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: Array(keys)
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    nonisolated func clearDiskCache() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? fm.removeItem(at: item)
        }
    }

    func prepareSet(
        assets: [ArtworkAsset],
        allowCellular: Bool,
        cachedSourceLookup: @MainActor @Sendable (URL) -> URL?
    ) async -> LockScreenAnimatedArtworkSet? {
        guard !Task.isCancelled else { return nil }
        let squareAsset = assets.first(where: { $0.kind == .squareVideo })
        let tallAsset = assets.first(where: { $0.kind == .portraitVideo })
        guard squareAsset != nil || tallAsset != nil else { return nil }

        var squareItem: LockScreenAnimatedArtworkItem?
        var tallItem: LockScreenAnimatedArtworkItem?

        if let squareAsset {
            let localCached = await cachedSourceLookup(squareAsset.url)
            squareItem = await prepareVariant(
                remoteURL: squareAsset.url,
                cachedLocalSource: localCached,
                slot: .square1x1,
                allowCellular: allowCellular
            )
        }
        guard !Task.isCancelled else { return nil }

        if let tallAsset {
            let localCached = await cachedSourceLookup(tallAsset.url)
            tallItem = await prepareVariant(
                remoteURL: tallAsset.url,
                cachedLocalSource: localCached,
                slot: .tall3x4,
                allowCellular: allowCellular
            )
        }
        guard !Task.isCancelled else { return nil }

        let set = LockScreenAnimatedArtworkSet(square: squareItem, tall: tallItem)
        return set.isEmpty ? nil : set
    }

    private func prepareVariant(
        remoteURL: URL,
        cachedLocalSource: URL?,
        slot: LockScreenAnimatedArtworkGeometry.Slot,
        allowCellular: Bool
    ) async -> LockScreenAnimatedArtworkItem? {
        guard remoteURL.isFileURL || remoteURL.scheme?.lowercased() == "https" else { return nil }
        let key = Self.cacheKey(for: remoteURL, slot: slot)
        let targetURL = rootDirectory.appendingPathComponent("\(key).mp4")

        if FileManager.default.fileExists(atPath: targetURL.path),
           let preview = await Self.extractFirstFrame(from: targetURL)
        {
            touch(targetURL)
            return LockScreenAnimatedArtworkItem(artworkID: key, previewImage: preview, videoFileURL: targetURL)
        }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let root = rootDirectory
        let work = Task<LockScreenAnimatedArtworkItem?, Never> {
            let built = await Self.buildLocalMP4File(
                rootDirectory: root,
                key: key,
                remoteURL: remoteURL,
                cachedLocalSource: cachedLocalSource,
                targetURL: targetURL,
                slot: slot,
                allowCellular: allowCellular
            )
            if let built, built.videoFileURL.standardizedFileURL == targetURL.standardizedFileURL {
                await self.pruneIfNeeded(keeping: targetURL)
            }
            return built
        }
        inFlight[key] = work
        let result = await work.value
        inFlight.removeValue(forKey: key)
        return result
    }

    private nonisolated static func buildLocalMP4File(
        rootDirectory: URL,
        key: String,
        remoteURL: URL,
        cachedLocalSource: URL?,
        targetURL: URL,
        slot: LockScreenAnimatedArtworkGeometry.Slot,
        allowCellular: Bool
    ) async -> LockScreenAnimatedArtworkItem? {
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

        // Reuse an already-downloaded regular .mp4 file directly if aspect ratio matches and it has no audio track.
        if let local = cachedLocalSource, local.isFileURL, local.pathExtension.lowercased() == "mp4",
           FileManager.default.fileExists(atPath: local.path)
        {
            let reusable = await inspectLocalMP4(local, slot: slot)
            if reusable, let preview = await extractFirstFrame(from: local) {
                return LockScreenAnimatedArtworkItem(artworkID: key, previewImage: preview, videoFileURL: local)
            }
        }

        let sourceAsset: AVURLAsset
        if let local = cachedLocalSource, local.isFileURL, FileManager.default.fileExists(atPath: local.path) {
            sourceAsset = AVURLAsset(url: local)
        } else {
            sourceAsset = AVURLAsset(url: remoteURL, options: [
                AVURLAssetAllowsCellularAccessKey: allowCellular,
                AVURLAssetAllowsExpensiveNetworkAccessKey: allowCellular,
                AVURLAssetAllowsConstrainedNetworkAccessKey: false,
            ])
        }

        let tempURL = rootDirectory.appendingPathComponent("\(key)-\(UUID().uuidString).tmp.mp4")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            try Task.checkCancellation()
            guard let videoTrack = try await sourceAsset.loadTracks(withMediaType: .video).first else { return nil }
            let rawDuration = try await sourceAsset.load(.duration)
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
            try Task.checkCancellation()

            guard rawDuration.isNumeric, rawDuration.seconds > 0.1 else { return nil }
            let clampedSeconds = min(rawDuration.seconds, maxClipDurationSeconds)
            let timeRange = CMTimeRange(
                start: .zero,
                duration: CMTime(seconds: clampedSeconds, preferredTimescale: 600)
            )

            let composition = AVMutableComposition()
            guard let compTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { return nil }
            try compTrack.insertTimeRange(timeRange, of: videoTrack, at: .zero)
            compTrack.preferredTransform = preferredTransform

            let displaySize = LockScreenAnimatedArtworkGeometry.displaySize(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform
            )
            let needsCrop = !LockScreenAnimatedArtworkGeometry.matchesAspectRatio(displaySize, slot: slot)
            let needsFrameRateCap = nominalFrameRate > 60.5

            let videoComposition: AVVideoComposition?
            if needsCrop || needsFrameRateCap {
                let cropRect = needsCrop
                    ? LockScreenAnimatedArtworkGeometry.targetCropRect(displaySize: displaySize, slot: slot)
                    : CGRect(
                        x: 0,
                        y: 0,
                        width: CGFloat(max(2, Int(displaySize.width.rounded(.down)) & ~1)),
                        height: CGFloat(max(2, Int(displaySize.height.rounded(.down)) & ~1))
                    )
                guard cropRect.width >= 2, cropRect.height >= 2 else { return nil }

                let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
                let normalizedTransform = preferredTransform.concatenating(
                    CGAffineTransform(translationX: -transformedRect.minX, y: -transformedRect.minY)
                )
                let cropTransform = normalizedTransform.concatenating(
                    CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY)
                )

                let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compTrack)
                layerInstruction.setTransform(cropTransform, at: .zero)

                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = CMTimeRange(start: .zero, duration: timeRange.duration)
                instruction.layerInstructions = [layerInstruction]

                let vc = AVMutableVideoComposition()
                vc.instructions = [instruction]
                vc.renderSize = cropRect.size
                let targetFPS: Int32 = nominalFrameRate > 60.5 ? 60 : max(24, Int32(nominalFrameRate.rounded()))
                vc.frameDuration = CMTime(value: 1, timescale: targetFPS)
                videoComposition = vc.copy() as? AVVideoComposition ?? vc
            } else {
                videoComposition = nil
            }

            let immutableAsset: AVAsset = (composition.copy() as? AVAsset) ?? composition
            let presets: [String] = videoComposition == nil
                ? [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality, AVAssetExportPreset1280x720]
                : [AVAssetExportPresetHighestQuality, AVAssetExportPreset1280x720]

            var exported = false
            for preset in presets {
                guard !Task.isCancelled else { return nil }
                try? FileManager.default.removeItem(at: tempURL)
                guard let session = AVAssetExportSession(asset: immutableAsset, presetName: preset) else {
                    continue
                }
                session.videoComposition = videoComposition
                session.shouldOptimizeForNetworkUse = false
                do {
                    try await session.export(to: tempURL, as: .mp4)
                    exported = true
                    break
                } catch {
                    try? FileManager.default.removeItem(at: tempURL)
                    continue
                }
            }
            guard exported, !Task.isCancelled else { return nil }

            let fm = FileManager.default
            if fm.fileExists(atPath: targetURL.path) {
                try? fm.removeItem(at: targetURL)
            }
            try fm.moveItem(at: tempURL, to: targetURL)

            guard let preview = await extractFirstFrame(from: targetURL) else {
                try? fm.removeItem(at: targetURL)
                return nil
            }
            return LockScreenAnimatedArtworkItem(artworkID: key, previewImage: preview, videoFileURL: targetURL)
        } catch {
            return nil
        }
    }

    private nonisolated static func inspectLocalMP4(_ url: URL, slot: LockScreenAnimatedArtworkGeometry.Slot) async -> Bool {
        let asset = AVURLAsset(url: url)
        do {
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard audioTracks.isEmpty, let videoTrack = videoTracks.first else { return false }
            let duration = try await asset.load(.duration)
            let naturalSize = try await videoTrack.load(.naturalSize)
            let preferredTransform = try await videoTrack.load(.preferredTransform)
            let fps = try await videoTrack.load(.nominalFrameRate)
            guard duration.isNumeric, duration.seconds > 0.1, duration.seconds <= maxClipDurationSeconds + 0.5,
                  fps <= 60.5 else { return false }
            let displaySize = LockScreenAnimatedArtworkGeometry.displaySize(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform
            )
            return LockScreenAnimatedArtworkGeometry.matchesAspectRatio(displaySize, slot: slot)
        } catch {
            return false
        }
    }

    private nonisolated static func extractFirstFrame(from fileURL: URL) async -> UIImage? {
        let asset = AVURLAsset(url: fileURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1600)
        do {
            let (cgImage, _) = try await generator.image(at: .zero)
            return UIImage(cgImage: cgImage)
        } catch {
            return nil
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func pruneIfNeeded(keeping protectedURL: URL) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return }

        struct FileRecord {
            let url: URL
            let bytes: Int64
            let modified: Date
        }

        var records: [FileRecord] = []
        var total: Int64 = 0
        for url in urls where url.pathExtension.lowercased() == "mp4" {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            let bytes = Int64(values.fileSize ?? 0)
            total += bytes
            records.append(FileRecord(
                url: url,
                bytes: bytes,
                modified: values.contentModificationDate ?? .distantPast
            ))
        }
        guard total > Self.maximumBytes else { return }

        records.sort { $0.modified < $1.modified }
        for record in records where total > Self.maximumBytes {
            guard record.url.standardizedFileURL != protectedURL.standardizedFileURL else { continue }
            try? fm.removeItem(at: record.url)
            total -= record.bytes
        }
    }
}
