import AppKit
import CoreGraphics
import Foundation
import PDFKit
import VersoEngine
import Testing

@Suite
struct VersoEngineTests {
    @Test func searchUsesUTF16OffsetsAndReturnsRustSnippets() async throws {
        let engine = SearchEngine()
        let firstPage = "A😀中文 🔬 中文後"
        await engine.index(pageTexts: [firstPage, "Swift Swift swift"])

        let chinese = await engine.search(query: "中文", caseSensitive: false)
        #expect(chinese.map { $0.pageIndex } == [0, 0])
        #expect(chinese.map { $0.utf16Offset } == [3, 9])
        #expect(chinese.map { $0.utf16Length } == [2, 2])
        #expect(chinese.map { $0.snippet } == [firstPage, firstPage])

        let supplementary = await engine.search(query: "😀中", caseSensitive: true)
        let emojiHit = try #require(supplementary.first)
        #expect(emojiHit.utf16Offset == 1)
        #expect(emojiHit.utf16Length == 3)

        let sensitive = await engine.search(query: "swift", caseSensitive: true)
        let capped = await engine.search(query: "swift", caseSensitive: false, maxResults: 2)
        #expect(sensitive.map { $0.utf16Offset } == [12])
        #expect(capped.map { $0.utf16Offset } == [0, 6])
        await engine.index(pageTexts: ["prefix\0suffix"])
        let afterNUL = await engine.search(query: "suffix", caseSensitive: true)
        #expect(afterNUL.map { $0.utf16Offset } == [7])
        #expect(await engine.search(query: "中文", caseSensitive: false).isEmpty)
        await engine.clear()
        #expect(await engine.search(query: "suffix", caseSensitive: true).isEmpty)
    }

    @Test func typstAnchorsAndPageBases() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let anchor = "A distinctive anchor occurs on the second PDF page."
        let sourceText = ["= Introduction", anchor, "More text.", "= Results", "Other text.", "Final text."].joined(separator: "\n")
        try sourceText.write(to: fixture.typst, atomically: true, encoding: .utf8)

        let bridge = SyncBridge()
        let loaded = await bridge.load(forPDF: fixture.pdf)
        #expect(loaded.backend == .typst)
        #expect(loaded.syncFilePath == fixture.typst.path)
        await bridge.setPageTexts(["Headings but no line anchor.", anchor])

