import Foundation
import Observation
import OSLog

public struct BookmarkEntry: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var title: String
    public let filePath: String
    public let pageIndex: Int
    public let createdAt: Date
    public var fileURL: URL { URL(fileURLWithPath: filePath) }
}

public struct ReadingPositionEntry: Hashable, Codable, Sendable {
    public let pageIndex: Int
    public let scaleFactor: CGFloat
    public let zoomMode: ReadingZoomMode
    public let pagePointX: Double?
    public let pagePointY: Double?
    public let updatedAt: Date

    public var pagePoint: CGPoint? {
        guard let x = pagePointX, let y = pagePointY, x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    public init(
        pageIndex: Int,
        scaleFactor: CGFloat,
        zoomMode: ReadingZoomMode,
        pagePoint: CGPoint? = nil,
        updatedAt: Date = Date()
    ) {
        self.pageIndex = pageIndex
        self.scaleFactor = scaleFactor
        self.zoomMode = zoomMode
        if let pagePoint, pagePoint.x.isFinite, pagePoint.y.isFinite {
            self.pagePointX = Double(pagePoint.x)
            self.pagePointY = Double(pagePoint.y)
        } else {
            self.pagePointX = nil
            self.pagePointY = nil
        }
        self.updatedAt = updatedAt
    }

    private enum LegacyKey: CodingKey { case autoScales }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pageIndex = try values.decode(Int.self, forKey: .pageIndex)
        scaleFactor = try values.decode(CGFloat.self, forKey: .scaleFactor)
        pagePointX = try values.decodeIfPresent(Double.self, forKey: .pagePointX)
        pagePointY = try values.decodeIfPresent(Double.self, forKey: .pagePointY)
        updatedAt = try values.decode(Date.self, forKey: .updatedAt)
        if let mode = try values.decodeIfPresent(ReadingZoomMode.self, forKey: .zoomMode) {
            zoomMode = mode
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKey.self)
            zoomMode = try legacy.decode(Bool.self, forKey: .autoScales) ? .automatic : .manual
        }
    }
}

@Observable
@MainActor
public final class BookmarkStore {
    public static let shared = BookmarkStore()

    public private(set) var bookmarks: [BookmarkEntry] = []
    public private(set) var readingPositionCount: Int = 0
    public var storageDirectoryURL: URL { storageURL.deletingLastPathComponent() }

    private let storageURL: URL
    private var readingPositions: [String: ReadingPositionEntry] = [:]
    private static let positionLimit = 200
    private static let logger = Logger(subsystem: "io.verso.app", category: "BookmarkStore")

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? URL.applicationSupportDirectory.appending(path: "Verso/library.json", directoryHint: .notDirectory)
        do {
            let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: self.storageURL))
            bookmarks = library.bookmarks
            readingPositions = library.readingPositions
            trimReadingPositions()
            readingPositionCount = readingPositions.count
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The library is created on the first update.
        } catch {
            Self.logger.error("Could not load bookmark library: \(error.localizedDescription)")
        }
    }

    public func addBookmark(title: String, fileURL: URL, pageIndex: Int) {
        bookmarks.append(BookmarkEntry(
            id: UUID(), title: title, filePath: path(for: fileURL), pageIndex: pageIndex, createdAt: Date()
        ))
        save()
    }

    public func removeBookmark(id: UUID) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks.remove(at: index)
        save()
    }

    public func bookmarks(for fileURL: URL) -> [BookmarkEntry] {
        let filePath = path(for: fileURL)
        return bookmarks.filter { $0.filePath == filePath }
    }

    public func saveReadingPosition(
        for fileURL: URL,
        pageIndex: Int,
        scaleFactor: CGFloat,
        zoomMode: ReadingZoomMode,
        pagePoint: CGPoint? = nil
    ) {
        readingPositions[path(for: fileURL)] = ReadingPositionEntry(
            pageIndex: pageIndex, scaleFactor: scaleFactor, zoomMode: zoomMode, pagePoint: pagePoint, updatedAt: Date()
        )
        trimReadingPositions()
        readingPositionCount = readingPositions.count
        save()
    }

    public func readingPosition(for fileURL: URL) -> ReadingPositionEntry? {
        readingPositions[path(for: fileURL)] ?? readingPositions[fileURL.standardizedFileURL.path(percentEncoded: false)]
    }

    public func clearReadingPositions() {
        guard !readingPositions.isEmpty else { return }
        readingPositions.removeAll()
        readingPositionCount = 0
        save()
    }

    private func path(for fileURL: URL) -> String {
        fileURL.standardizedFileURL.path(percentEncoded: false)
    }

    private func trimReadingPositions() {
        let overflow = readingPositions.count - Self.positionLimit
        guard overflow > 0 else { return }
        let oldest = readingPositions.sorted {
            if $0.value.updatedAt != $1.value.updatedAt { return $0.value.updatedAt < $1.value.updatedAt }
            return $0.key < $1.key
        }.prefix(overflow)
        for (path, _) in oldest { readingPositions.removeValue(forKey: path) }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(Library(bookmarks: bookmarks, readingPositions: readingPositions))
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            Self.logger.error("Could not save bookmark library: \(error.localizedDescription)")
        }
    }

    private struct Library: Codable {
        let bookmarks: [BookmarkEntry]
        let readingPositions: [String: ReadingPositionEntry]
    }
}
