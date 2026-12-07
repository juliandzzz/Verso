//
//  SkimNotes.swift
//  SkimNotes
//
//  Modern pure Swift 6 SkimNotes manager.
//

import Foundation
import AppKit

public enum Syncability: Sendable {
    case any
    case syncable
    case nonSyncable
}

public enum SkimNotesError: Error, Sendable, CustomStringConvertible {
    case fileNotFound(URL)
    case invalidData
    case readFailed(String)
    case writeFailed(String)
    case serializationFailed(String)
    case deserializationFailed(String)

    public var description: String {
        switch self {
        case .fileNotFound(let url):
            return "File not found at: \(url.path)"
        case .invalidData:
            return "Invalid notes data"
        case .readFailed(let msg):
            return "Read failed: \(msg)"
        case .writeFailed(let msg):
            return "Write failed: \(msg)"
        case .serializationFailed(let msg):
            return "Serialization failed: \(msg)"
        case .deserializationFailed(let msg):
            return "Deserialization failed: \(msg)"
        }
    }
}

public struct SkimNotesManager: Sendable {
    public init() {}

    public static func deserializeNotes(from data: Data) throws(SkimNotesError) -> [[String: Any]] {
        if data.isEmpty {
            return []
        }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let notes = plist as? [[String: Any]] {
            return notes
        }
        let allowedClasses: [AnyClass] = [
            NSArray.self, NSDictionary.self, NSString.self, NSNumber.self,
            NSData.self, NSDate.self, NSColor.self, NSFont.self,
            NSAttributedString.self, NSImage.self
        ]
        if let unarchived = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: allowedClasses, from: data) as? [[String: Any]] {
            return unarchived
        }
        throw SkimNotesError.deserializationFailed("Failed to deserialize notes from data.")
    }

    public static func plistSafeNote(_ note: [String: Any]) -> [String: Any] {
        var dict = note
        for (key, val) in note {
            if let color = val as? NSColor {
                if let rgbColor = color.usingColorSpace(.sRGB) {
                    dict[key] = [
                        Double(rgbColor.redComponent),
                        Double(rgbColor.greenComponent),
                        Double(rgbColor.blueComponent),
                        Double(rgbColor.alphaComponent)
                    ]
                } else {
                    dict[key] = [
                        Double(color.whiteComponent),
                        Double(color.alphaComponent)
                    ]
                }
            } else if let font = val as? NSFont {
                dict.removeValue(forKey: key)
                dict["fontName"] = font.fontName
                dict["fontSize"] = Double(font.pointSize)
            } else if let attr = val as? NSAttributedString {
                if let data = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                    dict[key] = data
                } else {
                    dict[key] = attr.string
                }
            } else if let image = val as? NSImage {
                if let tiff = image.tiffRepresentation {
                    dict[key] = tiff
                }
            }
        }
        return dict
    }

    public static func serializeNotes(_ notes: [[String: Any]]) throws(SkimNotesError) -> Data {
        let plistNotes = notes.map { plistSafeNote($0) }
        do {
            return try PropertyListSerialization.data(fromPropertyList: plistNotes, format: .binary, options: 0)
        } catch {
            throw SkimNotesError.serializationFailed(error.localizedDescription)
        }
    }

    public static func archiveNotes(_ notes: [[String: Any]]) throws(SkimNotesError) -> Data {
        do {
            return try NSKeyedArchiver.archivedData(withRootObject: notes, requiringSecureCoding: false)
        } catch {
            throw SkimNotesError.serializationFailed(error.localizedDescription)
        }
    }

    public static func readNotes(fromURL url: URL) throws(SkimNotesError) -> [[String: Any]] {
        let ext = url.pathExtension.lowercased()
        if ext == "pdfd" {
            return try readNotesFromPDFBundle(at: url)
        } else if ext == "skim" {
            guard let data = try? Data(contentsOf: url) else {
                throw SkimNotesError.fileNotFound(url)
            }
            return try deserializeNotes(from: data)
        } else {
            let path = url.path(percentEncoded: false)
            var data = try ExtendedAttributes.get(name: SKIM_NOTES_KEY, atPath: path)
            if data == nil {
                data = try ExtendedAttributes.get(name: SKIM_NOTES_SYNCABLE_KEY, atPath: path)
            }
            guard let data, !data.isEmpty else {
                return []
            }
            return try deserializeNotes(from: data)
        }
    }

    public static func readRawNotesData(fromURL url: URL) throws(SkimNotesError) -> Data? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdfd" {
            return readRawNotesDataFromPDFBundle(at: url)
        } else if ext == "skim" {
            guard let data = try? Data(contentsOf: url) else {
                throw SkimNotesError.fileNotFound(url)
            }
            return data
        } else {
            let path = url.path(percentEncoded: false)
            var data = try ExtendedAttributes.get(name: SKIM_NOTES_KEY, atPath: path)
            if data == nil {
                data = try ExtendedAttributes.get(name: SKIM_NOTES_SYNCABLE_KEY, atPath: path)
            }
            return data
        }
    }

    public static func readTextNotes(fromURL url: URL) throws(SkimNotesError) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdfd" {
            return readTextNotesFromPDFBundle(at: url)
        } else {
            let path = url.path(percentEncoded: false)
            var data = try ExtendedAttributes.get(name: SKIM_TEXT_NOTES_KEY, atPath: path)
            if data == nil {
                data = try ExtendedAttributes.get(name: SKIM_TEXT_NOTES_SYNCABLE_KEY, atPath: path)
            }
            guard let data, !data.isEmpty else { return nil }
            if let str = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? String {
                return str
            }
            return String(data: data, encoding: .utf8)
        }
    }

    public static func readRTFNotes(fromURL url: URL) throws(SkimNotesError) -> Data? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdfd" {
            return readRTFNotesFromPDFBundle(at: url)
        } else {
            let path = url.path(percentEncoded: false)
            var data = try ExtendedAttributes.get(name: SKIM_RTF_NOTES_KEY, atPath: path)
            if data == nil {
                data = try ExtendedAttributes.get(name: SKIM_RTF_NOTES_SYNCABLE_KEY, atPath: path)
            }
            return data
        }
    }

    public static func writeNotes(
        _ notes: [[String: Any]],
        textNotes: String? = nil,
        richTextNotes: Data? = nil,
        toURL url: URL,
        syncable: Bool = true
    ) throws(SkimNotesError) {
        let data = try serializeNotes(notes)
        try writeNotesData(
            data,
            textNotes: textNotes,
            richTextNotes: richTextNotes,
            toURL: url,
            syncable: syncable
        )
    }

    public static func writeNotesData(
        _ notesData: Data,
        textNotes: String? = nil,
        richTextNotes: Data? = nil,
        toURL url: URL,
        syncable: Bool = true
    ) throws(SkimNotesError) {
        let ext = url.pathExtension.lowercased()
        if ext == "skim" {
            do {
                try notesData.write(to: url, options: .atomic)
            } catch {
                throw SkimNotesError.writeFailed("Failed to write .skim file: \(error.localizedDescription)")
            }
        } else if ext == "pdfd" {
            try writeNotesDataToPDFBundle(
                notesData,
                textNotes: textNotes,
                richTextNotes: richTextNotes,
                at: url
            )
        } else {
            let path = url.path(percentEncoded: false)
            // Remove previous extended attributes
            _ = try? ExtendedAttributes.remove(name: SKIM_NOTES_KEY, atPath: path)
            _ = try? ExtendedAttributes.remove(name: SKIM_NOTES_SYNCABLE_KEY, atPath: path)
            _ = try? ExtendedAttributes.remove(name: SKIM_TEXT_NOTES_KEY, atPath: path)
            _ = try? ExtendedAttributes.remove(name: SKIM_TEXT_NOTES_SYNCABLE_KEY, atPath: path)
            _ = try? ExtendedAttributes.remove(name: SKIM_RTF_NOTES_KEY, atPath: path)
            _ = try? ExtendedAttributes.remove(name: SKIM_RTF_NOTES_SYNCABLE_KEY, atPath: path)

            if !notesData.isEmpty {
                let targetNotesKey = syncable ? SKIM_NOTES_SYNCABLE_KEY : SKIM_NOTES_KEY
                try ExtendedAttributes.set(name: targetNotesKey, data: notesData, atPath: path)

                if let textNotes {
                    let targetTextKey = syncable ? SKIM_TEXT_NOTES_SYNCABLE_KEY : SKIM_TEXT_NOTES_KEY
                    let textData = (try? PropertyListSerialization.data(fromPropertyList: textNotes, format: .binary, options: 0)) ?? textNotes.data(using: .utf8)!
                    try ExtendedAttributes.set(name: targetTextKey, data: textData, atPath: path)
                }
                if let richTextNotes {
                    let targetRTFKey = syncable ? SKIM_RTF_NOTES_SYNCABLE_KEY : SKIM_RTF_NOTES_KEY
                    try ExtendedAttributes.set(name: targetRTFKey, data: richTextNotes, atPath: path)
                }
            }
        }
    }

    public static func removeNotes(fromURL url: URL) throws(SkimNotesError) {
        let fm = FileManager.default
        let path = url.path(percentEncoded: false)
        guard fm.fileExists(atPath: path) else {
            throw SkimNotesError.fileNotFound(url)
        }
        let ext = url.pathExtension.lowercased()
        if ext == "skim" {
            do {
                try fm.removeItem(at: url)
            } catch {
                throw SkimNotesError.writeFailed("Failed to remove .skim file: \(error.localizedDescription)")
            }
        } else if ext == "pdfd" {
            let baseName = url.deletingPathExtension().lastPathComponent
            let extensions = ["skim", "txt", "rtf", "fdf"]
            let candidates = [url, url.appendingPathComponent("Contents")]
            for dir in candidates {
                for ext in extensions {
                    let fileURL = dir.appendingPathComponent("\(baseName).\(ext)")
                    if fm.fileExists(atPath: fileURL.path(percentEncoded: false)) {
                        _ = try? fm.removeItem(at: fileURL)
                    }
                }
            }
            if let subpaths = try? fm.subpathsOfDirectory(atPath: path) {
                for subpath in subpaths {
                    let subExt = (subpath as NSString).pathExtension.lowercased()
                    if extensions.contains(subExt) {
                        let itemURL = url.appendingPathComponent(subpath)
                        _ = try? fm.removeItem(at: itemURL)
                    }
                }
            }
        } else {
            let keys = [
                SKIM_NOTES_KEY,
                SKIM_NOTES_SYNCABLE_KEY,
                SKIM_TEXT_NOTES_KEY,
                SKIM_TEXT_NOTES_SYNCABLE_KEY,
                SKIM_RTF_NOTES_KEY,
                SKIM_RTF_NOTES_SYNCABLE_KEY
            ]
            for key in keys {
                _ = try? ExtendedAttributes.remove(name: key, atPath: path)
            }
        }
    }

    public static func hasNotes(atURL url: URL, syncable: Syncability = .any) -> Bool {
        let fm = FileManager.default
        let path = url.path(percentEncoded: false)
        guard fm.fileExists(atPath: path) else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "pdfd" {
            if let subpaths = try? fm.subpathsOfDirectory(atPath: path) {
                return subpaths.contains { $0.lowercased().hasSuffix(".skim") }
            }
            return false
        } else if ext == "skim" {
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? NSNumber else { return false }
            return size.intValue > 0
        } else {
            guard let list = try? ExtendedAttributes.list(atPath: path) else { return false }
            switch syncable {
            case .syncable:
                return list.contains(SKIM_NOTES_SYNCABLE_KEY)
            case .nonSyncable:
                return list.contains(SKIM_NOTES_KEY)
            case .any:
                return list.contains(SKIM_NOTES_KEY) || list.contains(SKIM_NOTES_SYNCABLE_KEY)
            }
        }
    }

    public static func textNotes(from notes: [[String: Any]]) -> String {
        var result = ""
        for dict in notes {
            guard let type = dict["type"] as? String, type != "Widget" else {
                continue
            }
            let pageIndex: Int
            if let idx = dict["pageIndex"] as? Int {
                pageIndex = idx
            } else if let idxNum = dict["pageIndex"] as? NSNumber {
                pageIndex = idxNum.intValue
            } else {
                pageIndex = 0
            }

            let contents = dict["contents"] as? String ?? ""
            var textStr = ""
            if let text = dict["text"] {
                if let attrStr = text as? NSAttributedString {
                    textStr = attrStr.string
                } else if let str = text as? String {
                    textStr = str
                } else if let data = text as? Data {
                    if let attrStr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                        textStr = attrStr.string
                    }
                }
            }

            result += "* \(type), page \(pageIndex + 1)\n\n"
            if !contents.isEmpty {
                result += contents + " \n\n"
            }
            if !textStr.isEmpty {
                result += textStr + " \n\n"
            }
        }
        return result
    }

    public static func rtfNotes(from notes: [[String: Any]]) -> Data? {
        let attrString = NSMutableAttributedString()
        for dict in notes {
            guard let type = dict["type"] as? String, type != "Widget" else {
                continue
            }
            let pageIndex: Int
            if let idx = dict["pageIndex"] as? Int {
                pageIndex = idx
            } else if let idxNum = dict["pageIndex"] as? NSNumber {
                pageIndex = idxNum.intValue
            } else {
                pageIndex = 0
            }
            let header = "* \(type), page \(pageIndex + 1)\n\n"
            attrString.append(NSAttributedString(string: header))

            if let contents = dict["contents"] as? String, !contents.isEmpty {
                attrString.append(NSAttributedString(string: contents + " \n\n"))
            }
            if let text = dict["text"] {
                if let textAttr = text as? NSAttributedString {
                    attrString.append(textAttr)
                    attrString.append(NSAttributedString(string: " \n\n"))
                } else if let str = text as? String, !str.isEmpty {
                    attrString.append(NSAttributedString(string: str + " \n\n"))
                } else if let data = text as? Data {
                    if let textAttr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                        attrString.append(textAttr)
                        attrString.append(NSAttributedString(string: " \n\n"))
                    }
                }
            }
        }
        attrString.fixAttributes(in: NSRange(location: 0, length: attrString.length))
        return try? attrString.data(
            from: NSRange(location: 0, length: attrString.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    public static func offsetNotes(_ notes: [[String: Any]], dx: Double, dy: Double) -> [[String: Any]] {
        return notes.map { note in
            var updated = note
            if let boundsString = note["bounds"] as? String {
                var bounds = NSRectFromString(boundsString)
                bounds = bounds.offsetBy(dx: dx, dy: dy)
                updated["bounds"] = NSStringFromRect(bounds)
            }
            if let pointString = note["point"] as? String {
                var pt = NSPointFromString(pointString)
                pt.x += dx
                pt.y += dy
                updated["point"] = NSStringFromPoint(pt)
            }
            return updated
        }
    }

    private static func readNotesFromPDFBundle(at url: URL) throws(SkimNotesError) -> [[String: Any]] {
        guard let data = readRawNotesDataFromPDFBundle(at: url) else {
            return []
        }
        return try deserializeNotes(from: data)
    }

    private static func readRawNotesDataFromPDFBundle(at url: URL) -> Data? {
        let fm = FileManager.default
        let baseName = url.deletingPathExtension().lastPathComponent
        let candidates = [
            url.appendingPathComponent("\(baseName).skim"),
            url.appendingPathComponent("Contents/notes.skim"),
            url.appendingPathComponent("notes.skim"),
            url.appendingPathComponent("Contents").appendingPathComponent("\(baseName).skim")
        ]
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path(percentEncoded: false)),
               let data = try? Data(contentsOf: candidate) {
                return data
            }
        }
        if let subpaths = try? fm.subpathsOfDirectory(atPath: url.path(percentEncoded: false)) {
            for subpath in subpaths where subpath.lowercased().hasSuffix(".skim") {
                let candidate = url.appendingPathComponent(subpath)
                if let data = try? Data(contentsOf: candidate) {
                    return data
                }
            }
        }
        return nil
    }

    private static func readTextNotesFromPDFBundle(at url: URL) -> String? {
        let fm = FileManager.default
        let baseName = url.deletingPathExtension().lastPathComponent
        let candidates = [
            url.appendingPathComponent("\(baseName).txt"),
            url.appendingPathComponent("Contents/notes.txt"),
            url.appendingPathComponent("notes.txt"),
            url.appendingPathComponent("Contents").appendingPathComponent("\(baseName).txt")
        ]
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path(percentEncoded: false)),
               let str = try? String(contentsOf: candidate, encoding: .utf8) {
                return str
            }
        }
        if let subpaths = try? fm.subpathsOfDirectory(atPath: url.path(percentEncoded: false)) {
            for subpath in subpaths where subpath.lowercased().hasSuffix(".txt") {
                let candidate = url.appendingPathComponent(subpath)
                if let str = try? String(contentsOf: candidate, encoding: .utf8) {
                    return str
                }
            }
        }
        return nil
    }

    private static func readRTFNotesFromPDFBundle(at url: URL) -> Data? {
        let fm = FileManager.default
        let baseName = url.deletingPathExtension().lastPathComponent
        let candidates = [
            url.appendingPathComponent("\(baseName).rtf"),
            url.appendingPathComponent("Contents/notes.rtf"),
            url.appendingPathComponent("notes.rtf"),
            url.appendingPathComponent("Contents").appendingPathComponent("\(baseName).rtf")
        ]
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path(percentEncoded: false)),
               let data = try? Data(contentsOf: candidate) {
                return data
            }
        }
        if let subpaths = try? fm.subpathsOfDirectory(atPath: url.path(percentEncoded: false)) {
            for subpath in subpaths where subpath.lowercased().hasSuffix(".rtf") {
                let candidate = url.appendingPathComponent(subpath)
                if let data = try? Data(contentsOf: candidate) {
                    return data
                }
            }
        }
        return nil
    }

    private static func writeNotesDataToPDFBundle(
        _ notesData: Data,
        textNotes: String?,
        richTextNotes: Data?,
        at url: URL
    ) throws(SkimNotesError) {
        let fm = FileManager.default
        let baseName = url.deletingPathExtension().lastPathComponent
        let contentsDir = url.appendingPathComponent("Contents")
        let targetDir = fm.fileExists(atPath: contentsDir.path(percentEncoded: false)) ? contentsDir : url

        let skimURL = targetDir.appendingPathComponent("\(baseName).skim")
        do {
            try notesData.write(to: skimURL, options: .atomic)
            if let textNotes, let textData = textNotes.data(using: .utf8) {
                let txtURL = targetDir.appendingPathComponent("\(baseName).txt")
                try? textData.write(to: txtURL, options: .atomic)
            }
            if let richTextNotes {
                let rtfURL = targetDir.appendingPathComponent("\(baseName).rtf")
                try? richTextNotes.write(to: rtfURL, options: .atomic)
            }
        } catch {
            throw SkimNotesError.writeFailed("Failed to write to PDF bundle: \(error.localizedDescription)")
        }
    }
}
