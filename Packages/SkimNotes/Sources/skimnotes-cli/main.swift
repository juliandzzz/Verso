//
//  main.swift
//  skimnotes
//
//  Modern pure Swift 6 command-line client for SkimNotes.
//

import Foundation
import AppKit
import SkimNotes

private let versionStr = "SkimNotes command-line client, version 2.10.1 (Swift 6)"

private let usageStr = """
Usage:
 skimnotes get [-format skim|archive|plist|text|rtf] PDF_FILE [NOTES_FILE|-]
 skimnotes set [-s|-n] PDF_FILE [SKIM_FILE|-] [TEXT_FILE] [RTF_FILE]
 skimnotes remove PDF_FILE
 skimnotes test [-s|-n] PDF_FILE
 skimnotes convert [-s|-n] IN_PDF_FILE [OUT_PDF_FILE]
 skimnotes format archive|plist|text|rtf IN_SKIM_FILE|- [OUT_FILE|-]
 skimnotes offset DX DY IN_SKIM_FILE|- [OUT_SKIM_FILE|-]
 skimnotes agent [-xpc] [SERVER_NAME]
 skimnotes protocol [-xpc]
 skimnotes help [VERB]
 skimnotes version
"""

private let getHelpStr = """
skimnotes get: read Skim notes from a PDF
Usage: skimnotes get [-format skim|archive|plist|text|rtf] PDF_FILE [NOTES_FILE|-]

Reads Skim, Text, or RTF notes from extended attributes of PDF_FILE or the contents of PDF bundle PDF_FILE and writes to NOTES_FILE or standard output.
Uses notes file with same base name as PDF_FILE if NOTES_FILE is not provided.
Reads Skim notes when no format is provided.
"""

private let setHelpStr = """
skimnotes set: write Skim notes to a PDF
Usage: skimnotes set [-s|-n] PDF_FILE [SKIM_FILE|-] [TEXT_FILE] [RTF_FILE]

Writes notes to extended attributes of PDF_FILE or the contents of PDF bundle PDF_FILE from SKIM_FILE or standard input.
Uses notes file with same base name as PDF_FILE if SKIM_FILE is not provided.
Writes a default form for the text formats based on the contents of SKIM_FILE if TEXT_FILE and/or RTF_FILE are not provided.
Writes (non) syncable notes when the -s (-n) option is provided, defaults to syncable.
"""

private let removeHelpStr = """
skimnotes remove: delete Skim notes from a PDF
Usage: skimnotes remove PDF_FILE

Removes the Skim notes from the extended attributes of PDF_FILE or from the contents of PDF bundle PDF_FILE.
"""

private let testHelpStr = """
skimnotes test: Tests whether a PDF file has Skim notes
Usage: skimnotes test [-s|-n] PDF_FILE

Returns a zero (true) exit status when the extended attributes of PDF_FILE or the contents of PDF bundle PDF_FILE contain Skim notes, otherwise return 1 (false).
Tests only (non) syncable notes when the -s (-n) option is provided.
"""

private let convertHelpStr = """
skimnotes convert: convert between a PDF file and a PDF bundle
Usage: skimnotes convert [-s|-n] IN_PDF_FILE [OUT_PDF_FILE]

Converts a PDF file IN_PDF_FILE to a PDF bundle OUT_PDF_FILE or a PDF bundle IN_PDF_FILE to a PDF file OUT_PDF_FILE, or changes the syncability of the notes.
Uses a file with same base name but different extension as IN_PDF_FILE if OUT_PDF_FILE is not provided.
Writes (non) syncable notes when the -s (-n) option is provided, defaults to syncable.
"""

private let formatHelpStr = """
skimnotes format: formats Skim notes data as archive, plist, text, or RTF data
Usage: skimnotes format archive|plist|text|rtf IN_SKIM_FILE|- [OUT_FILE|-]

Format the notes data IN_SKIM_FILE or standard input to archive, plist, text, or RTF format and writes the result to OUT_FILE or standard output.
Writes back to a file with the same base name as IN_SKIM_FILE (or standard output) if OUT_FILE is not provided.
Archive and plist data can be used as the format for .skim files or attached to PDFs
"""

