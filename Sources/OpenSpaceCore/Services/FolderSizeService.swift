import Foundation

/// Actor that computes and caches recursive folder sizes off the main thread.
public actor FolderSizeService {
    private var cache: [URL: Int64] = [:]

    public init() {}

    public func cachedSize(for directory: URL) -> Int64? {
        cache[directory.standardizedFileURL]
    }

    public func calculateSize(of directory: URL, forceRefresh: Bool = false) -> Int64 {
        let key = directory.standardizedFileURL
        if !forceRefresh, let cached = cache[key] {
            return cached
        }

        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileSizeKey
        ]
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(
            at: key,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) {
            var count = 0
            while let url = enumerator.nextObject() as? URL {
                count += 1
                if count % 256 == 0, Task.isCancelled {
                    return total
                }
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true else {
                    continue
                }
                if let allocated = values.totalFileAllocatedSize {
                    total += Int64(allocated)
                } else if let fileSize = values.fileSize {
                    total += Int64(fileSize)
                }
            }
        }

        if !Task.isCancelled {
            cache[key] = total
        }
        return total
    }

    public func invalidate(url: URL) {
        cache.removeValue(forKey: url.standardizedFileURL)
    }

    public func invalidateAll() {
        cache.removeAll()
    }
}
