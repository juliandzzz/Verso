import AppKit
import Foundation
import PDFKit

public enum NotesExportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown, json, plainText

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .json: "json"
        case .plainText: "txt"
        }
    }

    public var displayName: String {
        switch self {
        case .markdown: "Markdown"
        case .json: "JSON"
        case .plainText: "Plain Text"
        }
    }
}

public enum NotesExporter {
    public static func export(
        annotations: [AnnotationRecord], documentTitle: String, format: NotesExportFormat
    ) throws -> Data {
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(JSONDocument(documentTitle: documentTitle, annotations: annotations.map(JSONRecord.init)))
        case .markdown, .plainText:
            return Data(renderText(annotations, title: documentTitle, markdown: format == .markdown).utf8)
        }
    }

    @MainActor
    public static func exportEmbeddedPDF(from document: PDFDocument, to url: URL) throws {
        guard document.pageCount > 0,
              let data = document.dataRepresentation(options: [PDFDocumentWriteOption.burnInAnnotationsOption: true]),
              !data.isEmpty,
              let exported = PDFDocument(data: data), !exported.isLocked,
              exported.pageCount == document.pageCount, exported.page(at: exported.pageCount - 1) != nil
        else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        try data.write(to: url, options: .atomic)
    }

    @MainActor
    public static func extractRecords(from document: PDFDocument) -> [AnnotationRecord] {
        var records: [AnnotationRecord] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations {
                guard let type = annotation.type else { continue }
                let subtype = type.hasPrefix("/") ? String(type.dropFirst()) : type
                // PDFKit adds a Popup for text notes; it is not a second note.
                guard subtype != "Popup", subtype != "Link", subtype != "Widget" else { continue }
                records.append(AnnotationRecord(
                    pageIndex: pageIndex,
                    subtype: subtype,
                    contents: annotation.contents ?? "",
                    bounds: annotation.bounds,
                    colorHex: hexString(from: annotation.color),
                    lineWidth: annotation.border?.lineWidth ?? 1.5,
                    modificationDate: annotation.modificationDate ?? Date(timeIntervalSince1970: 0)
                ))
            }
        }
        return records
    }

    public static func hexString(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ component: CGFloat) -> Int {
            Int((min(max(component, 0), 1) * 255).rounded())
        }
        let hex = String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
        let alpha = byte(rgb.alphaComponent)
        return alpha == 255 ? hex : hex + String(format: "%02X", alpha)
    }

    public static func color(fromHex hex: String) -> NSColor {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.first == "#" ? trimmed.dropFirst() : trimmed[...]
        let hasAlpha = digits.utf8.count == 8
        guard (digits.utf8.count == 6 || hasAlpha),
              digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(digits, radix: 16)
        else { return .black }
        let rgba = hasAlpha ? value : (value << 8) | 0xFF
        func component(_ shift: Int) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
        return NSColor(srgbRed: component(24), green: component(16), blue: component(8), alpha: component(0))
    }

    private static func renderText(_ annotations: [AnnotationRecord], title: String, markdown: Bool) -> String {
        let grouped = Dictionary(grouping: annotations) { $0.pageIndex }
        let singleLineTitle = title.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        var lines = [markdown ? "# \(escapeMarkdown(singleLineTitle))" : singleLineTitle]
        for pageIndex in grouped.keys.sorted() {
            lines.append(contentsOf: ["", "\(markdown ? "## " : "")Page \(pageIndex + 1)", ""])
            for note in grouped[pageIndex, default: []] {
                let subtype = markdown ? "**\(escapeMarkdown(note.subtype))**" : note.subtype
                let body = note.contents.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else {
                    lines.append("- \(subtype)")
                    continue
                }
                let bodyLines = body.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
                let rendered = markdown ? bodyLines.map { escapeMarkdown(String($0)) } : bodyLines.map(String.init)
                lines.append("- \(subtype): \(rendered.joined(separator: "\n  "))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escapeMarkdown(_ text: String) -> String {
        let punctuation: Set<Character> = ["\\", "`", "*", "_", "{", "}", "[", "]", "<", ">", "#", "~", "|"]
        return text.reduce(into: "") { result, character in
            if punctuation.contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    private struct JSONDocument: Encodable {
        let documentTitle: String
        let annotations: [JSONRecord]
    }

    private struct JSONRecord: Encodable {
        let id: UUID
        let pageIndex: Int
        let subtype: String
        let contents: String
        let bounds: CGRect
        let colorHex: String
        let lineWidth: CGFloat
        let modificationDate: Date

        init(_ record: AnnotationRecord) {
            id = record.id
            pageIndex = record.pageIndex
            subtype = record.subtype
            contents = record.contents
            bounds = record.bounds
            colorHex = record.colorHex
            lineWidth = record.lineWidth
            modificationDate = record.modificationDate
        }
    }
}