private let offsetHelpStr = """
skimnotes offsets: offsets all notes in a SKIM file by a fixed amount
Usage: skimnotes offset DX DY IN_SKIM_FILE|- [OUT_SKIM_FILE|-]

Offsets all notes in IN_SKIM_FILE or standard input by an amount (DX, DY) and writes the result to OUT_SKIM_FILE or standard output.
Writes back to IN_SKIM_FILE (or standard output) if OUT_SKIM_FILE is not provided.
"""

private let agentHelpStr = """
skimnotes agent: run the Skim Notes agent
Usage: skimnotes agent [-xpc] [SERVER_NAME]

Runs a Skim Notes agent server with server name SERVER_NAME, to which a Cocoa application can connect using DO.
Runs a XPC based agent when the -xpc option is provided.
When SERVER_NAME is not provided, a unique name is generated and returned on standard output.
The DO server conforms to the formal protocol returned by the protocol action.
"""

private let protocolHelpStr = """
skimnotes protocol: write the DO server protocol to standard output
Usage: skimnotes protocol [-xpc]

Write the DO server protocol for the agent to standard output.
Returns a protocol for a XPC connection when the -xpc option is provided.
"""

private let helpHelpStr = """
skimnotes help: get help on the skimnotes tool
Usage: skimnotes help [VERB]

Get help on the verb VERB.
"""

private let versionHelpStr = """
skimnotes version: get version of the skimnotes tool
Usage: skimnotes version

Get the version of the tool and exit.
"""

private let protocolStr = """
@protocol SKNAgentListenerProtocol
- (bycopy nullable NSData *)SkimNotesAtPath:(in bycopy NSString *)aFile;
- (bycopy nullable NSData *)RTFNotesAtPath:(in bycopy NSString *)aFile;
- (bycopy nullable NSData *)textNotesAtPath:(in bycopy NSString *)aFile encoding:(NSStringEncoding)encoding;
@end
"""

private let xpcProtocolStr = """
@protocol SKNXPCAgentListenerProtocol
- (void)readSkimNotesAtURL:(NSURL *)aURL reply:(void (^)(NSData * _Nullable))reply;
- (void)readRTFNotesAtURL:(NSURL *)aURL reply:(void (^)(NSData * _Nullable))reply;
- (void)readTextNotesAtURL:(NSURL *)aURL reply:(void (^)(NSString * _Nullable))reply;
@end
"""

private enum Action: Sendable {
    case get
    case set
    case remove
    case test
    case convert
    case format
    case offset
    case agent
    case `protocol`
    case version
    case help
    case unknown

    init(name: String) {
        switch name.lowercased() {
        case "get": self = .get
        case "set": self = .set
        case "remove": self = .remove
        case "test": self = .test
        case "convert": self = .convert
        case "format": self = .format
        case "offset": self = .offset
        case "agent": self = .agent
        case "protocol": self = .protocol
        case "version": self = .version
        case "help": self = .help
        default: self = .unknown
        }
    }
}

private enum OutputFormat: Sendable {
    case auto
    case skim
    case text
    case rtf
    case archive
    case plist

    init(string: String) {
        switch string.lowercased() {
        case "archive", "a": self = .archive
        case "plist", "p": self = .plist
        case "skim", "s": self = .skim
        case "text", "txt", "t": self = .text
        case "rtf", "r": self = .rtf
        default: self = .auto
        }
    }
}

private func normalizePath(_ path: String) -> String {
    if path == "-" {
        return path
    }
    if (path as NSString).isAbsolutePath {
        return (path as NSString).standardizingPath
    }
    let currentDir = FileManager.default.currentDirectoryPath
    let combined = (currentDir as NSString).appendingPathComponent(path)
    return (combined as NSString).standardizingPath
}

private func writeError() -> Never {
    FileHandle.standardError.write(Data("\(usageStr)\n\(versionStr)\n".utf8))
    exit(EXIT_FAILURE)
}

