import ImageIO
import SwiftUI
import UIKit

/**
 * Thumbnails and avatars: downloaded once (the URLs are stable, so the disk cache keeps
 * hitting even offline), decoded at the size it is shown, and kept in memory.
 */
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    let session: URLSession

    private init() {
        memory.totalCostLimit = 96 * 1024 * 1024
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("thumbnails", isDirectory: true)
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024, directory: directory)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    private func key(_ url: URL, _ pixelSize: Int) -> NSString {
        "\(pixelSize)|\(url.absoluteString)" as NSString
    }

    func cached(_ url: URL, pixelSize: Int) -> UIImage? {
        memory.object(forKey: key(url, pixelSize))
    }

    func image(_ url: URL, pixelSize: Int) async -> UIImage? {
        if let hit = cached(url, pixelSize: pixelSize) { return hit }
        guard let result = try? await session.data(from: url) else { return nil }
        if let http = result.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        guard let image = Self.downsample(result.0, pixelSize: pixelSize) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key(url, pixelSize), cost: cost)
        return image
    }

    static func downsample(_ data: Data, pixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, pixelSize),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

}

/** An image from the network, shown once loaded; nothing (so the placeholder shows) until then. */
struct RemoteImage: View {
    let url: URL?
    let pixelSize: Int
    @State private var loaded: UIImage?
    @State private var loadedFor: URL?

    var body: some View {
        let image = loadedFor == url ? loaded : url.flatMap { ImageLoader.shared.cached($0, pixelSize: pixelSize) }
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url else {
                loaded = nil
                loadedFor = nil
                return
            }
            let image = await ImageLoader.shared.image(url, pixelSize: pixelSize)
            withAnimation(.easeOut(duration: 0.2)) {
                loaded = image
                loadedFor = url
            }
        }
    }
}

extension ImageLoader {
    /** Throw away the downloaded artwork (Settings → Storage). */
    func clearDisk() {
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    /** Bytes of artwork kept on disk. */
    var diskUsage: Int { session.configuration.urlCache?.currentDiskUsage ?? 0 }
}
