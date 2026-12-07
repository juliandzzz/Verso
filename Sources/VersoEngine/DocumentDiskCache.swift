import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct DocumentFingerprint: Hashable, Codable, Sendable {
    public let pathHash: String
    public let fileSize: UInt64
    public let mtimeNanoseconds: Int64
    public let inode: UInt64

    public var cacheKey: String {
        sha256Hex("\(pathHash) \(fileSize) \(mtimeNanoseconds) \(inode)")
    }
}

public actor DocumentDiskCache {
    public static let shared = DocumentDiskCache()

    public nonisolated let cacheDirectoryURL: URL

    private let textsURL: URL
    private let thumbnailsURL: URL
    private let maxDiskBytes: Int
    private var bytesOnDisk: Int?

    public init(baseURL: URL? = nil, maxDiskBytes: Int = 256 * 1024 * 1024) {
        let directory = baseURL ?? URL.cachesDirectory.appending(path: "io.verso.app/v1", directoryHint: .isDirectory)
        cacheDirectoryURL = directory
        textsURL = directory.appending(path: "texts", directoryHint: .isDirectory)
        thumbnailsURL = directory.appending(path: "thumbs", directoryHint: .isDirectory)
        self.maxDiskBytes = max(0, maxDiskBytes)
    }

    public static func fingerprint(for url: URL) -> DocumentFingerprint? {
        guard url.isFileURL else { return nil }
        let standardizedURL = url.standardizedFileURL
        var info = stat()
        guard standardizedURL.withUnsafeFileSystemRepresentation({ path in
            guard let path else { return false }
            return stat(path, &info) == 0
        }), info.st_size >= 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let mtime = Int64(info.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(info.st_mtimespec.tv_nsec)
        return DocumentFingerprint(
            pathHash: sha256Hex(standardizedURL.path(percentEncoded: false)),
            fileSize: UInt64(info.st_size),
            mtimeNanoseconds: mtime,
            inode: UInt64(info.st_ino)
        )
    }

    public func loadPageTexts(for fingerprint: DocumentFingerprint) -> [String]? {
        let url = textsURL.appending(path: fingerprint.cacheKey).appendingPathExtension("lzfse")
        guard let compressed = try? NSData(contentsOf: url, options: []),
              let json = try? compressed.decompressed(using: .lzfse),
              let texts = try? JSONDecoder().decode([String].self, from: json as Data)
        else { return nil }
        touch(url)
        return texts
    }

    public func savePageTexts(_ texts: [String], for fingerprint: DocumentFingerprint) {
        guard let json = try? JSONEncoder().encode(texts),
              let compressed = try? (json as NSData).compressed(using: .lzfse)
        else { return }
        write(compressed as Data, to: textsURL.appending(path: fingerprint.cacheKey).appendingPathExtension("lzfse"))
    }

    public func loadThumbnail(
        for fingerprint: DocumentFingerprint, pageIndex: Int, pixelWidth: Int, pixelHeight: Int
    ) -> CGImage? {
        let url = thumbnailURL(for: fingerprint, pageIndex: pageIndex, width: pixelWidth, height: pixelHeight)
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == pixelWidth, image.height == pixelHeight
        else { return nil }
        touch(url)
        return image
    }

    public func saveThumbnail(
        _ image: CGImage, for fingerprint: DocumentFingerprint, pageIndex: Int, pixelWidth: Int, pixelHeight: Int
    ) {
        guard image.width == pixelWidth, image.height == pixelHeight,
              let data = encode(image, as: .jpeg, options: [kCGImageDestinationLossyCompressionQuality: 0.85])
                        ?? encode(image, as: .png, options: [:])
        else { return }
        write(data, to: thumbnailURL(for: fingerprint, pageIndex: pageIndex, width: pixelWidth, height: pixelHeight))
    }

    public func totalBytes() -> Int {
        let total = diskEntries().reduce(0) { $0 + $1.size }
        bytesOnDisk = total
        return total
    }

    public func purgeAll() {
        for directory in [textsURL, thumbnailsURL] {
            try? FileManager.default.removeItem(at: directory)
        }
        bytesOnDisk = nil
    }

    private func write(_ data: Data, to url: URL) {
        guard data.count <= maxDiskBytes else { return }
        let used = bytesOnDisk ?? totalBytes()
        let replacedSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            return  // Cache failures must not prevent use of the document.
        }
        let updated = max(0, used - replacedSize) + data.count
        bytesOnDisk = updated
        if updated > maxDiskBytes { evictOldestEntries() }
    }

    private func evictOldestEntries() {
        let entries = diskEntries().sorted {
            if $0.modified != $1.modified { return $0.modified < $1.modified }
            return $0.url.path < $1.url.path
        }
        var used = entries.reduce(0) { $0 + $1.size }
        for entry in entries where used > maxDiskBytes {
            do {
                try FileManager.default.removeItem(at: entry.url)
                used -= entry.size
            } catch {
                // Leave failed removals accounted for and continue with other candidates.
            }
        }
        bytesOnDisk = used
    }

    private func diskEntries() -> [DiskEntry] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        return [textsURL, thumbnailsURL].flatMap { directory in
            let files = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )) ?? []
            return files.compactMap { url -> DiskEntry? in
                guard let properties = try? url.resourceValues(forKeys: keys), properties.isRegularFile == true,
                      let size = properties.fileSize, let modified = properties.contentModificationDate
                else { return nil }
                return DiskEntry(url: url, size: size, modified: modified)
            }
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func thumbnailURL(for fingerprint: DocumentFingerprint, pageIndex: Int, width: Int, height: Int) -> URL {
        thumbnailsURL.appending(path: "\(fingerprint.cacheKey)-\(pageIndex)-\(width)x\(height).image")
    }

    private func encode(_ image: CGImage, as type: UTType, options: [CFString: Any]) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (data as Data) : nil
    }

    private struct DiskEntry {
        let url: URL
        let size: Int
        let modified: Date
    }
}

private func sha256Hex(_ string: String) -> String {
    SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}