private func writeError(message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(EXIT_FAILURE)
}

@main
struct SkimNotesCLI: Sendable {
    static func main() {
        let args = CommandLine.arguments
        if args.count < 2 {
            writeError()
        }

        let action = Action(name: args[1])
        switch action {
        case .unknown:
            writeError()

        case .version:
            print(versionStr)
            exit(EXIT_SUCCESS)

        case .protocol:
            if args.count > 2 && args[2] == "-xpc" {
                print(xpcProtocolStr)
            } else {
                print(protocolStr)
            }
            exit(EXIT_SUCCESS)

        case .agent:
            print("SkimNotes agent is deprecated in modern macOS.")
            exit(EXIT_FAILURE)

        case .help:
            let helpVerb = args.count > 2 ? Action(name: args[2]) : .unknown
            switch helpVerb {
            case .unknown:
                print("\(usageStr)\n\(versionStr)")
            case .get:
                print(getHelpStr)
            case .set:
                print(setHelpStr)
            case .remove:
                print(removeHelpStr)
            case .test:
                print(testHelpStr)
            case .convert:
                print(convertHelpStr)
            case .format:
                print(formatHelpStr)
            case .offset:
                print(offsetHelpStr)
            case .agent:
                print(agentHelpStr)
            case .protocol:
                print(protocolHelpStr)
            case .version:
                print(versionHelpStr)
            case .help:
                print(helpHelpStr)
            }
            exit(EXIT_SUCCESS)

        case .get:
            handleGet(args: args)

        case .set:
            handleSet(args: args)

        case .remove:
            handleRemove(args: args)

        case .test:
            handleTest(args: args)

        case .convert:
            handleConvert(args: args)

        case .format:
            handleFormat(args: args)

        case .offset:
            handleOffset(args: args)
        }
    }

    // MARK: - Handlers

    private static func handleGet(args: [String]) {
        if args.count < 3 {
            writeError()
        }

        var format = OutputFormat.auto
        var offset = 2

        if args[2].lowercased() == "-format" {
            if args.count < 5 {
                writeError()
            }
            format = OutputFormat(string: args[3])
            offset = 4
        }

        let inPathRaw = normalizePath(args[offset])
        var inPath = inPathRaw
        if !inPath.lowercased().hasSuffix(".pdfd") && !inPath.lowercased().hasSuffix(".pdf") {
            inPath = (inPath as NSString).appendingPathExtension("pdf") ?? "\(inPath).pdf"
        }

        let isBundle = inPath.lowercased().hasSuffix(".pdfd")
        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: inPath, isDirectory: &isDir), isBundle == isDir.boolValue else {
            writeError(message: isBundle ? "PDF bundle does not exist" : "PDF file does not exist")
        }

        var outPath: String
        if args.count > offset + 1 {
            outPath = normalizePath(args[offset + 1])
        } else {
            let base = (inPath as NSString).deletingPathExtension
            let ext: String
            switch format {
            case .text:
                ext = "txt"
            case .rtf:
                ext = "rtf"
            default:
                ext = "skim"
            }
            outPath = (base as NSString).appendingPathExtension(ext) ?? "\(base).\(ext)"
        }

        if format == .auto {
            let ext = (outPath as NSString).pathExtension.lowercased()
            if ext == "rtf" {
                format = .rtf
            } else if ext == "txt" || ext == "text" {
                format = .text
            } else {
                format = .skim
            }
        }

        let inURL = URL(fileURLWithPath: inPath)
        var data = Data()

