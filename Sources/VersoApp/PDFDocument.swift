import AppKit
import Darwin
import Observation
import PDFKit
import VersoCanvas
import VersoEngine
import SkimNotes
import UniformTypeIdentifiers

@MainActor
final class VersoPDFDocument: NSDocument {
    let session = DocumentSession()
    let thumbnails = ThumbnailPipeline()
    let search = SearchEngine()
    private let sync = SyncBridge()
    private let reload = HotReloadCoordinator()
    private(set) var pdf = PDFKit.PDFDocument()
    private var resolvedURL: URL?
    private var indexTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var readingPositionTask: Task<Void, Never>?
    private var isWatchingSettings = false
    private var noteIDs: [ObjectIdentifier: UUID] = [:]
    private var notesByID: [UUID: PDFAnnotation] = [:]
    private var contentsController: DocumentWindowController? {
        windowControllers.first as? DocumentWindowController
    }

    override class var autosavesInPlace: Bool { true }
    override class var preservesVersions: Bool { false }

    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        // NSDocument reads on the main thread unless concurrent reading is opted into.
        try MainActor.assumeIsolated {
            let (document, resolved, fingerprint) = try Self.loadPDF(at: url)
            let notes = try SkimNotesManager.readNotes(fromURL: url)
            install(document, resolved: resolved, url: url, notes: notes, fingerprint: fingerprint, reloading: false)
        }
    }

    override nonisolated func writeSafely(to url: URL, ofType typeName: String, for saveOperation: SaveOperationType) throws {
        // Save Skim notes without overwriting the PDF that an external editor may regenerate.
        try MainActor.assumeIsolated {
            if url != fileURL {
                guard let fileURL, url.pathExtension.caseInsensitiveCompare(fileURL.pathExtension) == .orderedSame else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [
                        NSURLErrorKey: url,
                        NSLocalizedDescriptionKey: "Save the notes to the original document format."
                    ])
                }
                try FileManager.default.copyItem(at: fileURL, to: url)
            }
            try SkimNotesManager.writeNotes(skimNoteProperties, toURL: url)
        }
    }

    override func makeWindowControllers() {
        let controller = DocumentWindowController(pdfDocument: self)
        addWindowController(controller)
        observeAutoReload()
    }

    override func close() {
        readingPositionTask?.cancel()
        saveReadingPosition()
        contentsController?.closeAuxiliaryWindows()
        isWatchingSettings = false
        indexTask?.cancel()
        watchTask?.cancel()
        Task { [reload] in await reload.stopWatching() }
        super.close()
    }

    func performHotReload() {
        guard let url = fileURL else { return }
        do {
            let (replacement, resolved, fingerprint) = try Self.loadPDF(at: url)
            guard !replacement.isLocked else { return }
            let notes: [[String: Any]]
            let needsNoteSave: Bool
            if isDocumentEdited {
                notes = skimNoteProperties
                needsNoteSave = false
            } else if let stored = try SkimNotesManager.readRawNotesData(fromURL: url) {
                notes = try SkimNotesManager.deserializeNotes(from: stored)
                needsNoteSave = false
            } else {
                notes = skimNoteProperties
                needsNoteSave = !notes.isEmpty
            }
            install(replacement, resolved: resolved, url: url, notes: notes, fingerprint: fingerprint, reloading: true)
            if needsNoteSave { updateChangeCount(.changeDone) }
        } catch {
            presentError(error)
        }
    }

    func forwardSearch(source: String, line: Int) async {
        let generation = session.documentGeneration
        await indexTask?.value
        guard session.documentGeneration == generation else { return }
        let location = await sync.forwardSearch(filePath: source, line: line, totalPages: session.pageCount)
        guard session.documentGeneration == generation else { return }
        guard let location, let page = pdf.page(at: location.pageIndex) else {
            presentError(NSError(domain: "VersoSync", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No PDF location matched this source line.",
                NSLocalizedRecoverySuggestionErrorKey: "Check that the PDF has matching SyncTeX or Typst source mappings."
            ]))
            return
        }
        var point = location.point
        if session.syncBackend == .synctex {
            // SyncTeX measures from the top-left of the media box, unlike PDFKit page space.
            let mediaBox = page.bounds(for: .mediaBox)
            point = CGPoint(x: mediaBox.minX + point.x, y: mediaBox.maxY - point.y)
        }
        session.syncPulseTarget = SyncPulseTarget(pageIndex: location.pageIndex, point: point)
        contentsController?.jumpToSyncLocation(pageIndex: location.pageIndex, point: point)
    }

    func inverseSearch(pageIndex: Int, point: CGPoint, text: String?) {
        let generation = session.documentGeneration
        Task { [weak self] in
            guard let self else { return }
            await indexTask?.value
            guard session.documentGeneration == generation, let page = pdf.page(at: pageIndex) else { return }
            let syncPoint: CGPoint
            if session.syncBackend == .synctex {
                let mediaBox = page.bounds(for: .mediaBox)
                syncPoint = CGPoint(x: point.x - mediaBox.minX, y: mediaBox.maxY - point.y)
            } else {
                syncPoint = point
            }
            let match = await sync.inverseSearch(
                pageIndex: pageIndex, point: syncPoint, totalPages: session.pageCount, clickedText: text
            )
            guard session.documentGeneration == generation else { return }
            guard let match else { NSSound.beep(); return }
            let settings = ReadingSettings.shared
            SyncBridge.openInEditor(filePath: match.filePath, line: match.line, preset: settings.syncEditorPreset,
                                    customExecutable: settings.customEditorCommand, customArguments: settings.customEditorArguments)
        }
    }

    func exportNotes(as format: NotesExportFormat, from window: NSWindow) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(session.displayTitle).\(format.fileExtension)"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                let data = try NotesExporter.export(annotations: session.annotations, documentTitle: session.displayTitle, format: format)
                try data.write(to: url, options: .atomic)
            } catch { presentError(error) }
        }
    }

    func exportEmbeddedPDF(from window: NSWindow) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(session.displayTitle) with Notes.pdf"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                if url.resolvingSymlinksInPath() == resolvedURL?.resolvingSymlinksInPath() {
                    throw CocoaError(.fileWriteFileExists, userInfo: [
                        NSURLErrorKey: url,
                        NSLocalizedDescriptionKey: "Choose a different file to preserve the original PDF."
                    ])
                }
                try NotesExporter.exportEmbeddedPDF(from: pdf, to: url)
            } catch { presentError(error) }
        }
    }

    func scheduleReadingPositionSave() {
        readingPositionTask?.cancel()
        readingPositionTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.saveReadingPosition()
        }
    }

    private func saveReadingPosition() {
        guard ReadingSettings.shared.rememberReadingPosition,
              let url = fileURL, !session.isLocked, (0..<session.pageCount).contains(session.currentPageIndex),
              session.scaleFactor.isFinite, session.scaleFactor > 0 else { return }
        let point = contentsController?.captureViewports().primary.pagePoint
        BookmarkStore.shared.saveReadingPosition(for: url, pageIndex: session.currentPageIndex,
                                                 scaleFactor: session.scaleFactor, zoomMode: session.zoomMode,
                                                 pagePoint: point)
    }

    func annotation(for id: UUID) -> PDFAnnotation? { notesByID[id] }
    func annotationID(for annotation: PDFAnnotation) -> UUID? { noteIDs[ObjectIdentifier(annotation)] }

    func editAnnotation<Value: Equatable>(_ annotation: PDFAnnotation,
                                          at keyPath: ReferenceWritableKeyPath<PDFAnnotation, Value>,
                                          to value: Value, actionName: String) {
        guard let page = annotation.page, page.document === pdf, annotation.isSkimNote,
              let id = annotationID(for: annotation), let index = session.annotations.firstIndex(where: { $0.id == id }) else { return }
        let previous = annotation[keyPath: keyPath]
        guard previous != value else { return }
        let manager = undoManager
        manager?.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.editAnnotation(annotation, at: keyPath, to: previous, actionName: actionName)
            }
        }
        manager?.setActionName(actionName)
        annotation[keyPath: keyPath] = value
        annotation.modificationDate = .now
        let old = session.annotations[index]
        session.annotations[index] = annotationRecord(annotation, id: id, pageIndex: old.pageIndex, subtype: old.subtype)
        if manager == nil { updateChangeCount(.changeDone) }
        contentsController?.refreshAnnotationDisplay(on: page, record: session.annotations[index])
    }

    func annotationsChanged(registeredUndo: Bool) {
        refreshAnnotationRecords()
        if !registeredUndo { updateChangeCount(.changeDone) }
    }

    private static func loadPDF(at url: URL) throws -> (PDFKit.PDFDocument, URL, DocumentFingerprint?) {
        let resolved = PDFKit.PDFDocument.resolvePDFURL(for: url)
        let fingerprint = ReadingSettings.shared.diskCacheEnabled ? DocumentDiskCache.fingerprint(for: resolved) : nil
        let data = try Data(contentsOf: resolved, options: .mappedIfSafe)
        guard let document = ReaderPDFDocument(data: data) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: resolved])
        }
        // A producer can atomically replace the PDF while it is being read.
        let stableFingerprint = fingerprint.flatMap { $0 == DocumentDiskCache.fingerprint(for: resolved) ? $0 : nil }
        return (document, resolved, stableFingerprint)
    }

    private func install(_ document: PDFKit.PDFDocument, resolved: URL, url: URL,
                         notes: [[String: Any]], fingerprint: DocumentFingerprint?, reloading: Bool) {
        let controller = contentsController
        var viewports = controller?.captureViewports()
        if reloading { undoManager?.removeAllActions() }
        pdf = document
        document.addSkimNotes(withProperties: notes)
        let watcherNeedsNewPath = resolvedURL != resolved
        resolvedURL = resolved
        session.fileURL = url
        session.displayTitle = url.deletingPathExtension().lastPathComponent
        session.pageCount = document.pageCount
        if !reloading {
            let settings = ReadingSettings.shared
            let position = settings.rememberReadingPosition ? BookmarkStore.shared.readingPosition(for: url) : nil
            session.currentPageIndex = position?.pageIndex ?? 0
            session.scaleFactor = position?.scaleFactor ?? CGFloat(settings.defaultScaleFactor)
            session.zoomMode = position?.zoomMode ?? (settings.defaultAutoScales ? .automatic : .manual)
            if let position, let pagePoint = position.pagePoint {
                let initial = HotReloadViewportSnapshot(
                    pageIndex: max(0, min(position.pageIndex, max(0, document.pageCount - 1))),
                    pagePoint: pagePoint,
                    scaleFactor: position.scaleFactor,
                    zoomMode: position.zoomMode
                )
                viewports = (initial, nil)
            }
        }
        session.currentPageIndex = max(0, min(session.currentPageIndex, max(0, document.pageCount - 1)))
        session.isLocked = document.isLocked
        session.documentGeneration &+= 1
        session.selectedAnnotationID = nil
        session.searchHits = []
        session.activeSearchHitIndex = nil
        session.isIndexingSearch = true
        noteIDs.removeAll()
        refreshAnnotationRecords()
        session.rebuildOutline(from: document)
        if reloading { session.lastReloadDate = .now }
        controller?.replacePDF(document, restoring: viewports)
        prepareDocumentServices(resolved: resolved, fingerprint: fingerprint)
        if isWatchingSettings, watcherNeedsNewPath { updateWatcher() }
    }

    private var allAnnotations: [PDFAnnotation] {
        (0..<pdf.pageCount).flatMap { pdf.page(at: $0)?.annotations ?? [] }
    }

    private var skimNoteProperties: [[String: Any]] {
        allAnnotations.filter(\.isSkimNote).map(\.skimNoteProperties)
    }

    private func annotationRecord(_ annotation: PDFAnnotation, id: UUID, pageIndex: Int, subtype: String) -> AnnotationRecord {
        AnnotationRecord(id: id, pageIndex: pageIndex, subtype: subtype, contents: annotation.contents ?? "",
                         bounds: annotation.bounds, colorHex: NotesExporter.hexString(from: annotation.color),
                         lineWidth: annotation.border?.lineWidth ?? 1,
                         modificationDate: annotation.modificationDate ?? .distantPast)
    }

    private func refreshAnnotationRecords() {
        var ids: [ObjectIdentifier: UUID] = [:]
        var objects: [UUID: PDFAnnotation] = [:]
        let records = (0..<pdf.pageCount).flatMap { pageIndex -> [AnnotationRecord] in
            (pdf.page(at: pageIndex)?.annotations ?? []).compactMap { annotation in
                guard let subtype = annotation.type?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                      subtype != "Link", subtype != "Widget", subtype != "Popup" else { return nil }
                let key = ObjectIdentifier(annotation)
                let id = noteIDs[key] ?? UUID()
                ids[key] = id
                objects[id] = annotation
                return annotationRecord(annotation, id: id, pageIndex: pageIndex, subtype: subtype)
            }
        }
        noteIDs = ids
        notesByID = objects
        session.annotations = records
        if let id = session.selectedAnnotationID, objects[id] == nil { session.selectedAnnotationID = nil }
    }

    private func prepareDocumentServices(resolved: URL, fingerprint: DocumentFingerprint?) {
        let previous = indexTask
        previous?.cancel()
        session.syncBackend = .none
        session.syncFilePath = nil
        indexTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await thumbnails.configure(pdfURL: resolved)
            guard !Task.isCancelled else { return }
            contentsController?.refreshThumbnails()
            guard let texts = await loadPageTexts(resolved: resolved, fingerprint: fingerprint), !Task.isCancelled else { return }
            await search.index(pageTexts: texts)
            guard !Task.isCancelled else { return }
            let loaded = await sync.load(forPDF: resolved)
            guard !Task.isCancelled else { return }
            await sync.setPageTexts(texts)
            guard !Task.isCancelled else { return }
            session.syncBackend = loaded.backend
            session.syncFilePath = loaded.syncFilePath
            session.isIndexingSearch = false
            contentsController?.refreshSearch()
            _ = await Task.detached(priority: .utility) {
                malloc_zone_pressure_relief(nil, 0)
            }.value
        }
    }

    private func loadPageTexts(resolved: URL, fingerprint: DocumentFingerprint?) async -> [String]? {
        let expectedCount = pdf.pageCount
        let isLocked = pdf.isLocked
        let diskCacheEnabled = ReadingSettings.shared.diskCacheEnabled
        let cache = DocumentDiskCache.shared
        if let fingerprint, !isLocked,
           let cached = await cache.loadPageTexts(for: fingerprint), cached.count == expectedCount {
            return cached
        }
        let texts = await Task.detached(priority: .utility) {
            Self.extractPageTextsOffMain(from: resolved, expectedCount: expectedCount)
        }.value
        guard let texts, !Task.isCancelled else { return nil }
        if let fingerprint, !isLocked, diskCacheEnabled {
            await cache.savePageTexts(texts, for: fingerprint)
        }
        return texts
    }

    nonisolated private static func extractPageTextsOffMain(from url: URL, expectedCount: Int) -> [String]? {
        var texts: [String] = []
        texts.reserveCapacity(expectedCount)
        let chunkSize = 12
        var start = 0
        while start < expectedCount {
            if Task.isCancelled { return nil }
            let end = min(start + chunkSize, expectedCount)
            let chunkOK: Bool = autoreleasepool {
                guard let backgroundDoc = PDFKit.PDFDocument(url: url), backgroundDoc.pageCount == expectedCount else {
                    return false
                }
                for index in start..<end {
                    if Task.isCancelled { return false }
                    autoreleasepool {
                        texts.append(backgroundDoc.page(at: index)?.string ?? "")
                    }
                }
                return true
            }
            guard chunkOK else { return nil }
            start = end
        }
        return texts
    }

    private func observeAutoReload() {
        isWatchingSettings = true
        withObservationTracking { updateWatcher() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isWatchingSettings else { return }
                self.observeAutoReload()
            }
        }
    }

    private func updateWatcher() {
        let url = ReadingSettings.shared.autoReloadEnabled ? resolvedURL : nil
        watchTask?.cancel()
        watchTask = Task { [reload, weak self] in
            guard !Task.isCancelled else { return }
            if let url {
                await reload.startWatching(url: url) { [weak self] in self?.performHotReload() }
            } else {
                await reload.stopWatching()
            }
        }
    }
}