        let forward = await bridge.forwardSearch(filePath: fixture.typst.path, line: 2, totalPages: 2)
        #expect(forward == .init(pageIndex: 1, point: CGPoint(x: 72, y: 400)))
        let clicked = await bridge.inverseSearch(
            pageIndex: 1, point: CGPoint(x: 72, y: 800), totalPages: 2, clickedText: "distinctive anchor occurs"
        )
        #expect(clicked == .init(filePath: fixture.typst.path, line: 2))
        let inferred = await bridge.inverseSearch(
            pageIndex: 1, point: CGPoint(x: 72, y: 800), totalPages: 2, clickedText: nil
        )
        #expect(inferred == .init(filePath: fixture.typst.path, line: 3))
        #expect(await bridge.inverseSearch(pageIndex: 2, point: .zero, totalPages: 2, clickedText: nil) == nil)
        await bridge.setPageTexts(["No line anchor."])
        let withoutAnchor = await bridge.forwardSearch(filePath: fixture.typst.path, line: 2, totalPages: 2)
        #expect(withoutAnchor?.pageIndex == 0)
    }

    @Test func notesExportGroupsPagesAndEncodesISODates() throws {
        let later = AnnotationRecord(
            pageIndex: 3, subtype: "Text", contents: "Later note", bounds: .zero, colorHex: "#FF0000"
        )
        let earlier = AnnotationRecord(
            pageIndex: 0, subtype: "Highlight", contents: "First *note*\nSecond line",
            bounds: CGRect(x: 10, y: 20, width: 30, height: 40), colorHex: "#5A92CE80",
            modificationDate: Date(timeIntervalSince1970: 0)
        )
        let annotations = [later, earlier]
        let markdown = try NotesExporter.export(annotations: annotations, documentTitle: "Sample", format: .markdown)
        #expect(String(decoding: markdown, as: UTF8.self) == [
            "# Sample", "", "## Page 1", "", #"- **Highlight**: First \*note\*"#, "  Second line",
            "", "## Page 4", "", "- **Text**: Later note", "",
        ].joined(separator: "\n"))

        let plain = try NotesExporter.export(annotations: annotations, documentTitle: "Sample", format: .plainText)
        #expect(String(decoding: plain, as: UTF8.self).contains("Page 1\n\n- Highlight: First *note*"))

        let json = try NotesExporter.export(annotations: annotations, documentTitle: "Sample", format: .json)
        let root = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let entries = try #require(root["annotations"] as? [[String: Any]])
        let entry = try #require(entries.first(where: { $0["pageIndex"] as? Int == 0 }))
        #expect(root["documentTitle"] as? String == "Sample")
        #expect(entry["modificationDate"] as? String == "1970-01-01T00:00:00Z")
        #expect(entry["colorHex"] as? String == "#5A92CE80")
        #expect(entry["bounds"] != nil)
        #expect(String(decoding: json, as: UTF8.self).contains("\n"))
    }

    @Test @MainActor func colorRoundTripsAndNoteExtractionUsesThePDFPage() throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        #expect(NotesExporter.hexString(from: NotesExporter.color(fromHex: "5a92ce")) == "#5A92CE")
        let color = NotesExporter.color(fromHex: "#5A92CE80")
        #expect(NotesExporter.hexString(from: color) == "#5A92CE80")
        let document = try #require(PDFDocument(url: fixture.pdf))
        let page = try #require(document.page(at: 1))
        let bounds = CGRect(x: 10, y: 15, width: 20, height: 25)
        let note = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        note.color = color
        note.contents = "A note on the second page"
        note.modificationDate = Date(timeIntervalSince1970: 100)
        page.addAnnotation(note)

        let notes = NotesExporter.extractRecords(from: document)
        #expect(notes.count == 1)
        let extracted = try #require(notes.first)
        #expect(extracted.pageIndex == 1)
        #expect(extracted.subtype == "Text")
        #expect(extracted.contents == note.contents)
        #expect(extracted.bounds == bounds)
        #expect(extracted.colorHex == "#5A92CE80")
        #expect(extracted.modificationDate == note.modificationDate)
    }

    @Test func pdfCompletenessChecksOnlyTheTail() throws {
        let fixture = try Fixture()
        #expect(!HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
        try Data().write(to: fixture.pdf)
        #expect(!HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
        try Data("%PDF-1.7\n".utf8).write(to: fixture.pdf)
        #expect(!HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
        try writePDF(to: fixture.pdf)
        #expect(HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
        let handle = try FileHandle(forWritingTo: fixture.pdf)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 32, count: 4096))
        #expect(!HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
    }

    @Test @MainActor func watcherRearmsAfterAtomicReplacementAndWaitsForEOF() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let original = try Data(contentsOf: fixture.pdf)
        let eof = try #require(original.range(of: Data("%%EOF".utf8), options: .backwards))
        let watcher = HotReloadCoordinator(debounceMilliseconds: 10)
        let (events, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }

        try await confirmation(expectedCount: 2) { confirm in
            await watcher.startWatching(url: fixture.pdf) {
                confirm()
                continuation.yield(())
            }
            do {
                try (original + Data("% atomic replacement\n".utf8)).write(to: fixture.pdf, options: .atomic)
                try await nextReload(from: events)

                let handle = try FileHandle(forWritingTo: fixture.pdf)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: original.prefix(upTo: eof.lowerBound))
                try await Task.sleep(for: .milliseconds(120))
                #expect(!HotReloadCoordinator.isPDFComplete(at: fixture.pdf))
                try handle.write(contentsOf: original.suffix(from: eof.lowerBound))
                try await nextReload(from: events)
            } catch {
                await watcher.stopWatching()
                throw error
            }
            await watcher.stopWatching()
        }
    }

    @Test @MainActor func thumbnailsRenderTwoPagesAndMaintainPixelKeyLRU() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let size = CGSize(width: 32, height: 24)
        let pipeline = ThumbnailPipeline(maxMemoryBytes: 2 * 32 * 24 * 4, diskCache: nil)
        await pipeline.configure(pdfURL: fixture.pdf)
        let image0 = try #require(await pipeline.thumbnail(pageIndex: 0, targetSize: size, scale: 1))
        let image1 = try #require(await pipeline.thumbnail(pageIndex: 1, targetSize: size, scale: 1))
        #expect(image0.width == 32)
        #expect(image0.height == 24)
        #expect(await pipeline.thumbnail(pageIndex: 2, targetSize: size, scale: 1) == nil)

        let red = NSBitmapImageRep(cgImage: image0)
        let blue = NSBitmapImageRep(cgImage: image1)
        #expect(NotesExporter.hexString(from: try #require(red.colorAt(x: 16, y: 12))) == "#FF0000")
        #expect(NotesExporter.hexString(from: try #require(blue.colorAt(x: 16, y: 12))) == "#0000FF")
        #expect(NotesExporter.hexString(from: try #require(red.colorAt(x: 0, y: 0))) == "#FFFFFF")

        let half = CGSize(width: 16, height: 12)
        #expect(await pipeline.thumbnail(pageIndex: 0, targetSize: half, scale: 2) === image0)
        #expect(await pipeline.thumbnail(pageIndex: 0, targetSize: half, scale: 1)?.width == 16)
        #expect(await pipeline.thumbnail(pageIndex: 0, targetSize: size, scale: 1) === image0)
        let reRendered = try #require(await pipeline.thumbnail(pageIndex: 1, targetSize: size, scale: 1))
        #expect(reRendered !== image1)
        await pipeline.invalidate(pageIndex: 0)
        #expect(await pipeline.thumbnail(pageIndex: 1, targetSize: size, scale: 1) === reRendered)
        #expect(await pipeline.thumbnail(pageIndex: 0, targetSize: size, scale: 1) !== image0)
    }

    @Test func diskCacheCompressesAndPersistsPageTexts() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let fingerprint = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        let cache = DocumentDiskCache(baseURL: fixture.cacheURL)
        let texts = [String(repeating: "Hello 😀中文\0", count: 300), "", "Last page"]
        await cache.savePageTexts(texts, for: fingerprint)
        let compressedSize = await cache.totalBytes()
        let jsonSize = try JSONEncoder().encode(texts).count
        #expect(compressedSize > 0 && compressedSize < jsonSize)

        let reopened = DocumentDiskCache(baseURL: fixture.cacheURL)
        #expect(await reopened.loadPageTexts(for: fingerprint) == texts)
        await reopened.purgeAll()
        #expect(await reopened.totalBytes() == 0)
        #expect(await reopened.loadPageTexts(for: fingerprint) == nil)
    }

    @Test func diskCacheInvalidatesFingerprintsAfterAtomicReplacement() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let before = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        let cache = DocumentDiskCache(baseURL: fixture.cacheURL)
        await cache.savePageTexts(["Old file"], for: before)
        let contents = try Data(contentsOf: fixture.pdf)
        try contents.write(to: fixture.pdf, options: .atomic)
        let after = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        #expect(after.pathHash == before.pathHash)
        #expect(after.fileSize == before.fileSize)
        #expect(after.cacheKey != before.cacheKey)
        #expect(await cache.loadPageTexts(for: after) == nil)
        #expect(await cache.loadPageTexts(for: before) == ["Old file"])
    }

    @Test @MainActor func diskCacheRoundTripsThumbnailsWithDistinctPixelKeys() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let fingerprint = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        let input = try solidGreenImage(width: 32, height: 24)
        let cache = DocumentDiskCache(baseURL: fixture.cacheURL)
        await cache.saveThumbnail(input, for: fingerprint, pageIndex: 1, pixelWidth: 32, pixelHeight: 24)
        let reopened = DocumentDiskCache(baseURL: fixture.cacheURL)
        let image = try #require(await reopened.loadThumbnail(for: fingerprint, pageIndex: 1, pixelWidth: 32, pixelHeight: 24))
        #expect(image.width == 32 && image.height == 24)
        try expectGreenCenter(of: image)
        #expect(await reopened.loadThumbnail(for: fingerprint, pageIndex: 0, pixelWidth: 32, pixelHeight: 24) == nil)
        #expect(await reopened.loadThumbnail(for: fingerprint, pageIndex: 1, pixelWidth: 24, pixelHeight: 32) == nil)
    }

    @Test func diskCacheEvictsTheLeastRecentlyUsedEntryAcrossBothFolders() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let fingerprint = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        let image = try solidGreenImage(width: 32, height: 24)
        let probe = DocumentDiskCache(baseURL: fixture.cacheURL)
        await probe.savePageTexts(["Read again"], for: fingerprint)
        await probe.saveThumbnail(image, for: fingerprint, pageIndex: 0, pixelWidth: 32, pixelHeight: 24)
        let budget = await probe.totalBytes()
        let manager = FileManager.default
        for (index, folder) in ["texts", "thumbs"].enumerated() {
            let directory = fixture.cacheURL.appendingPathComponent(folder, isDirectory: true)
            let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            #expect(files.count == 1)
            let file = try #require(files.first)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index + 1))],
                                      ofItemAtPath: file.path)
        }

        let constrained = DocumentDiskCache(baseURL: fixture.cacheURL, maxDiskBytes: budget)
        #expect(await constrained.loadPageTexts(for: fingerprint) == ["Read again"])
        await constrained.saveThumbnail(image, for: fingerprint, pageIndex: 1, pixelWidth: 32, pixelHeight: 24)
        #expect(await constrained.totalBytes() <= budget)
        #expect(await constrained.loadPageTexts(for: fingerprint) == ["Read again"])
        #expect(await constrained.loadThumbnail(for: fingerprint, pageIndex: 0, pixelWidth: 32, pixelHeight: 24) == nil)
        #expect(await constrained.loadThumbnail(for: fingerprint, pageIndex: 1, pixelWidth: 32, pixelHeight: 24) != nil)
    }

    @Test func legacyPositionsPreserveAutomaticAndManualZoom() throws {
        for automatic in [false, true] {
            let record: [String: Any] = ["pageIndex": 2, "scaleFactor": 1.5, "updatedAt": 0, "autoScales": automatic]
            let data = try JSONSerialization.data(withJSONObject: record)
            let entry = try JSONDecoder().decode(ReadingPositionEntry.self, from: data)
            #expect(entry.zoomMode == (automatic ? .automatic : .manual))
        }
    }

    @Test @MainActor func bookmarksAndReadingPositionsPersistAndAreScopedToTheFile() throws {
        let fixture = try Fixture()
        let storage = fixture.directory.appendingPathComponent("library.json")
        let otherFile = fixture.directory.appendingPathComponent("other.pdf")
        let store = BookmarkStore(storageURL: storage)
        store.addBookmark(title: "Introduction", fileURL: fixture.pdf, pageIndex: 0)
        store.addBookmark(title: "References", fileURL: otherFile, pageIndex: 4)
        store.saveReadingPosition(for: fixture.pdf, pageIndex: 3, scaleFactor: 1.75, zoomMode: .manual)

        let reopened = BookmarkStore(storageURL: storage)
        let bookmark = try #require(reopened.bookmarks(for: fixture.pdf).first)
        #expect(bookmark.title == "Introduction")
        #expect(bookmark.fileURL == fixture.pdf && bookmark.pageIndex == 0)
        #expect(reopened.bookmarks(for: otherFile).map(\.title) == ["References"])
        let position = try #require(reopened.readingPosition(for: fixture.pdf))
        #expect(position.pageIndex == 3 && position.scaleFactor == 1.75 && position.zoomMode == .manual)
        #expect(reopened.readingPosition(for: otherFile) == nil)

        reopened.removeBookmark(id: bookmark.id)
        let afterRemoval = BookmarkStore(storageURL: storage)
        #expect(afterRemoval.bookmarks(for: fixture.pdf).isEmpty)
        #expect(afterRemoval.bookmarks(for: otherFile).count == 1)
        #expect(afterRemoval.readingPosition(for: fixture.pdf) == position)
    }

    @Test @MainActor func bookmarkStoreRetainsOnlyThe200MostRecentPositions() throws {
        let fixture = try Fixture()
        let storage = fixture.directory.appendingPathComponent("library.json")
        let documents = (0...200).map { fixture.directory.appendingPathComponent("document-" + String($0) + ".pdf") }
        let store = BookmarkStore(storageURL: storage)
        for (index, url) in documents.enumerated() {
            store.saveReadingPosition(for: url, pageIndex: index, scaleFactor: 1, zoomMode: .automatic)
        }

        let reopened = BookmarkStore(storageURL: storage)
        #expect(reopened.readingPosition(for: documents[0]) == nil)
        #expect(documents.dropFirst().compactMap { reopened.readingPosition(for: $0)?.pageIndex } == Array(1...200))
    }

    @Test func thumbnailsReuseAnOpenDocumentUntilThePoolIsInvalidated() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let pipeline = ThumbnailPipeline(maxMemoryBytes: 0, diskCache: nil)
        let size = CGSize(width: 32, height: 24)
        await pipeline.configure(pdfURL: fixture.pdf)
        try #require(await pipeline.thumbnail(pageIndex: 0, targetSize: size, scale: 1) != nil)
        try FileManager.default.removeItem(at: fixture.pdf)
        #expect(await pipeline.thumbnail(pageIndex: 1, targetSize: size, scale: 1) != nil)
        await pipeline.invalidateAll()
        #expect(await pipeline.thumbnail(pageIndex: 1, targetSize: size, scale: 1) == nil)
    }

    @Test func thumbnailsPersistNewRendersAndReloadThemFromL2WithoutOpeningThePDF() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let fingerprint = try #require(DocumentDiskCache.fingerprint(for: fixture.pdf))
        let cache = DocumentDiskCache(baseURL: fixture.cacheURL)
        let renderer = ThumbnailPipeline(maxMemoryBytes: 0, diskCache: cache)
        let size = CGSize(width: 32, height: 24)
        await renderer.configure(pdfURL: fixture.pdf)
        _ = try #require(await renderer.thumbnail(pageIndex: 0, targetSize: size, scale: 1))
        let deadline = ContinuousClock.now + .seconds(2)
        while await cache.totalBytes() == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await cache.loadThumbnail(for: fingerprint, pageIndex: 0, pixelWidth: 32, pixelHeight: 24) != nil)

        let reader = ThumbnailPipeline(maxMemoryBytes: 0, diskCache: cache)
        await reader.configure(pdfURL: fixture.pdf)
        try FileManager.default.removeItem(at: fixture.pdf)
        let hit = try #require(await reader.thumbnail(pageIndex: 0, targetSize: size, scale: 1))
        #expect(hit.width == 32 && hit.height == 24)
        #expect(await reader.thumbnail(pageIndex: 1, targetSize: size, scale: 1) == nil)
    }

    @Test @MainActor func embeddedPDFBakesAnnotationsWithoutMutatingTheLiveDocument() async throws {
        let fixture = try Fixture()
        try writePDF(to: fixture.pdf)
        let live = try #require(PDFDocument(url: fixture.pdf))
        let page = try #require(live.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 80, y: 30, width: 40, height: 40), forType: .square, withProperties: nil)
        annotation.color = .green
        annotation.interiorColor = .green
        page.addAnnotation(annotation)

        let output = fixture.directory.appendingPathComponent("embedded.pdf")
        try NotesExporter.exportEmbeddedPDF(from: live, to: output)
        let bytes = try Data(contentsOf: output)
        let exported = try #require(PDFDocument(data: bytes))
        #expect(!bytes.isEmpty && exported.pageCount == live.pageCount)
        #expect(page.annotations.contains { $0 === annotation })

        let pipeline = ThumbnailPipeline(diskCache: nil)
        await pipeline.configure(pdfURL: output)
        let raster = try #require(await pipeline.thumbnail(pageIndex: 0, targetSize: CGSize(width: 200, height: 100), scale: 1))
        try expectGreenCenter(of: raster)

        #expect(throws: CocoaError.self) {
            try NotesExporter.exportEmbeddedPDF(from: PDFDocument(), to: output)
        }
        #expect(try Data(contentsOf: output) == bytes)
    }

    @Test @MainActor func readingSettingsPersistAcrossInstancesAndRoundTripJSON() throws {
        let suiteName = "io.verso.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ReadingSettings(defaults: defaults)
        #expect(settings.snapshot == .defaults)

        settings.appearance = .dark
        settings.paperTone = .darkSepia
        settings.autoReloadEnabled = false
        settings.rememberReadingPosition = false
        settings.defaultAutoScales = false
        settings.defaultScaleFactor = 1.65
        settings.preferredLayoutMode = .twoUpContinuous
        settings.preferredDisplaysAsBook = true
        settings.showReadingBarInverted = true
        settings.presentationTransition = .push
        settings.floatingChromeAutoHideSeconds = 0
        settings.defaultAnnotationColorHex = MarkupColorPreset.purple.hexString
        settings.defaultAnnotationLineWidth = 4
        settings.syncEditorPreset = .zed
        settings.diskCacheEnabled = false

        let reloaded = ReadingSettings(defaults: defaults)
        #expect(reloaded.snapshot == settings.snapshot)
        #expect(reloaded.floatingChromeAutoHideSeconds == 0)
        #expect(reloaded.preferredLayoutMode == .twoUpContinuous)

        let exported = try reloaded.exportJSON()
        reloaded.resetToDefaults()
        #expect(reloaded.snapshot == .defaults)

        try reloaded.importJSON(exported)
        #expect(reloaded.snapshot == settings.snapshot)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.paperTone == .darkSepia)

        // Numeric clamping guards malformed inputs.
        reloaded.defaultScaleFactor = 99
        reloaded.defaultAnnotationLineWidth = -5
        #expect(reloaded.defaultScaleFactor == 4.0)
        #expect(reloaded.defaultAnnotationLineWidth == 1.0)
    }

    @Test @MainActor func bookmarkStorePersistsPagePointAndClearsHistoryWithoutDroppingBookmarks() throws {
        let fixture = try Fixture()
        let storage = fixture.directory.appendingPathComponent("library.json")
        let store = BookmarkStore(storageURL: storage)
        store.addBookmark(title: "Section 2", fileURL: fixture.pdf, pageIndex: 2)
        store.saveReadingPosition(for: fixture.pdf, pageIndex: 5, scaleFactor: 1.4, zoomMode: .width, pagePoint: CGPoint(x: 12, y: 345))
        #expect(store.readingPositionCount == 1)

        let reopened = BookmarkStore(storageURL: storage)
        let pos = try #require(reopened.readingPosition(for: fixture.pdf))
        #expect(pos.pagePoint == CGPoint(x: 12, y: 345))
        #expect(pos.zoomMode == .width)
        #expect(reopened.readingPositionCount == 1)

        reopened.clearReadingPositions()
        #expect(reopened.readingPositionCount == 0)
        #expect(reopened.readingPosition(for: fixture.pdf) == nil)
        #expect(reopened.bookmarks(for: fixture.pdf).count == 1)
    }
}

