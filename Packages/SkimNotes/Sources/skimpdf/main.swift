//
//  main.swift
//  skimpdf
//
//  Modern pure Swift 6 command-line tool for PDF and Skim notes manipulation.
//

import Foundation
import AppKit
import PDFKit
import SkimNotes

private let versionStr = "SkimPDF command-line tool, version 1.4 (Swift 6)"

private let usageStr = """
Usage:
 skimpdf embed [-o|-p|-d] IN_PDF_FILE [SKIM_FILE] [OUT_PDF_FILE]
 skimpdf unembed [-o|-p|-d] IN_PDF_FILE [OUT_PDF_FILE] [SKIM_FILE]
 skimpdf merge [-s] IN_PDF_FILE ... OUT_PDF_FILE
 skimpdf split [-s] IN_PDF_FILE [OUT_PDF_FILE ...]
 skimpdf help [VERB]
 skimpdf version
"""

private let embedHelpStr = """
skimpdf embed: embed Skim notes in a PDF as PDF annotations
Usage: skimpdf embed [-o|-p|-d] IN_PDF_FILE [SKIM_FILE] [OUT_PDF_FILE]

Embeds Skim notes into a PDF as standard PDF annotations.
If SKIM_FILE is omitted, reads Skim notes from IN_PDF_FILE (extended attributes or PDF bundle).
If OUT_PDF_FILE is omitted, overwrites IN_PDF_FILE.

Options:
  -o  Overwrite embedded notes (removes existing annotations before adding)
  -p  Preserve existing annotations (default)
  -d  Delete source notes after embedding
"""

private let unembedHelpStr = """
skimpdf unembed: converts annotations embedded in a PDF to Skim notes
Usage: skimpdf unembed [-o|-p|-d] IN_PDF_FILE [OUT_PDF_FILE] [SKIM_FILE]

Converts annotations embedded in IN_PDF_FILE to Skim notes.
If OUT_PDF_FILE is omitted, overwrites IN_PDF_FILE.
If SKIM_FILE is provided, writes Skim notes to SKIM_FILE instead of extended attributes.

Options:
  -o  Overwrite existing notes on destination
  -p  Preserve existing annotations in the PDF (do not remove them)
  -d  Delete embedded annotations from the PDF (default)
"""

private let mergeHelpStr = """
skimpdf merge: merges multiple PDF files with attached Skim notes
Usage: skimpdf merge [-s] IN_PDF_FILE ... OUT_PDF_FILE

Merges multiple PDF files into one, preserving and concatenating their pages and associated Skim notes.

Options:
  -s  Write syncable notes to extended attributes (default: syncable)
"""

private let splitHelpStr = """
skimpdf split: splits a PDF into individual pages, preserving Skim notes
Usage: skimpdf split [-s] IN_PDF_FILE [OUT_PDF_FILE ...]

Splits a PDF into individual pages or sections, preserving associated Skim notes for each page.
If no OUT_PDF_FILE is provided, outputs files named IN_PDF_FILE-1.pdf, IN_PDF_FILE-2.pdf, etc.

Options:
  -s  Write syncable notes to extended attributes (default: syncable)
"""

private let extractHelpStr = """
skimpdf extract: extracts part of a PDF with attached Skim notes
Usage: skimpdf extract [-s] IN_PDF_FILE [OUT_PDF_FILE] [-range START [LENGTH] | -page PAGE1... | -odd | -even]

Extracts pages from IN_PDF_FILE and attached Skim notes, and writes them to OUT_PDF_FILE.
Writes to IN_PDF_FILE when OUT_PDF_FILE is not provided.
"""

private let helpHelpStr = """
skimpdf help: get help on the skimpdf tool
Usage: skimpdf help [VERB]

Get help on the verb VERB.
"""

private let versionHelpStr = """
skimpdf version: get version of the skimpdf tool
Usage: skimpdf version

Prints version information and exits.
"""

private enum Action: Sendable {
    case unknown
    case embed
    case unembed
    case merge
    case split
    case extract
    case help
    case version

    init(name: String) {
        switch name.lowercased() {
        case "embed": self = .embed
        case "unembed": self = .unembed
        case "merge": self = .merge
        case "split": self = .split
        case "extract": self = .extract
        case "help": self = .help
        case "version": self = .version
        default: self = .unknown
        }
    }
}

