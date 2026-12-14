import AppKit
import Foundation
import Observation
import PDFKit

// MARK: - Core Value Types

public enum SidebarTab: Int, CaseIterable, Identifiable, Sendable {
    case outline = 0
    case thumbnails = 1
    case search = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .outline: return "Contents"
        case .thumbnails: return "Thumbnails"
        case .search: return "Search"
        }
    }

    public var symbolName: String {
        switch self {
        case .outline: return "list.bullet.indent"
        case .thumbnails: return "square.grid.2x2"
        case .search: return "magnifyingglass"
        }
    }
}

public enum PageLayoutMode: Int, CaseIterable, Identifiable, Sendable {
    case singlePageContinuous = 0
    case singlePage = 1
    case twoUpContinuous = 2
    case twoUp = 3

    public var id: Int { rawValue }

    public var pdfDisplayMode: PDFDisplayMode {
        switch self {
        case .singlePageContinuous: return .singlePageContinuous
        case .singlePage: return .singlePage
        case .twoUpContinuous: return .twoUpContinuous
        case .twoUp: return .twoUp
        }
    }

    public var title: String {
        switch self {
        case .singlePageContinuous: return "Single Page Continuous"
        case .singlePage: return "Single Page"
        case .twoUpContinuous: return "Two Pages Continuous"
        case .twoUp: return "Two Pages"
        }
    }
}

public enum CanvasTool: String, CaseIterable, Identifiable, Sendable {
    case textSelect
    case hand
    case highlight
    case underline
    case strikeOut
    case note
    case freeText
    case rectangle
    case circle
    case line
    case ink
    case snapshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .textSelect: return "Select Text"
        case .hand: return "Pan"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strikeOut: return "Strikethrough"
        case .note: return "Anchored Note"
        case .freeText: return "Text Box"
        case .rectangle: return "Rectangle"
        case .circle: return "Circle"
        case .line: return "Line"
        case .ink: return "Freehand Ink"
        case .snapshot: return "Snapshot Region"
        }
    }

    public var symbolName: String {
        switch self {
        case .textSelect: return "character.cursor.ibeam"
        case .hand: return "hand.draw"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        case .note: return "note.text"
        case .freeText: return "textbox"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .line: return "line.diagonal"
        case .ink: return "pencil.tip"
        case .snapshot: return "viewfinder"
        }
    }

    public var usesLineWidth: Bool {
        switch self {
        case .rectangle, .circle, .line, .ink: true
        default: false
        }
    }

    public var isMarkupTool: Bool {
        self != .textSelect && self != .hand && self != .snapshot
    }
}

public enum SyncBackendKind: String, Sendable {
    case none
    case synctex
    case typst
}

public struct SearchHitItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let utf16Offset: Int
    public let utf16Length: Int
    public let snippet: String

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        utf16Offset: Int,
        utf16Length: Int,
        snippet: String
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.utf16Offset = utf16Offset
        self.utf16Length = utf16Length
        self.snippet = snippet
    }
}

public struct OutlineNode: Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let pageIndex: Int?
    public let children: [OutlineNode]

    public init(id: UUID = UUID(), title: String, pageIndex: Int?, children: [OutlineNode] = []) {
        self.id = id
        self.title = title
        self.pageIndex = pageIndex
        self.children = children
    }
}

public struct AnnotationRecord: Identifiable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let subtype: String
    public let contents: String
    public let bounds: CGRect
    public let colorHex: String
    public let lineWidth: CGFloat
    public let modificationDate: Date

    public var tool: CanvasTool? {
        switch subtype {
        case "Highlight": .highlight
        case "Underline": .underline
        case "StrikeOut": .strikeOut
        case "Text": .note
        case "FreeText": .freeText
        case "Square": .rectangle
        case "Circle": .circle
        case "Line": .line
        case "Ink": .ink
        default: nil
        }
    }

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        subtype: String,
        contents: String,
        bounds: CGRect,
        colorHex: String,
        lineWidth: CGFloat = 1.5,
        modificationDate: Date = Date()
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.subtype = subtype
        self.contents = contents
        self.bounds = bounds
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.modificationDate = modificationDate
    }
}

public struct SyncPulseTarget: Equatable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let point: CGPoint

    public init(id: UUID = UUID(), pageIndex: Int, point: CGPoint) {
        self.id = id
        self.pageIndex = pageIndex
        self.point = point
    }
}

public enum ReadingZoomMode: String, Codable, Sendable {
    case automatic, width, page, manual
}

