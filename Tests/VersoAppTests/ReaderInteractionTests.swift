import AppKit
import PDFKit
import SkimNotes
import SwiftUI
import Testing
import VersoCanvas
import VersoEngine
@testable import VersoApp

@MainActor
@Suite struct ReaderInteractionTests {
    @Test func noteTextSurvivesSelectionChangesAndUndo() throws {
        let document = VersoPDFDocument()
        let page = PDFPage()
        document.pdf.insert(page, at: 0)
        let note = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 20, height: 20), forType: .text, withProperties: nil)
        note.isSkimNote = true
        note.contents = "Original"
        page.addAnnotation(note)
        document.annotationsChanged(registeredUndo: false)
        let id = try #require(document.annotationID(for: note))
        document.session.selectedAnnotationID = id
        let undo = try #require(document.undoManager)
        undo.beginUndoGrouping()
        document.editAnnotation(note, at: \.contents, to: "New text", actionName: "Note Text")
        undo.endUndoGrouping()
        document.session.selectedAnnotationID = nil
        #expect(note.contents == "New text")
        document.session.selectedAnnotationID = id
        #expect(document.session.selectedAnnotation?.contents == "New text")
        undo.undo()
        #expect(document.session.selectedAnnotation?.contents == "Original")
        undo.redo()
        #expect(note.contents == "New text")
        #expect(document.session.selectedAnnotation?.id == id)
    }

    @Test func inspectorEditsTheSelectedNoteWithoutAnApplyStep() throws {
        let document = VersoPDFDocument()
        let page = PDFPage()
        document.pdf.insert(page, at: 0)
        let notes = ["First", "Second"].map { text in
            let note = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 20, height: 20), forType: .text, withProperties: nil)
            note.isSkimNote = true
            note.contents = text
            page.addAnnotation(note)
            return note
        }
        document.annotationsChanged(registeredUndo: false)
        document.session.selectedAnnotationID = document.annotationID(for: notes[0])
        let inspector = RightInspectorViewController(document: document)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = inspector.view
        inspector.view.layoutSubtreeIfNeeded()
        let editor = try #require(inspector.view.descendant(of: NSTextView.self))
        #expect(editor.string == "First")
        editor.insertText("Updated", replacementRange: NSRange(location: 0, length: 5))
        let table = try #require(inspector.view.descendant(of: NSTableView.self))
        #expect(table.numberOfRows == 3)
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        #expect(notes[0].contents == "Updated")
        #expect(document.session.selectedAnnotation?.contents == "Second")
        #expect(notes[1].contents == "Second")
    }

    @Test func tiledFramesKeepTheirDesktopAllocation() {
        let screen = NSRect(x: -1600, y: 0, width: 1600, height: 1000)
        #expect(ReaderSplitController.isTiled(NSRect(x: -1592, y: 8, width: 788, height: 984), in: screen))
        #expect(ReaderSplitController.isTiled(NSRect(x: -796, y: 504, width: 788, height: 488), in: screen))
        #expect(!ReaderSplitController.isTiled(NSRect(x: -1600, y: 200, width: 800, height: 600), in: screen))
    }

    @Test func panesUseOnlyAvailableSpaceAndReturnItOnClose() throws {
        let screen = try #require(NSScreen.main).visibleFrame
        let split = ReaderSplitController()
        let controllers = (0..<3).map { _ in NSViewController() }
        for controller in controllers { controller.view = NSView() }
        let canvas = PDFCanvasView()
        let document = PDFDocument()
        for i in 0..<6 { document.insert(PDFPage(), at: i) }
        canvas.setDocument(document)
        controllers[1].view = canvas
        let left = NSSplitViewItem(sidebarWithViewController: controllers[0])
        let center = NSSplitViewItem(viewController: controllers[1])
        let right = NSSplitViewItem(inspectorWithViewController: controllers[2])
        center.minimumThickness = 460
        for item in [left, right] {
            item.minimumThickness = 220
            item.maximumThickness = 330
            item.isCollapsed = true
        }
        for item in [left, center, right] { split.addSplitViewItem(item) }
        let window = NSWindow(contentViewController: split)
        window.setContentSize(NSSize(width: 760, height: 500))
        window.center()
        func layout() { window.contentView?.layoutSubtreeIfNeeded() }
        layout()
        let initial = window.frame
        let fullScale = canvas.scaleFactor
        #expect(fullScale > 0)
        if initial.minX - screen.minX >= 330 {
            split.toggleSidebar(nil)
            layout()
            #expect(window.frame.maxX == initial.maxX)
            #expect(controllers[1].view.frame.width == initial.width)
            #expect(abs(canvas.scaleFactor - fullScale) < 0.001)
            split.toggleSidebar(nil)
            layout()
            #expect(window.frame == initial)
        }
        window.setFrameOrigin(NSPoint(x: screen.minX + 60, y: initial.minY))
        let nearEdge = window.frame
        split.toggleSidebar(nil)
        layout()
        #expect(window.frame.minX == screen.minX)
        #expect(window.frame.maxX == nearEdge.maxX)
        let partialScale = canvas.scaleFactor
        #expect(partialScale < fullScale)
        #expect(abs(partialScale / fullScale - canvas.bounds.width / initial.width) < 0.001)
        split.toggleSidebar(nil)
        layout()
        #expect(window.frame == nearEdge)
        #expect(abs(canvas.scaleFactor - fullScale) < 0.001)
        window.setFrameOrigin(NSPoint(x: screen.maxX - initial.width, y: initial.minY))
        let flush = window.frame
        split.toggleInspector(nil)
        layout()
        #expect(window.frame == flush)
        #expect(!right.isCollapsed)
        #expect(canvas.scaleFactor < partialScale)
        #expect(canvas.zoomMode == .automatic)
        window.setFrameOrigin(NSPoint(x: screen.minX, y: initial.minY))
        split.toggleSidebar(nil)
        layout()
        #expect(!left.isCollapsed && right.isCollapsed)
        #expect(window.frame.width == initial.width)
    }

    @Test func viewMenuReflectsDocumentState() throws {
        let document = VersoPDFDocument()
        document.pdf.insert(PDFPage(), at: 0)
        document.session.pageCount = 1
        let session = document.session
        let reader = DocumentWindowController(pdfDocument: document)
        let win = try #require(reader.window)
        win.contentView?.layoutSubtreeIfNeeded()
        let tone = NSMenuItem(title: "Tone", action: #selector(DocumentWindowController.selectPaperTone(_:)), keyEquivalent: "")
        tone.representedObject = session.paperTone
        #expect(reader.validateMenuItem(tone))
        #expect(tone.state == .on)
        let mark = NSMenuItem(title: "Markup", action: #selector(DocumentWindowController.toggleMarkup(_:)), keyEquivalent: "")
        #expect(reader.validateMenuItem(mark))
        #expect(mark.title == "Show Markup Toolbar")
        reader.toggleMarkup(nil)
        #expect(reader.validateMenuItem(mark))
        #expect(mark.title == "Hide Markup Toolbar")
        reader.closeAuxiliaryWindows()
    }

    @Test func searchWrapsInBothDirectionsAndRevisitsSingleHit() {
        let session = DocumentSession()
        session.activeSidebarTab = .search
        session.searchQuery = "paper"
        let sidebar = LeftSidebarViewController(session: session, search: SearchEngine(), pipeline: ThumbnailPipeline())
        var visits: [Int] = []
        sidebar.onSearchHit = { visits.append($0.pageIndex) }
        sidebar.reloadDocument()
        sidebar.moveToMatch(backward: false)
        #expect(visits.isEmpty)
        session.searchHits = [2, 4].map { SearchHitItem(pageIndex: $0, utf16Offset: 0, utf16Length: 5, snippet: "paper") }
        sidebar.reloadDocument()
        sidebar.moveToMatch(backward: true)
        sidebar.moveToMatch(backward: false)
        sidebar.moveToMatch(backward: true)
        #expect(visits == [4, 2, 4])
        session.searchHits.removeLast()
        session.activeSearchHitIndex = nil
        sidebar.reloadDocument()
        sidebar.moveToMatch(backward: false)
        sidebar.moveToMatch(backward: false)
        #expect(visits.suffix(2) == [2, 2])
    }

    @Test func chapterTrackingRespectsCollapsedParentsWithoutJumping() throws {
        let session = DocumentSession()
        session.outlineRoots = [
            OutlineNode(title: "First", pageIndex: 0, children: [OutlineNode(title: "Nested", pageIndex: 2)]),
            OutlineNode(title: "Next", pageIndex: 5)
        ]
        let sidebar = LeftSidebarViewController(session: session, search: SearchEngine(), pipeline: ThumbnailPipeline())
        var jumps: [Int] = []
        sidebar.onJump = { jumps.append($0) }
        sidebar.reloadDocument()
        let outline = try #require(sidebar.view.descendant(of: NSOutlineView.self))
        session.currentPageIndex = 3
        sidebar.setCurrentPage(3)
        #expect(outline.selectedRow == 0)
        #expect(outline.numberOfRows == 2)
        outline.expandItem(outline.item(atRow: 0))
        #expect(outline.selectedRow == 1)
        session.currentPageIndex = 6
        sidebar.setCurrentPage(6)
        #expect(outline.selectedRow == 2)
        #expect(jumps.isEmpty)
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(jumps == [2])
    }

    @Test func contextualToolsFitNarrowReader() {
        let session = DocumentSession()
        for tool in [CanvasTool.textSelect, .highlight, .ink] {
            session.activeTool = tool
            let view = NSHostingView(rootView: MarkupCapsule(session: session, applyTool: {}))
            #expect(view.fittingSize.width <= 460)
            #expect(view.fittingSize.height >= 24)
        }
    }
}

private extension NSView {
    func descendant<T: NSView>(of type: T.Type) -> T? {
        if let match = self as? T { return match }
        for subview in subviews {
            if let match = subview.descendant(of: type) { return match }
        }
        return nil
    }
}