@main
@MainActor
struct SkimPDFCLI {

    static func main() {
        let args = CommandLine.arguments
        guard args.count > 1 else {
            printErrorAndExit(usageStr + "\n" + versionStr)
        }

        let action = Action(name: args[1])

        switch action {
        case .unknown:
            printErrorAndExit(usageStr + "\n" + versionStr)

        case .version:
            printStdout(versionStr)
            exit(EXIT_SUCCESS)

        case .help:
            handleHelp(args: Array(args.dropFirst(2)))

        case .embed:
            handleEmbed(args: Array(args.dropFirst(2)))

        case .unembed:
            handleUnembed(args: Array(args.dropFirst(2)))

        case .merge:
            handleMerge(args: Array(args.dropFirst(2)))

        case .split:
            handleSplit(args: Array(args.dropFirst(2)))

        case .extract:
            handleExtract(args: Array(args.dropFirst(2)))
        }
    }

    // MARK: - Help

    private static func handleHelp(args: [String]) {
        let helpVerb = args.first ?? ""
        let helpAction = Action(name: helpVerb)

        switch helpAction {
        case .unknown:
            printStdout(usageStr + "\n\n" + versionStr)
        case .embed:
            printStdout(embedHelpStr)
        case .unembed:
            printStdout(unembedHelpStr)
        case .merge:
            printStdout(mergeHelpStr)
        case .split:
            printStdout(splitHelpStr)
        case .extract:
            printStdout(extractHelpStr)
        case .version:
            printStdout(versionHelpStr)
        case .help:
            printStdout(helpHelpStr)
        }
        exit(EXIT_SUCCESS)
    }

    // MARK: - Embed

    private static func handleEmbed(args: [String]) {
        var overwrite = false
        var preserve = false
        var deleteSource = false
        var nonOptions = [String]()

        for arg in args {
            if arg.hasPrefix("-") && arg.count > 1 && !arg.hasPrefix("--") {
                for char in arg.dropFirst() {
                    switch char {
                    case "o": overwrite = true
                    case "p": preserve = true
                    case "d": deleteSource = true
                    default:
                        printErrorAndExit("Unknown option: -\(char)\n\(usageStr)")
                    }
                }
            } else {
                nonOptions.append(arg)
            }
        }

        if preserve {
            overwrite = false
        }

        guard !nonOptions.isEmpty else {
            printErrorAndExit(usageStr + "\n" + versionStr)
        }

        let inPath = normalizePath(nonOptions[0])
        var skimPath: String? = nil
        var outPath: String = inPath

        if nonOptions.count == 2 {
            let second = nonOptions[1]
            if second.lowercased().hasSuffix(".skim") {
                skimPath = normalizePath(second)
                outPath = inPath
            } else {
                outPath = normalizePath(second)
            }
        } else if nonOptions.count >= 3 {
            skimPath = normalizePath(nonOptions[1])
            outPath = normalizePath(nonOptions[2])
        }

        let inURL = URL(fileURLWithPath: inPath)
        guard FileManager.default.fileExists(atPath: inPath) else {
            printErrorAndExit("PDF file does not exist")
        }

        let resolvedInURL = PDFDocument.resolvePDFURL(for: inURL)
        guard let doc = PDFDocument(url: resolvedInURL) else {
            printErrorAndExit("Cannot create PDF document")
        }

        if let permErr = validateDocument(doc, action: .embed) {
            printErrorAndExit(permErr)
        }

        // Read notes
        let notes: [[String: Any]]
        let sourceURL = skimPath != nil ? URL(fileURLWithPath: skimPath!) : inURL
        do {
            notes = try SkimNotesManager.readNotes(fromURL: sourceURL)
        } catch {
            printErrorAndExit("Failed to read Skim notes: \(error)")
        }

        // If overwrite is requested, remove existing annotations
        if overwrite {
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                for annotation in page.annotations {
                    if let popup = annotation.popup, popup.page != nil {
                        page.removeAnnotation(popup)
                    }
                    page.removeAnnotation(annotation)
                }
            }
        }

