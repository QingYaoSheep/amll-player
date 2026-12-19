import MediaPlayer
import UIKit

struct LockScreenAnimatedArtworkItem: Sendable {
    let artworkID: String
    let previewImage: UIImage
    let videoFileURL: URL
}

struct LockScreenAnimatedArtworkSet: Sendable {
    let square: LockScreenAnimatedArtworkItem?
    let tall: LockScreenAnimatedArtworkItem?

    var isEmpty: Bool { square == nil && tall == nil }
}

/// MediaPlayer requests artwork assets from arbitrary background queues. Creating
/// callbacks outside MainActor prevents Swift 6 from adding main-queue assertions.
enum NetEaseNowPlayingArtwork {
    nonisolated static func make(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    @available(iOS 26.0, *)
    nonisolated static func makeAnimated(_ item: LockScreenAnimatedArtworkItem) -> MPMediaItemAnimatedArtwork {
        let preview = item.previewImage
        let videoURL = item.videoFileURL
        return MPMediaItemAnimatedArtwork(
            artworkID: item.artworkID,
            previewImageRequestHandler: { (_: CGSize) async -> UIImage? in
                preview
            },
            videoAssetFileURLRequestHandler: { (_: CGSize) async -> URL? in
                videoURL
            }
        )
    }
}