        switch format {
        case .skim:
            if let rawData = try? SkimNotesManager.readRawNotesData(fromURL: inURL) {
                data = rawData
            } else {
                let notes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
                if !notes.isEmpty, let serialized = try? SkimNotesManager.serializeNotes(notes) {
                    data = serialized
                }
            }

        case .text:
            if let textStr = try? SkimNotesManager.readTextNotes(fromURL: inURL), !textStr.isEmpty {
                data = Data(textStr.utf8)
            } else {
                let notes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
                if !notes.isEmpty {
                    let textStr = SkimNotesManager.textNotes(from: notes)
                    data = Data(textStr.utf8)
                }
            }

        case .rtf:
            if let rtfData = try? SkimNotesManager.readRTFNotes(fromURL: inURL), !rtfData.isEmpty {
                data = rtfData
            } else {
                let notes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
                if !notes.isEmpty, let rtf = SkimNotesManager.rtfNotes(from: notes) {
                    data = rtf
                }
            }

        case .archive:
            let notes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
            if !notes.isEmpty, let archived = try? SkimNotesManager.archiveNotes(notes) {
                data = archived
            }

        case .plist:
            let notes = (try? SkimNotesManager.readNotes(fromURL: inURL)) ?? []
            if !notes.isEmpty, let plist = try? SkimNotesManager.serializeNotes(notes) {
                data = plist
            }

        case .auto:
            break
        }