public struct HotReloadViewportSnapshot: Sendable {
    public let pageIndex: Int
    public let pagePoint: CGPoint
    public let scaleFactor: CGFloat
    public let zoomMode: ReadingZoomMode

    public init(pageIndex: Int, pagePoint: CGPoint, scaleFactor: CGFloat, zoomMode: ReadingZoomMode) {
        self.pageIndex = pageIndex
        self.pagePoint = pagePoint
        self.scaleFactor = scaleFactor
        self.zoomMode = zoomMode
    }
}

// MARK: - Single Source of Truth: DocumentSession

/// Observable per-document state tree replacing legacy KVO, NotificationCenter, and god controllers.
@Observable
@MainActor
public final class DocumentSession {
    // Document metadata
    public var fileURL: URL?
    public var displayTitle: String = "Untitled"
    public var pageCount: Int = 0
    public var documentGeneration: Int = 0
    public var outlineRoots: [OutlineNode] = []
    public var isLocked: Bool = false

    // Viewport state
    public var currentPageIndex: Int = 0
    public var scaleFactor: CGFloat = 1.0
    public var zoomMode: ReadingZoomMode = .automatic
    public var layoutMode: PageLayoutMode = .singlePageContinuous
    public var displaysAsBook: Bool = false
    public var paperTone: PaperTone = ReadingSettings.shared.paperTone
    public var isSplitPDFVisible: Bool = false
    public var isOverviewVisible: Bool = false
    public var isPresentationMode: Bool = false

    // Reading bar state
    public var isReadingBarActive: Bool = false
    public var readingBarPageIndex: Int = 0
    public var readingBarRect: CGRect = .zero

    // Chrome visibility
    public var activeSidebarTab: SidebarTab = .outline
    public var isMarkupBarVisible: Bool = false
    public var activeTool: CanvasTool = .textSelect
    public var activeColor: NSColor = .systemYellow
    public var activeLineWidth: CGFloat = 2.0

    // Annotations
    public var annotations: [AnnotationRecord] = []
    public var selectedAnnotationID: UUID?
    public var annotationFilterText: String = ""

    // Search
    public var searchQuery: String = ""
    public var searchCaseSensitive: Bool = false
    public var searchHits: [SearchHitItem] = []
    public var activeSearchHitIndex: Int? = nil
    public var isIndexingSearch: Bool = false

    // Sync & Hot reload
    public var syncBackend: SyncBackendKind = .none
    public var syncFilePath: String? = nil
    public var lastReloadDate: Date? = nil
    public var syncPulseTarget: SyncPulseTarget? = nil

    // Ephemeral navigation commands (incremented nonce avoids stale replay)
    public var pendingPageJump: (nonce: Int, pageIndex: Int)? = nil
    private var jumpNonce: Int = 0

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL {
            self.displayTitle = fileURL.lastPathComponent
        }
    }

    public func requestJump(toPage index: Int) {
        guard pageCount > 0 else { return }
        let clamped = max(0, min(index, pageCount - 1))
        jumpNonce &+= 1
        currentPageIndex = clamped
        pendingPageJump = (jumpNonce, clamped)
    }

    public func adjacentSearchHitIndex(backward: Bool) -> Int? {
        let count = searchHits.count
        guard count > 0 else { return nil }
        guard let index = activeSearchHitIndex else { return backward ? count - 1 : 0 }
        return (index + (backward ? count - 1 : 1)) % count
    }

    public var filteredAnnotations: [AnnotationRecord] {
        let trimmed = annotationFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return annotations }
        return annotations.filter {
            $0.contents.localizedCaseInsensitiveContains(trimmed) ||
            $0.subtype.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public var selectedAnnotation: AnnotationRecord? {
        guard let id = selectedAnnotationID else { return nil }
        return annotations.first { $0.id == id }
    }

    public func rebuildOutline(from document: PDFDocument) {
        guard let root = document.outlineRoot else {
            outlineRoots = []
            return
        }
        func convert(_ item: PDFOutline) -> OutlineNode {
            let pageIdx = item.destination?.page.map { document.index(for: $0) }
            let kids = (0..<item.numberOfChildren).compactMap { idx -> OutlineNode? in
                guard let child = item.child(at: idx) else { return nil }
                return convert(child)
            }
            return OutlineNode(
                title: item.label ?? "Untitled Section",
                pageIndex: pageIdx,
                children: kids
            )
        }
        outlineRoots = (0..<root.numberOfChildren).compactMap { idx in
            root.child(at: idx).map(convert)
        }
    }
}