private enum FixtureError: Error {
    case pdfCreationFailed, noReload, bitmapCreationFailed
}

private final class Fixture {
    let directory: URL
    var pdf: URL { directory.appendingPathComponent("sample document.pdf") }
    var typst: URL { pdf.deletingPathExtension().appendingPathExtension("typ") }
    var cacheURL: URL { directory.appendingPathComponent("cache", isDirectory: true) }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

private func writePDF(to url: URL) throws {
    var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 100)
    guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { throw FixtureError.pdfCreationFailed }
    for page in 0..<2 {
        context.beginPDFPage(nil)
        context.setFillColor(red: page == 0 ? 1 : 0, green: 0, blue: page == 1 ? 1 : 0, alpha: 1)
        context.fill(CGRect(x: 50, y: 25, width: 100, height: 50))
        context.endPDFPage()
    }
    context.closePDF()
}

private func solidGreenImage(width: Int, height: Int) throws -> CGImage {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw FixtureError.bitmapCreationFailed }
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { throw FixtureError.bitmapCreationFailed }
    return image
}

@MainActor
private func expectGreenCenter(of image: CGImage) throws {
    let bitmap = NSBitmapImageRep(cgImage: image)
    let color = try #require(bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
    #expect(color.redComponent < 0.1 && color.greenComponent > 0.9 && color.blueComponent < 0.1)
}

private func nextReload(from events: AsyncStream<Void>) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            for await _ in events { return }
            throw FixtureError.noReload
        }
        group.addTask {
            try await Task.sleep(for: .seconds(3))
            throw FixtureError.noReload
        }
        defer { group.cancelAll() }
        try await group.next()
    }
}