        if outPath == "-" {
            if !data.isEmpty {
                FileHandle.standardOutput.write(data)
            }
            exit(EXIT_SUCCESS)
        } else {
            if !data.isEmpty {
                do {
                    try data.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                    exit(EXIT_SUCCESS)
                } catch {
                    writeError(message: error.localizedDescription)
                }
            } else {
                if fm.fileExists(atPath: outPath, isDirectory: &isDir), !isDir.boolValue {
                    _ = try? fm.removeItem(atPath: outPath)
                }
                exit(EXIT_SUCCESS)
            }
        }
    }

    private static func handleSet(args: [String]) {
        if args.count < 3 {
            writeError()
        }

        var syncable = true
        var offset = 2

        if args[2] == "-s" || args[2] == "-n" {
            if args.count < 4 {
                writeError()
            }
            syncable = (args[2] == "-s")
            offset = 3
        }

        var inPath = normalizePath(args[offset])
        if !inPath.lowercased().hasSuffix(".pdfd") && !inPath.lowercased().hasSuffix(".pdf") {
            inPath = (inPath as NSString).appendingPathExtension("pdf") ?? "\(inPath).pdf"
        }

        let isBundle = inPath.lowercased().hasSuffix(".pdfd")
        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: inPath, isDirectory: &isDir), isBundle == isDir.boolValue else {
            writeError(message: isBundle ? "PDF bundle does not exist" : "PDF file does not exist")
        }

        var skimPath: String
        if args.count > offset + 1 {
            skimPath = normalizePath(args[offset + 1])
        } else {
            let base = (inPath as NSString).deletingPathExtension
            skimPath = (base as NSString).appendingPathExtension("skim") ?? "\(base).skim"
        }

        let data: Data
        if skimPath == "-" {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else {
            guard fm.fileExists(atPath: skimPath, isDirectory: &isDir), !isDir.boolValue else {
                writeError(message: "Notes file does not exist")
            }
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: skimPath))
            } catch {
                writeError(message: error.localizedDescription)
            }
        }

        var textNotes: String?
        var rtfData: Data?

        if args.count > offset + 2 {
            let out2 = normalizePath(args[offset + 2])
            let out3 = args.count > offset + 3 ? normalizePath(args[offset + 3]) : nil

            let ext2 = (out2 as NSString).pathExtension.lowercased()
            let ext3 = out3 != nil ? ((out3! as NSString).pathExtension.lowercased()) : ""

            if ext2 == "txt" || ext2 == "text" {
                textNotes = try? String(contentsOfFile: out2, encoding: .utf8)
            } else if ext3 == "txt" || ext3 == "text", let out3 {
                textNotes = try? String(contentsOfFile: out3, encoding: .utf8)
            }

            if ext3 == "rtf", let out3 {
                rtfData = try? Data(contentsOf: URL(fileURLWithPath: out3))
            } else if ext2 == "rtf" {
                rtfData = try? Data(contentsOf: URL(fileURLWithPath: out2))
            }
        }

        let inURL = URL(fileURLWithPath: inPath)
        if data.isEmpty {
            do {
                try SkimNotesManager.removeNotes(fromURL: inURL)
                exit(EXIT_SUCCESS)
            } catch {
                writeError(message: error.localizedDescription)
            }
        } else {
            if textNotes == nil || rtfData == nil {
                if let notes = try? SkimNotesManager.deserializeNotes(from: data), !notes.isEmpty {
                    if textNotes == nil {
                        textNotes = SkimNotesManager.textNotes(from: notes)
                    }
                    if rtfData == nil {
                        rtfData = SkimNotesManager.rtfNotes(from: notes)
                    }
                }
            }
            do {
                try SkimNotesManager.writeNotesData(
                    data,
                    textNotes: textNotes,
                    richTextNotes: rtfData,
                    toURL: inURL,
                    syncable: syncable
                )
                exit(EXIT_SUCCESS)
            } catch {
                writeError(message: error.localizedDescription)
            }
        }
    }

    private static func handleRemove(args: [String]) {
        if args.count < 3 {
            writeError()
        }

        var inPath = normalizePath(args[2])
        if !inPath.lowercased().hasSuffix(".pdfd") && !inPath.lowercased().hasSuffix(".pdf") {
            inPath = (inPath as NSString).appendingPathExtension("pdf") ?? "\(inPath).pdf"
        }

        let isBundle = inPath.lowercased().hasSuffix(".pdfd")
        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: inPath, isDirectory: &isDir), isBundle == isDir.boolValue else {
            writeError(message: isBundle ? "PDF bundle does not exist" : "PDF file does not exist")
        }

        do {
            try SkimNotesManager.removeNotes(fromURL: URL(fileURLWithPath: inPath))
            exit(EXIT_SUCCESS)
        } catch {
            writeError(message: error.localizedDescription)
        }
    }

    private static func handleTest(args: [String]) {
        if args.count < 3 {
            writeError()
        }

        var syncable: Syncability = .any
        var offset = 2

        if args[2] == "-s" || args[2] == "-n" {
            if args.count < 4 {
                writeError()
            }
            syncable = (args[2] == "-s") ? .syncable : .nonSyncable
            offset = 3
        }

        var inPath = normalizePath(args[offset])
        if !inPath.lowercased().hasSuffix(".pdfd") && !inPath.lowercased().hasSuffix(".pdf") {
            inPath = (inPath as NSString).appendingPathExtension("pdf") ?? "\(inPath).pdf"
        }

        let has = SkimNotesManager.hasNotes(atURL: URL(fileURLWithPath: inPath), syncable: syncable)
        exit(has ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    private static func handleConvert(args: [String]) {
        if args.count < 3 {
            writeError()
        }

        var syncable = true
        var offset = 2

        if args[2] == "-s" || args[2] == "-n" {
            if args.count < 4 {
                writeError()
            }
            syncable = (args[2] == "-s")
            offset = 3
        }

        var inPath = normalizePath(args[offset])
        if !inPath.lowercased().hasSuffix(".pdfd") && !inPath.lowercased().hasSuffix(".pdf") {
            inPath = (inPath as NSString).appendingPathExtension("pdf") ?? "\(inPath).pdf"
        }

        let isBundle = inPath.lowercased().hasSuffix(".pdfd")
        let fm = FileManager.default
        var isDir: ObjCBool = false

        guard fm.fileExists(atPath: inPath, isDirectory: &isDir), isBundle == isDir.boolValue else {
            writeError(message: isBundle ? "PDF bundle does not exist" : "PDF file does not exist")
        }

        var outPath: String
        if args.count > offset + 1 {
            outPath = normalizePath(args[offset + 1])
        } else {
            let base = (inPath as NSString).deletingPathExtension
            outPath = (base as NSString).appendingPathExtension(isBundle ? "pdf" : "pdfd") ?? "\(base).\(isBundle ? "pdf" : "pdfd")"
        }

        let inURL = URL(fileURLWithPath: inPath)
        let outURL = URL(fileURLWithPath: outPath)

        if isBundle {
            // Bundle to PDF
            let baseName = (inPath as NSString).deletingPathExtension
            var pdfFilePath = (inPath as NSString).appendingPathComponent(((baseName as NSString).lastPathComponent as NSString).appendingPathExtension("pdf") ?? "")
            if !fm.fileExists(atPath: pdfFilePath) {
                if let subpaths = try? fm.subpathsOfDirectory(atPath: inPath),
                   let firstPDF = subpaths.first(where: { $0.lowercased().hasSuffix(".pdf") }) {
                    pdfFilePath = (inPath as NSString).appendingPathComponent(firstPDF)
                }
            }
            guard fm.fileExists(atPath: pdfFilePath) else {
                writeError(message: "Cannot find PDF inside bundle")
            }
            do {
                if fm.fileExists(atPath: outPath) {
                    _ = try? fm.removeItem(atPath: outPath)
                }
                try fm.copyItem(atPath: pdfFilePath, toPath: outPath)
            } catch {
                writeError(message: error.localizedDescription)
            }
        } else if outPath.lowercased().hasSuffix(".pdfd") {
            // PDF to Bundle
            do {
                if !fm.fileExists(atPath: outPath) {
                    try fm.createDirectory(atPath: outPath, withIntermediateDirectories: false)
                }
                let bundleBase = ((outPath as NSString).lastPathComponent as NSString).deletingPathExtension
                let destPDF = (outPath as NSString).appendingPathComponent((bundleBase as NSString).appendingPathExtension("pdf") ?? "\(bundleBase).pdf")
                if fm.fileExists(atPath: destPDF) {
                    _ = try? fm.removeItem(atPath: destPDF)
                }
                try fm.copyItem(atPath: inPath, toPath: destPDF)
            } catch {
                writeError(message: error.localizedDescription)
            }
        } else if inPath != outPath {
            // PDF to PDF
            do {
                if fm.fileExists(atPath: outPath) {
                    _ = try? fm.removeItem(atPath: outPath)
                }
                try fm.copyItem(atPath: inPath, toPath: outPath)
            } catch {
                writeError(message: error.localizedDescription)
            }
        }

        // Copy notes
        if let notesData = try? SkimNotesManager.readRawNotesData(fromURL: inURL) {
            let textNotes = try? SkimNotesManager.readTextNotes(fromURL: inURL)
            let rtfNotes = try? SkimNotesManager.readRTFNotes(fromURL: inURL)
            do {
                try SkimNotesManager.writeNotesData(
                    notesData,
                    textNotes: textNotes,
                    richTextNotes: rtfNotes,
                    toURL: outURL,
                    syncable: syncable
                )
            } catch {
                writeError(message: error.localizedDescription)
            }
        }
        exit(EXIT_SUCCESS)
    }

    private static func handleFormat(args: [String]) {
        if args.count < 4 {
            writeError()
        }

        let format = OutputFormat(string: args[2])
        if format == .auto {
            writeError()
        }

        let inPathRaw = normalizePath(args[3])
        var inPath = inPathRaw
        let isStdIn = (inPath == "-")

        if !isStdIn && !inPath.lowercased().hasSuffix(".skim") {
            inPath = (inPath as NSString).appendingPathExtension("skim") ?? "\(inPath).skim"
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false

        if !isStdIn {
            guard fm.fileExists(atPath: inPath, isDirectory: &isDir), !isDir.boolValue else {
                writeError(message: "Skim file does not exist")
            }
        }

        var outPath: String
        if args.count > 4 {
            outPath = normalizePath(args[4])
        } else if isStdIn {
            outPath = "-"
        } else {
            let base = (inPath as NSString).deletingPathExtension
            let ext: String
            switch format {
            case .text:
                ext = "txt"
            case .rtf:
                ext = "rtf"
            default:
                ext = "skim"
            }
            outPath = (base as NSString).appendingPathExtension(ext) ?? "\(base).\(ext)"
        }

        let data: Data
        if isStdIn {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else {
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: inPath))
            } catch {
                writeError(message: error.localizedDescription)
            }
        }

        var outData = Data()
        switch format {
        case .skim:
            let notes = (try? SkimNotesManager.deserializeNotes(from: data)) ?? []
            outData = (try? SkimNotesManager.serializeNotes(notes)) ?? Data()

        case .text:
            let notes = (try? SkimNotesManager.deserializeNotes(from: data)) ?? []
            outData = Data(SkimNotesManager.textNotes(from: notes).utf8)

        case .rtf:
            let notes = (try? SkimNotesManager.deserializeNotes(from: data)) ?? []
            outData = SkimNotesManager.rtfNotes(from: notes) ?? Data()

        case .archive:
            if data.count > 8, let marker = String(data: data.prefix(100), encoding: .ascii), marker.contains("$archiver") {
                outData = data
            } else {
                let notes = (try? SkimNotesManager.deserializeNotes(from: data)) ?? []
                outData = (try? SkimNotesManager.archiveNotes(notes)) ?? Data()
            }

        case .plist:
            if data.count >= 8 && data.starts(with: "bplist00".utf8) {
                outData = data
            } else {
                let notes = (try? SkimNotesManager.deserializeNotes(from: data)) ?? []
                outData = (try? SkimNotesManager.serializeNotes(notes)) ?? Data()
            }

        case .auto:
            break
        }

        if outPath == "-" {
            if !outData.isEmpty {
                FileHandle.standardOutput.write(outData)
            }
            exit(EXIT_SUCCESS)
        } else {
            do {
                try outData.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                exit(EXIT_SUCCESS)
            } catch {
                writeError(message: error.localizedDescription)
            }
        }
    }

    private static func handleOffset(args: [String]) {
        if args.count < 5 {
            writeError()
        }

        guard let dx = Double(args[2]), let dy = Double(args[3]) else {
            writeError()
        }

        let inPathRaw = normalizePath(args[4])
        var inPath = inPathRaw
        let isStdIn = (inPath == "-")

        if !isStdIn && !inPath.lowercased().hasSuffix(".skim") {
            inPath = (inPath as NSString).appendingPathExtension("skim") ?? "\(inPath).skim"
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false

        if !isStdIn {
            guard fm.fileExists(atPath: inPath, isDirectory: &isDir), !isDir.boolValue else {
                writeError(message: "Skim file does not exist")
            }
        }

        var outPath: String
        if args.count > 5 {
            outPath = normalizePath(args[5])
        } else if isStdIn {
            outPath = "-"
        } else {
            outPath = inPath
        }

        let data: Data
        if isStdIn {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else {
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: inPath))
            } catch {
                writeError(message: error.localizedDescription)
            }
        }

        var inNotes: [[String: Any]]?
        var isPlist = false

        let allowedClasses: [AnyClass] = [
            NSArray.self, NSDictionary.self, NSString.self, NSNumber.self,
            NSData.self, NSDate.self, NSColor.self, NSFont.self,
            NSAttributedString.self, NSImage.self
        ]
        if let unarchived = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: allowedClasses, from: data) as? [[String: Any]] {
            inNotes = unarchived
            isPlist = false
        } else if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [[String: Any]] {
            inNotes = plist
            isPlist = true
        }

        guard let inNotes else {
            writeError(message: "Failed to deserialize notes from data")
        }

        let outNotes = SkimNotesManager.offsetNotes(inNotes, dx: dx, dy: dy)
        let outData: Data
        do {
            if isPlist {
                outData = try PropertyListSerialization.data(fromPropertyList: outNotes, format: .binary, options: 0)
            } else {
                outData = try NSKeyedArchiver.archivedData(withRootObject: outNotes, requiringSecureCoding: false)
            }
        } catch {
            writeError(message: error.localizedDescription)
        }

        if outPath == "-" {
            FileHandle.standardOutput.write(outData)
            exit(EXIT_SUCCESS)
        } else {
            do {
                try outData.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                exit(EXIT_SUCCESS)
            } catch {
                writeError(message: error.localizedDescription)
            }
        }
    }
}