        // Add Skim notes as PDF annotations
        if !notes.isEmpty {
            doc.addSkimNotes(withProperties: notes)
        }

        // Write destination PDF
        let outURL = URL(fileURLWithPath: outPath)
        do {
            try writePDFDocument(doc, to: outURL)
        } catch {
            printErrorAndExit("Cannot write PDF document: \(error)")
        }

        // If -d flag, delete source notes after successful embedding
        if deleteSource {
            do {
                try SkimNotesManager.removeNotes(fromURL: sourceURL)
            } catch {
                printErrorAndExit("Failed to delete source notes: \(error)")
            }
        }

        exit(EXIT_SUCCESS)
    }

    // MARK: - Unembed

    private static func handleUnembed(args: [String]) {
        var overwrite = false
        var preserve = false
        var deleteAnnotations = true
        var nonOptions = [String]()

        for arg in args {
            if arg.hasPrefix("-") && arg.count > 1 && !arg.hasPrefix("--") {
                for char in arg.dropFirst() {
                    switch char {
                    case "o": overwrite = true
                    case "p": preserve = true
                    case "d": deleteAnnotations = true
                    default:
                        printErrorAndExit("Unknown option: -\(char)\n\(usageStr)")
                    }
                }
            } else {
                nonOptions.append(arg)
            }
        }

        if preserve {
            deleteAnnotations = false
        }

        guard !nonOptions.isEmpty else {
            printErrorAndExit(usageStr + "\n" + versionStr)
        }

        let inPath = normalizePath(nonOptions[0])
        var outPath: String = inPath
        var skimPath: String? = nil

        if nonOptions.count == 2 {
            let second = nonOptions[1]
            if second.lowercased().hasSuffix(".skim") {
                outPath = inPath
                skimPath = normalizePath(second)
            } else {
                outPath = normalizePath(second)
            }
        } else if nonOptions.count >= 3 {
            outPath = normalizePath(nonOptions[1])
            skimPath = normalizePath(nonOptions[2])
        }

        let inURL = URL(fileURLWithPath: inPath)
        guard FileManager.default.fileExists(atPath: inPath) else {
            printErrorAndExit("PDF file does not exist")
        }

        let resolvedInURL = PDFDocument.resolvePDFURL(for: inURL)
        guard let doc = PDFDocument(url: resolvedInURL) else {
            printErrorAndExit("Cannot create PDF document")
        }

        if let permErr = validateDocument(doc, action: .unembed) {
            printErrorAndExit(permErr)
        }

        let outURL = URL(fileURLWithPath: outPath)
        let targetNotesURL = skimPath != nil ? URL(fileURLWithPath: skimPath!) : outURL

        // Read existing notes unless overwrite is requested
        var allNotes = [[String: Any]]()
        if !overwrite {
            allNotes = (try? SkimNotesManager.readNotes(fromURL: targetNotesURL)) ?? []
        }

        let convertibleTypes: Set<String> = [
            SKNFreeTextString, SKNTextString, SKNStampString, SKNNoteString,
            SKNCircleString, SKNSquareString, SKNMarkUpString, SKNHighlightString,
            SKNUnderlineString, SKNStrikeOutString, SKNLineString, SKNInkString
        ]

        var extractedCount = 0
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let pageOrigin = page.bounds(for: .mediaBox).origin
            let annotations = page.annotations

            for annotation in annotations {
                var rawType = annotation.type ?? ""
                if rawType.hasPrefix("/") {
                    rawType = String(rawType.dropFirst())
                }
                guard convertibleTypes.contains(rawType) else { continue }

                var note = annotation.skimNoteProperties
                note[SKNPDFAnnotationPageIndexKey] = i

                if rawType == SKNTextString {
                    note[SKNPDFAnnotationTypeKey] = SKNNoteString
                    if let boundsStr = note[SKNPDFAnnotationBoundsKey] as? String {
                        var b = NSRectFromString(boundsStr)
                        b.origin.y = NSMaxY(b) - SKNPDFAnnotationNoteSize.height
                        b.size = SKNPDFAnnotationNoteSize
                        note[SKNPDFAnnotationBoundsKey] = NSStringFromRect(b)
                    }
                    if let contents = note[SKNPDFAnnotationContentsKey] as? String {
                        let r1 = contents.range(of: "\n")
                        let r2 = contents.range(of: "  ")
                        let r = minRange(r1, r2)
                        if let r, r.upperBound < contents.endIndex {
                            note[SKNPDFAnnotationContentsKey] = String(contents[..<r.lowerBound])
                            note[SKNPDFAnnotationTextKey] = NSAttributedString(string: String(contents[r.upperBound...]))
                        }
                    }
                } else if rawType == SKNStampString {
                    note[SKNPDFAnnotationTypeKey] = SKNNoteString
                    note[SKNPDFAnnotationDrawsImageKey] = true
                    if let contents = note[SKNPDFAnnotationContentsKey] as? String {
                        let r1 = contents.range(of: "\n")
                        let r2 = contents.range(of: "  ")
                        let r = minRange(r1, r2)
                        if let r, r.upperBound < contents.endIndex {
                            note[SKNPDFAnnotationContentsKey] = String(contents[..<r.lowerBound])
                            note[SKNPDFAnnotationTextKey] = NSAttributedString(string: String(contents[r.upperBound...]))
                        }
                    }
                }

                if pageOrigin != .zero {
                    if let boundsStr = note[SKNPDFAnnotationBoundsKey] as? String {
                        var b = NSRectFromString(boundsStr)
                        b.origin.x -= pageOrigin.x
                        b.origin.y -= pageOrigin.y
                        note[SKNPDFAnnotationBoundsKey] = NSStringFromRect(b)
                    }
                }

                allNotes.append(note)
                extractedCount += 1

                if deleteAnnotations {
                    if let popup = annotation.popup, popup.page != nil {
                        page.removeAnnotation(popup)
                    }
                    page.removeAnnotation(annotation)
                }
            }
        }

        // Write notes
        do {
            try SkimNotesManager.writeNotes(allNotes, toURL: targetNotesURL)
        } catch {
            printErrorAndExit("Failed to write Skim notes: \(error)")
        }

        // Write output PDF (if annotations deleted or outPath != inPath)
        do {
            try writePDFDocument(doc, to: outURL)
        } catch {
            printErrorAndExit("Cannot write PDF document: \(error)")
        }

        exit(EXIT_SUCCESS)
    }

    // MARK: - Merge

    private static func handleMerge(args: [String]) {
        var syncable = true
        var nonOptions = [String]()

        for arg in args {
            if arg == "-s" {
                syncable = true
            } else if arg == "-n" {
                syncable = false
            } else if arg.hasPrefix("-") {
                printErrorAndExit("Unknown option: \(arg)\n\(usageStr)")
            } else {
                nonOptions.append(arg)
            }
        }

        guard nonOptions.count >= 2 else {
            printErrorAndExit(usageStr + "\n" + versionStr)
        }

        let outPath = normalizePath(nonOptions.last!)
        let inPaths = nonOptions.dropLast().map { normalizePath($0) }

        let mergedDoc = PDFDocument()
        var allMergedNotes = [[String: Any]]()
        var currentOffset = 0

        for inPath in inPaths {
            guard FileManager.default.fileExists(atPath: inPath) else {
                printErrorAndExit("PDF file does not exist")
            }
            let inURL = URL(fileURLWithPath: inPath)
            let resolvedURL = PDFDocument.resolvePDFURL(for: inURL)
            guard let doc = PDFDocument(url: resolvedURL) else {
                printErrorAndExit("Cannot create PDF document")
            }
            if let permErr = validateDocument(doc, action: .merge) {
                printErrorAndExit(permErr)
            }

            let docNotes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []

            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                mergedDoc.insert(page, at: mergedDoc.pageCount)
            }

            for note in docNotes {
                var shiftedNote = note
                let origIndex = (note[SKNPDFAnnotationPageIndexKey] as? NSNumber)?.intValue ?? 0
                shiftedNote[SKNPDFAnnotationPageIndexKey] = origIndex + currentOffset
                allMergedNotes.append(shiftedNote)
            }

            currentOffset += doc.pageCount
        }

        let outURL = URL(fileURLWithPath: outPath)
        do {
            try writePDFDocument(mergedDoc, to: outURL)
            if !allMergedNotes.isEmpty {
                try SkimNotesManager.writeNotes(allMergedNotes, toURL: outURL, syncable: syncable)
            }
        } catch {
            printErrorAndExit("Cannot write PDF document: \(error)")
        }

        exit(EXIT_SUCCESS)
    }

    // MARK: - Split

    private static func handleSplit(args: [String]) {
        var syncable = true
        var nonOptions = [String]()
        var rangeStart: Int? = nil
        var rangeLength: Int? = nil
        var pagesList: [Int]? = nil
        var selectOdd = false
        var selectEven = false

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "-s" {
                syncable = true
            } else if arg == "-n" {
                syncable = false
            } else if arg == "-range" {
                idx += 1
                if idx < args.count, let s = Int(args[idx]) {
                    rangeStart = s
                    idx += 1
                    if idx < args.count, let l = Int(args[idx]) {
                        rangeLength = l
                    } else {
                        idx -= 1
                    }
                }
            } else if arg == "-page" {
                var pList = [Int]()
                idx += 1
                while idx < args.count, let p = Int(args[idx]) {
                    pList.append(p)
                    idx += 1
                }
                pagesList = pList
                idx -= 1
            } else if arg == "-odd" {
                selectOdd = true
            } else if arg == "-even" {
                selectEven = true
            } else if arg.hasPrefix("-") {
                printErrorAndExit("Unknown option: \(arg)\n\(usageStr)")
            } else {
                nonOptions.append(arg)
            }
            idx += 1
        }

        guard !nonOptions.isEmpty else {
            printErrorAndExit(usageStr + "\n" + versionStr)
        }

        let inPath = normalizePath(nonOptions[0])
        guard FileManager.default.fileExists(atPath: inPath) else {
            printErrorAndExit("PDF file does not exist")
        }

        let inURL = URL(fileURLWithPath: inPath)
        let resolvedInURL = PDFDocument.resolvePDFURL(for: inURL)
        guard let doc = PDFDocument(url: resolvedInURL) else {
            printErrorAndExit("Cannot create PDF document")
        }

        if let permErr = validateDocument(doc, action: .split) {
            printErrorAndExit(permErr)
        }

        let allNotes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
        let pageCount = doc.pageCount

        // Check if page selection is active
        let hasSelection = rangeStart != nil || pagesList != nil || selectOdd || selectEven
        if hasSelection {
            var selectedIndices = [Int]()
            if let start = rangeStart {
                var s = start
                if s < 0 { s += pageCount + 1 }
                let l = rangeLength ?? (pageCount - s + 1)
                if s > 0 && l > 0 {
                    for i in (s - 1)..<min(s - 1 + l, pageCount) {
                        selectedIndices.append(i)
                    }
                }
            } else if let plist = pagesList {
                for p in plist {
                    var pg = p
                    if pg < 0 { pg += pageCount + 1 }
                    if pg > 0 && pg <= pageCount {
                        selectedIndices.append(pg - 1)
                    }
                }
            } else if selectOdd {
                for i in stride(from: 0, to: pageCount, by: 2) {
                    selectedIndices.append(i)
                }
            } else if selectEven {
                for i in stride(from: 1, to: pageCount, by: 2) {
                    selectedIndices.append(i)
                }
            }

            guard !selectedIndices.isEmpty else {
                printErrorAndExit("Invalid page range")
            }

            let outPath = nonOptions.count > 1 ? normalizePath(nonOptions[1]) : inPath
            let outURL = URL(fileURLWithPath: outPath)

            let newDoc = PDFDocument()
            for originalIdx in selectedIndices {
                guard let page = doc.page(at: originalIdx) else { continue }
                newDoc.insert(page, at: newDoc.pageCount)
            }

            var extractedNotes = [[String: Any]]()
            for note in allNotes {
                let origIndex = (note[SKNPDFAnnotationPageIndexKey] as? NSNumber)?.intValue ?? 0
                if let newIdx = selectedIndices.firstIndex(of: origIndex) {
                    var noteCopy = note
                    noteCopy[SKNPDFAnnotationPageIndexKey] = newIdx
                    extractedNotes.append(noteCopy)
                }
            }

            do {
                try writePDFDocument(newDoc, to: outURL)
                if !extractedNotes.isEmpty {
                    try SkimNotesManager.writeNotes(extractedNotes, toURL: outURL, syncable: syncable)
                }
            } catch {
                printErrorAndExit("Cannot write PDF document: \(error)")
            }

            exit(EXIT_SUCCESS)
        }

        // Standard split into individual page PDFs
        var outPaths = [String]()
        if nonOptions.count > 1 {
            outPaths = nonOptions.dropFirst().map { normalizePath($0) }
        } else {
            let baseDir = inURL.deletingLastPathComponent().path(percentEncoded: false)
            let baseName = inURL.deletingPathExtension().lastPathComponent
            for p in 1...pageCount {
                outPaths.append("\(baseDir)/\(baseName)-\(p).pdf")
            }
        }

        for i in 0..<min(outPaths.count, pageCount) {
            let outURL = URL(fileURLWithPath: outPaths[i])
            let singleDoc = PDFDocument()
            if let page = doc.page(at: i) {
                singleDoc.insert(page, at: 0)
            }

            var pageNotes = [[String: Any]]()
            for note in allNotes {
                let pIdx = (note[SKNPDFAnnotationPageIndexKey] as? NSNumber)?.intValue ?? 0
                if pIdx == i {
                    var noteCopy = note
                    noteCopy[SKNPDFAnnotationPageIndexKey] = 0
                    pageNotes.append(noteCopy)
                }
            }

            do {
                try writePDFDocument(singleDoc, to: outURL)
                if !pageNotes.isEmpty {
                    try SkimNotesManager.writeNotes(pageNotes, toURL: outURL, syncable: syncable)
                }
            } catch {
                printErrorAndExit("Cannot write PDF document to \(outURL.path): \(error)")
            }
        }

        exit(EXIT_SUCCESS)
    }

    // MARK: - Extract (Alias / Compatibility)

    private static func handleExtract(args: [String]) {
        handleSplit(args: args)
    }

    // MARK: - Helpers

    private static func normalizePath(_ path: String) -> String {
        let url: URL
        if (path as NSString).isAbsolutePath {
            url = URL(fileURLWithPath: path)
        } else {
            let currentDir = FileManager.default.currentDirectoryPath
            url = URL(fileURLWithPath: currentDir).appendingPathComponent(path)
        }
        return url.standardizedFileURL.path(percentEncoded: false)
    }

    private static func validateDocument(_ doc: PDFDocument, action: Action) -> String? {
        if doc.isLocked {
            return "PDF does not have required permissions"
        }
        if !doc.allowsPrinting {
            return "PDF does not have required permissions"
        }
        switch action {
        case .embed, .unembed:
            if !doc.allowsCommenting {
                return "PDF does not have required permissions"
            }
        case .merge, .split, .extract:
            if !doc.allowsDocumentAssembly {
                return "PDF does not have required permissions"
            }
        default:
            break
        }
        return nil
    }

    private static func writePDFDocument(_ doc: PDFDocument, to url: URL) throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skimpdf.\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempDir)
        }
        let tempFileURL = tempDir.appendingPathComponent(url.lastPathComponent)
        guard doc.write(to: tempFileURL) else {
            throw SkimNotesError.writeFailed("Cannot write PDF document")
        }
        if fm.fileExists(atPath: url.path(percentEncoded: false)) {
            try? fm.removeItem(at: url)
        }
        try fm.moveItem(at: tempFileURL, to: url)
    }

    private static func minRange(_ r1: Range<String.Index>?, _ r2: Range<String.Index>?) -> Range<String.Index>? {
        guard let r1 else { return r2 }
        guard let r2 else { return r1 }
        return r1.lowerBound < r2.lowerBound ? r1 : r2
    }

    private static func printStdout(_ message: String) {
        let data = (message + "\n").data(using: .utf8)!
        FileHandle.standardOutput.write(data)
    }

    private static func printErrorAndExit(_ message: String) -> Never {
        let data = (message + "\n").data(using: .utf8)!
        FileHandle.standardError.write(data)
        exit(EXIT_FAILURE)
    }
}
