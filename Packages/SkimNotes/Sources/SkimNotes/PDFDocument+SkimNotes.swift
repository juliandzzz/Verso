//
//  PDFDocument+SkimNotes.swift
//  SkimNotes
//
//  Extensions on PDFDocument for Skim notes integration.
//

import AppKit
import PDFKit

extension PDFDocument {

    @discardableResult
    public func addSkimNotes(withProperties noteDicts: [[String: Any]]) -> [PDFAnnotation] {
        guard self.pageCount > 0 else { return [] }
        var addedNotes = [PDFAnnotation]()

        for dict in noteDicts {
            var pageIndex = (dict[SKNPDFAnnotationPageIndexKey] as? NSNumber)?.intValue ?? 0
            if pageIndex < 0 || pageIndex >= self.pageCount {
                pageIndex = max(0, min(pageIndex, self.pageCount - 1))
            }
            guard let page = self.page(at: pageIndex) else { continue }
            let annotation = PDFAnnotation(skimNoteWithProperties: dict)
            page.addAnnotation(annotation)
            addedNotes.append(annotation)
        }
        return addedNotes
    }

    public static func resolvePDFURL(for url: URL) -> URL {
        if url.pathExtension.caseInsensitiveCompare("pdfd") == .orderedSame {
            let fm = FileManager.default
            let baseName = url.deletingPathExtension().lastPathComponent
            let direct = url.appendingPathComponent("\(baseName).pdf")
            if fm.fileExists(atPath: direct.path(percentEncoded: false)) {
                return direct
            }
            if let subpaths = try? fm.subpathsOfDirectory(atPath: url.path(percentEncoded: false)) {
                for sub in subpaths where sub.lowercased().hasSuffix(".pdf") {
                    return url.appendingPathComponent(sub)
                }
            }
        }
        return url
    }
}
