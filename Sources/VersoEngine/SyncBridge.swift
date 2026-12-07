import CVersoCore
import Foundation
import OSLog

public actor SyncBridge {
    public struct InverseLocation: Sendable, Equatable {
        public let filePath: String
        public let line: Int

        public init(filePath: String, line: Int) {
            self.filePath = filePath
            self.line = line
        }
    }

    public struct ForwardLocation: Sendable, Equatable {
        public let pageIndex: Int
        public let point: CGPoint

        public init(pageIndex: Int, point: CGPoint) {
            self.pageIndex = pageIndex
            self.point = point
        }
    }

    private static let logger = Logger(subsystem: "Verso", category: "SyncBridge")
    private var engine: OpaquePointer?
    private var indexedPageCount = 0

    public init() {}

    isolated deinit {
        verso_sync_engine_free(engine)
    }

    public func load(forPDF url: URL) -> (backend: SyncBackendKind, syncFilePath: String?) {
        verso_sync_engine_free(engine)
        engine = nil
        indexedPageCount = 0
        guard url.isFileURL,
              let replacement = url.path(percentEncoded: false).withCString({ verso_sync_engine_new($0) })
        else { return (.none, nil) }

        engine = replacement
        let backend: SyncBackendKind = verso_sync_engine_is_typst(replacement) ? .typst : .synctex
        let path = verso_sync_engine_get_sync_file(replacement).map { String(cString: $0) }
        return (backend, path)
    }

    public func setPageTexts(_ texts: [String]) {
        guard let engine else { return }
        // Unlike search locations, the setter takes a zero-based array index.
        for pageIndex in 0..<max(indexedPageCount, texts.count) {
            let text = pageIndex < texts.count ? texts[pageIndex] : ""
            text.replacingOccurrences(of: "\0", with: " ").withCString {
                verso_sync_engine_set_page_text(engine, UInt32(pageIndex), $0)
            }
        }
        indexedPageCount = texts.count
    }

    public func inverseSearch(
        pageIndex: Int, point: CGPoint, totalPages: Int, clickedText: String?
    ) -> InverseLocation? {
        guard let engine, pageIndex >= 0, pageIndex < totalPages,
              let pageCount = UInt32(exactly: totalPages)
        else { return nil }
        let x = Float(point.x)
        let y = Float(point.y)
        guard x.isFinite, y.isFinite else { return nil }

        func find(_ text: UnsafePointer<CChar>?) -> InverseLocation? {
            var file: UnsafePointer<CChar>?
            var line: Int32 = 0
            let found = verso_sync_engine_find_file(engine, UInt32(pageIndex + 1), x, y, pageCount, text, &file, &line)
            guard found, let file, line > 0 else { return nil }
            return InverseLocation(filePath: String(cString: file), line: Int(line))
        }
        guard let clickedText else { return find(nil) }
        return clickedText.replacingOccurrences(of: "\0", with: " ").withCString(find)
    }

    public func forwardSearch(filePath: String, line: Int, totalPages: Int) -> ForwardLocation? {
        guard let engine, !filePath.utf8.contains(0), line > 0, let sourceLine = Int32(exactly: line),
              totalPages > 0, let pageCount = UInt32(exactly: totalPages)
        else { return nil }
        var page: UInt32 = 0
        var x: Float = 0
        var y: Float = 0
        let found = filePath.withCString {
            verso_sync_engine_find_page(engine, $0, sourceLine, pageCount, &page, &x, &y)
        }
        guard found, page > 0, page <= pageCount, x.isFinite, y.isFinite else { return nil }
        return ForwardLocation(pageIndex: Int(page - 1), point: CGPoint(x: CGFloat(x), y: CGFloat(y)))
    }

    public static func openInEditor(
        filePath: String, line: Int, preset: SyncEditorPreset, customExecutable: String, customArguments: String
    ) {
        let custom = preset == .custom
        let executable = custom && !customExecutable.isEmpty ? customExecutable : (preset.resolvedExecutablePath ?? preset.defaultExecutable)
        let template = custom && !customArguments.isEmpty ? customArguments : preset.defaultArgumentsTemplate
        guard line > 0, !filePath.isEmpty, !filePath.utf8.contains(0),
              let tokens = argumentTokens(template)
        else { return }

        let process = Process()
        let executablePath = (executable as NSString).expandingTildeInPath
        let executableURL = URL(fileURLWithPath: executablePath)
        let manager = FileManager.default
        let arguments = tokens.map {
            $0.replacingOccurrences(of: "%line", with: String(line))
                .replacingOccurrences(of: "%file", with: URL(fileURLWithPath: filePath).path(percentEncoded: false))
        }
        if executablePath.contains("/"), manager.isExecutableFile(atPath: executableURL.path) {
            process.executableURL = executableURL
            process.arguments = arguments
        } else {
            guard !custom || !executablePath.contains("/") else {
                logger.error("Custom editor path is not executable")
                return
            }
            let command = executableURL.lastPathComponent
            guard !command.isEmpty, !command.contains("="), !command.utf8.contains(0) else { return }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["--", command] + arguments
        }
        do {
            try process.run()
        } catch {
            logger.error("Could not start editor: \(error.localizedDescription)")
        }
    }

    // Tokenize only the configured template, not the values inserted into the arguments.
    private static func argumentTokens(_ template: String) -> [String]? {
        var tokens: [String] = []
        var token = ""
        var quote: Character?
        var escaped = false
        var started = false

        for character in template {
            if escaped {
                token.append(character)
                escaped = false
            } else if character == "\\", quote != "'" {
                escaped = true
                started = true
            } else if let activeQuote = quote {
                if character == activeQuote { quote = nil } else { token.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                started = true
            } else if character.isWhitespace {
                if started { tokens.append(token) }
                token = ""
                started = false
            } else {
                token.append(character)
                started = true
            }
        }
        guard quote == nil, !escaped, !template.utf8.contains(0) else { return nil }
        if started { tokens.append(token) }
        return tokens
    }
}
