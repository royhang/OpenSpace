import AppKit
import Foundation
import OpenSpaceCore
@preconcurrency import QuickLookThumbnailing
import UniformTypeIdentifiers

/// MainActor cache for NSWorkspace icons and async Quick Look thumbnails.
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private let iconCache = NSCache<NSString, NSImage>()
    private let thumbnailCache = NSCache<NSString, NSImage>()

    private init() {
        iconCache.countLimit = 800
        thumbnailCache.countLimit = 400
    }

    func icon(for item: FileItem) -> NSImage {
        switch item.source {
        case .local:
            let key = item.url.path as NSString
            if let cached = iconCache.object(forKey: key) {
                return cached
            }
            let image = NSWorkspace.shared.icon(forFile: item.url.path)
            iconCache.setObject(image, forKey: key)
            return image

        case .archive, .remote:
            let ext = item.url.pathExtension
            let cacheKey = (item.isDirectory ? "__dir__" : "__ext__\(ext)") as NSString
            if let cached = iconCache.object(forKey: cacheKey) {
                return cached
            }
            let image: NSImage
            if item.isDirectory {
                image = NSWorkspace.shared.icon(for: .folder)
            } else if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
                image = NSWorkspace.shared.icon(for: utType)
            } else {
                image = NSWorkspace.shared.icon(for: .data)
            }
            iconCache.setObject(image, forKey: cacheKey)
            return image
        }
    }

    func icon(forURL url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = iconCache.object(forKey: key) {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        iconCache.setObject(image, forKey: key)
        return image
    }

    func thumbnail(for item: FileItem, size: CGFloat) async -> NSImage {
        guard case .local = item.source, !item.isDirectory else {
            return icon(for: item)
        }

        let bucketSize = Int(max(48, min(256, size)))
        let modStamp = Int(item.modificationDate?.timeIntervalSince1970 ?? 0)
        let key = "\(item.url.path)_\(bucketSize)_\(modStamp)" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: bucketSize, height: bucketSize),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )

        do {
            let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            let image = representation.nsImage
            thumbnailCache.setObject(image, forKey: key)
            return image
        } catch {
            return icon(for: item)
        }
    }
}
