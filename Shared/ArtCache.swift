import SwiftUI
import UIKit

enum ArtCache {
    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
        cache.totalCostLimit = (isExtension ? 4 : 48) * 1_024 * 1_024
        return cache
    }()

    static func cached(_ key: String) -> UIImage? {
        images.object(forKey: key as NSString)
    }

    private static func insert(_ image: UIImage, for key: String) -> UIImage {
        let prepared = image.preparingForDisplay() ?? image
        let cost = prepared.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        images.setObject(prepared, forKey: key as NSString, cost: cost)
        return prepared
    }

    static func prepare(_ names: [String]) {
        for name in names where cached(name) == nil {
            autoreleasepool {
                if let image = UIImage(named: name) {
                    _ = insert(image, for: name)
                }
            }
        }
    }

    private actor Loader {
        func load(_ names: [String]) {
            guard !Task.isCancelled else { return }
            ArtCache.prepare(names)
        }

        func loadPhoto(_ name: String, small: Bool) -> UIImage? {
            guard !Task.isCancelled else { return nil }
            let key = (small ? "preview/" : "photo/") + name
            if let image = ArtCache.cached(key) { return image }
            guard let image = Storage.photo(name, thumbnail: small) else { return nil }
            return ArtCache.insert(image, for: key)
        }
    }

    private static let loader = Loader()

    static func preload(_ names: [String]) async {
        await loader.load(names)
    }

    static func photo(_ name: String?, small: Bool = false) async -> UIImage? {
        guard let name else { return nil }
        return await loader.loadPhoto(name, small: small)
    }
}

struct ArtImage: View {
    private let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        let image = ArtCache.cached(name).map { Image(uiImage: $0) } ?? Image(name)
        image.resizable().accessibilityHidden(true)
    }
}
