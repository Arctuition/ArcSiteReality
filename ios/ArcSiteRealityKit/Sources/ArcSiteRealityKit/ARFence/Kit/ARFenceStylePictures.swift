//
//  ARFenceStylePictures.swift
//  ArcSiteRealityKit
//
//  The pictures of the style cards, decoded off the main thread at the size they are shown.
//

import ImageIO
import SwiftUI
import UIKit

actor ARFenceStylePictures {
    // The cards are at most 200 points wide.
    private static let maxPixelSize = 600

    private let url: (String) -> URL?
    // Thread-safe by itself.
    private nonisolated(unsafe) let cache = NSCache<NSString, UIImage>()

    init(url: @escaping (String) -> URL?) {
        self.url = url
        cache.totalCostLimit = 32 << 20
    }

    nonisolated func cached(_ name: String) -> UIImage? {
        cache.object(forKey: name as NSString)
    }

    func load(_ name: String) -> UIImage? {
        if let image = cached(name) { return image }
        // The card may have scrolled away while others were being decoded.
        guard !Task.isCancelled, let url = url(name), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: picture)
        cache.setObject(image, forKey: name as NSString, cost: picture.bytesPerRow * picture.height)
        return image
    }
}

struct ARFenceStylePicture: View {
    let name: String?
    let pictures: ARFenceStylePictures
    // Stays while the next colour's picture loads.
    @State private var loaded: UIImage?

    var body: some View {
        Color.black.opacity(0.04)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image = name.flatMap(pictures.cached) ?? loaded {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
            }
            .task(id: name) {
                guard let name, let image = await pictures.load(name) else { return }
                loaded = image
            }
    }
}
