import AppKit
import CoreGraphics
import Foundation
import PDFKit
@testable import VersoCanvas
import VersoEngine
import Testing

@Suite
struct VersoCanvasTests {
    @MainActor @Test func overlayScrollerContrastsWithPaperAndOriginalGutter() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 550),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        for mode in [PDFCanvasView.CanvasMode.primary, .splitSecondary] {
            let canvas = PDFCanvasView(mode: mode)
            window.contentView = canvas
            let document = PDFDocument()
            for index in 0..<12 { document.insert(PDFPage(), at: index) }
            canvas.setDocument(document)
            canvas.layoutSubtreeIfNeeded()
            let pdf = try #require(canvas.subviews.first as? PDFView)
            let scroll = try #require(pdf.documentView?.enclosingScrollView)
            let bar = try #require(scroll.verticalScroller)
            #expect(scroll.hasVerticalScroller)
            #expect(scroll.scrollerKnobStyle == .dark)
            let initial = bar.doubleValue
            canvas.jumpToPage(6, animated: false)
            #expect(bar.doubleValue > initial)
            canvas.setZoomMode(.page)
            canvas.layoutSubtreeIfNeeded()
            #expect(scroll.scrollerKnobStyle == .default)
            for tone in [PaperTone.warmPaper, .darkInvert, .darkSepia] {
                canvas.applyPaperTone(tone)
                #expect(scroll.scrollerKnobStyle == .dark)
            }
            canvas.applyPaperTone(.original)
            #expect(scroll.scrollerKnobStyle == .default)
            canvas.setZoomMode(.automatic)
            canvas.layoutSubtreeIfNeeded()
            #expect(scroll.scrollerKnobStyle == .dark)
        }
    }

    @MainActor @Test func readerDisablesDocumentAnalysisWithoutChangingOtherViews() throws {
        let peer = PDFView(frame: .zero)
        let initial = peer.automaticDocumentAnalysisEnabled
        let document = try #require(PDFDocument(data: samplePDF()))
        for mode in [PDFCanvasView.CanvasMode.primary, .splitSecondary, .snapshot, .presentation] {
            let canvas = PDFCanvasView(mode: mode)
            let pdf = try #require(canvas.subviews.first as? PDFView)
            #expect(pdf.automaticDocumentAnalysisEnabled == initial.map { _ in false })
            canvas.setDocument(document)
            #expect(pdf.automaticDocumentAnalysisEnabled == initial.map { _ in false })
        }
        #expect(peer.automaticDocumentAnalysisEnabled == initial)
    }

    @MainActor @Test func copyJoinsWrappedWordsWithoutFlatteningParagraphs() throws {
        let document = try textDocument([
            (30, 200, "A challeng-"), (30, 188, "ing high-"), (30, 176, "level problem."),
            (30, 150, "New paragraph.")
        ])
        let page = try #require(document.page(at: 0))
        let selection = try #require(page.selection(for: page.bounds(for: .mediaBox)))
        #expect(ReadingSelection.text(selection) == "A challenging high-level problem.\n\nNew paragraph.")
        var chinese = "跨行选择，"
        ReadingSelection.join(&chinese, "保留原文。")
        #expect(chinese == "跨行选择，保留原文。")
    }

    @MainActor @Test func sameColumnDragExcludesInterleavedCaptionButNotIntentionalCrossColumnSelection() throws {
        let document = try textDocument([
            (30, 200, "First body line here"), (250, 195, "Figure caption here"),
            (30, 188, "Second body line"), (250, 183, "more caption"), (30, 176, "Third body line")
        ])
        let page = try #require(document.page(at: 0))
        let lines = try #require(page.selection(for: page.bounds(for: .mediaBox))).selectionsByLine()
        let ordered = lines.sorted { $0.bounds(for: page).midY > $1.bounds(for: page).midY }
        let selection = PDFSelection(document: document)
        for line in ordered.dropLast() { selection.add(line) }
        #expect(ReadingSelection.sameColumn(selection) == nil)
        selection.add(try #require(ordered.last))
        let corrected = try #require(ReadingSelection.sameColumn(selection))
        #expect(ReadingSelection.text(corrected) == "First body line here Second body line Third body line")
    }

    private func textDocument(_ lines: [(Int, Int, String)]) throws -> PDFDocument {
        let content = lines.map { x, y, text in "BT /F1 10 Tf \(x) \(y) Td (\(text)) Tj ET" }.joined(separator: "\n")
        return try #require(PDFDocument(data: pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 250] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        ])))
    }

    @MainActor @Test func automaticZoomTracksReaderWidthAndReturnsToTheSameLine() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: "ZoomTest")
        let canvas = PDFCanvasView()
        window.contentView = canvas
        let document = PDFDocument()
        for i in 0..<12 { document.insert(PDFPage(), at: i) }
        canvas.setDocument(document)
        let pdf = try #require(canvas.subviews.first as? PDFView)
        for layout in [PDFDisplayMode.singlePageContinuous, .twoUpContinuous] {
            canvas.displayMode = layout
            canvas.layoutSubtreeIfNeeded()
            canvas.jumpToPage(6, animated: false)
            let initial = canvas.scaleFactor
            let area = pdf.safeAreaRect
            let target = CGPoint(x: area.midX, y: area.maxY - area.height / 3)
            let page = try #require(pdf.page(for: target, nearest: true))
            let point = pdf.convert(target, to: page)
            let widths = stride(from: 895, through: 480, by: -5)
            var drift: CGFloat = 0
            var error: CGFloat = 0
            for width in Array(widths) + Array(widths.reversed()) + [900] {
                window.setContentSize(NSSize(width: width, height: 600))
                canvas.layoutSubtreeIfNeeded()
                drift = max(drift, abs(pdf.convert(point, from: page).y - target.y))
                error = max(error, abs(canvas.scaleFactor / initial - CGFloat(width) / 900))
            }
            #expect(error < 0.001)
            #expect(drift < 1)
            #expect(canvas.zoomMode == .automatic)
        }
    }

    @MainActor @Test func automaticZoomFitsPagedContentBelowToolbar() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar(identifier: "PagedZoomTest")
        let canvas = PDFCanvasView()
        window.contentView = canvas
        let document = PDFDocument()
        for i in 0..<4 { document.insert(PDFPage(), at: i) }
        canvas.setDocument(document)
        let pdf = try #require(canvas.subviews.first as? PDFView)
        for layout in [PDFDisplayMode.singlePage, .twoUp] {
            canvas.displayMode = layout
            canvas.scaleFactor = 1.5
            canvas.layoutSubtreeIfNeeded()
            canvas.setZoomMode(.automatic)
            for width in [900, 480, 900] {
                window.setContentSize(NSSize(width: width, height: 700))
                canvas.layoutSubtreeIfNeeded()
                let area = canvas.safeAreaRect
                #expect(area.height < canvas.bounds.height)
                let page = try #require(pdf.currentPage)
                let rect = canvas.convert(pdf.convert(page.bounds(for: .cropBox), from: page), from: pdf)
                #expect(rect.maxY <= area.maxY + 1)
                #expect(rect.minY >= area.minY - 1)
                #expect(abs(rect.midY - area.midY) < 1)
                let columns: CGFloat = layout == .twoUp ? 2 : 1
                #expect(abs(rect.height - area.height) < 1 || abs(columns * rect.width - area.width) < 1)
                #expect(canvas.zoomMode == .automatic)
            }
        }
    }

    @MainActor @Test func fitWidthKeepsSelectedNoteAtItsReadingHeight() throws {
        let canvas = PDFCanvasView(mode: .splitSecondary)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
        let document = PDFDocument()
        for index in 0..<5 { document.insert(PDFPage(), at: index) }
        canvas.setDocument(document)
        canvas.layoutSubtreeIfNeeded()
        canvas.setZoomMode(.width)
        canvas.jumpToPage(2, animated: false)
        let pdf = try #require(canvas.subviews.first as? PDFView)
        let target = CGPoint(x: 400, y: 100)
        let page = try #require(pdf.page(for: target, nearest: true))
        let point = pdf.convert(target, to: page)
        let rect = CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)
        let note = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
        page.addAnnotation(note)
        canvas.overlayProvider.setSelectedAnnotation(note)
        canvas.setFrameSize(NSSize(width: 520, height: 500))
        canvas.layoutSubtreeIfNeeded()
        #expect(abs(pdf.convert(point, from: page).y - target.y) < 1)
    }

    @MainActor @Test func fitFollowsPageGeometryUntilManualMagnification() throws {
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        let document = PDFDocument()
        for index in 0..<2 {
            let page = PDFPage()
            page.rotation = index * 90
            document.insert(page, at: index)
        }
        canvas.setDocument(document)
        canvas.displayMode = .singlePage
        canvas.layoutSubtreeIfNeeded()
        canvas.setZoomMode(.width)
        let portrait = canvas.scaleFactor
        canvas.jumpToPage(1, animated: false)
        canvas.layoutSubtreeIfNeeded()
        #expect(canvas.zoomMode == .width)
        #expect(canvas.scaleFactor < portrait)
        let pdf = try #require(canvas.subviews.first as? PDFView)
        pdf.scaleFactor = 1.5
        #expect(canvas.zoomMode == .manual)
        canvas.setFrameSize(NSSize(width: 520, height: 500))
        canvas.layoutSubtreeIfNeeded()
        #expect(canvas.scaleFactor == 1.5)
    }

    @MainActor @Test func resizingKeepsReadingLineAndZoomIntent() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = PDFCanvasView()
        window.contentView = canvas
        let document = PDFDocument()
        for i in 0..<8 { document.insert(PDFPage(), at: i) }
        canvas.setDocument(document)
        let pdf = try #require(canvas.subviews.first as? PDFView)
        for mode in [ReadingZoomMode.manual, .width, .page, .automatic] {
            window.setContentSize(NSSize(width: 800, height: 500))
            canvas.layoutSubtreeIfNeeded()
            canvas.setZoomMode(mode, scale: 1.7)
            pdf.go(to: try #require(document.page(at: 3)))
            canvas.layoutSubtreeIfNeeded()
            let y = pdf.bounds.height * 2 / 3
            let target = CGPoint(x: pdf.bounds.midX, y: y)
            let page = try #require(pdf.page(for: target, nearest: true))
            let point = pdf.convert(target, to: page)
            let scale = pdf.scaleFactor
            for width in stride(from: 780, through: 560, by: -20) {
                window.setContentSize(NSSize(width: width, height: 500))
                canvas.layoutSubtreeIfNeeded()
            }
            #expect(pdf.bounds.width == 560)
            #expect(abs(pdf.convert(point, from: page).y - y) < 1, "mode: \(mode)")
            #expect(canvas.zoomMode == mode)
            if mode == .manual { #expect(scale == pdf.scaleFactor) }
            if mode == .width { #expect(pdf.scaleFactor < scale) }
        }
    }

    @MainActor @Test func canvasEmbedsNativePDFViewAndOverlayProvider() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        window.contentView = canvas
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        canvas.layoutSubtreeIfNeeded()
        let pdfView = try #require(canvas.subviews.first as? PDFView)
        #expect(pdfView.document === document)
        #expect(pdfView.pageOverlayViewProvider === canvas.overlayProvider)
        #expect(!pdfView.displaysPageBreaks)
        #expect(!pdfView.pageShadowsEnabled)
        #expect(canvas.currentPage === document.page(at: 0))
    }

    @MainActor @Test func paperToneUsesHardwareBlendOverlayWithoutFilterOnPDFView() throws {
        let canvas = PDFCanvasView()
        let pdfView = try #require(canvas.subviews.first as? PDFView)
        for tone in PaperTone.allCases {
            canvas.applyPaperTone(tone)
            #expect(pdfView.layer?.filters == nil || pdfView.layer?.filters?.isEmpty == true)
            #expect(canvas.backgroundColor == PaperToneShader.canvasBackgroundColor(for: tone))
        }
        canvas.applyPaperTone(.original)
        #expect(canvas.backgroundColor == PaperToneShader.backgroundColor(for: .original))
        #expect(canvas.subviews.count == 1)
        canvas.applyPaperTone(.warmPaper)
        let overlay = try #require(canvas.subviews.first { String(describing: type(of: $0)) == "PaperToneOverlayView" })
        #expect(canvas.subviews.last === overlay)
        #expect(overlay.layer?.compositingFilter == nil)
        let sublayers = overlay.layer?.sublayers ?? []
        #expect(sublayers.allSatisfy { $0.compositingFilter == nil })
        canvas.applyPaperTone(.original)
        #expect(canvas.subviews.count == 1)
    }

    @MainActor @Test func jumpAndViewportSnapshotRestorePageAndScale() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        window.contentView = canvas
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        canvas.layoutSubtreeIfNeeded()
        canvas.autoScales = false
        canvas.scaleFactor = 1.5
        canvas.jumpToPage(2, animated: false)
        let snapshot = canvas.captureViewportSnapshot()
        #expect(snapshot.pageIndex == 2)
        #expect(abs(snapshot.scaleFactor - 1.5) < 0.05)
        #expect(snapshot.zoomMode == .manual)
        canvas.jumpToPage(0, animated: false)
        canvas.restoreViewportSnapshot(snapshot)
        #expect(canvas.currentPage === document.page(at: 2))
        #expect(abs(canvas.scaleFactor - 1.5) < 0.05)
    }

    @MainActor @Test func pdfKeyEventsTravelUpTheResponderChainOnlyOnce() throws {
        final class KeyReceiver: NSView {
            var received: [UInt16] = []
            override func keyDown(with event: NSEvent) { received.append(event.keyCode) }
        }

        let frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let receiver = KeyReceiver(frame: frame)
        window.contentView = receiver
        let canvas = PDFCanvasView()
        canvas.frame = receiver.bounds
        receiver.addSubview(canvas)
        let document = try #require(PDFDocument(data: samplePDF()))
        let session = DocumentSession()
        session.pageCount = document.pageCount
        canvas.setDocument(document)
        canvas.apply(session: session)
        let view = try #require(canvas.subviews.first { $0 is PDFView } as? PDFView)
        try #require(window.makeFirstResponder(view))

        func press(_ code: UInt16, _ characters: String) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.firstResponder?.keyDown(with: event)
        }

        try press(0, "a")
        #expect(receiver.received == [0])
        try press(53, String(UnicodeScalar(27)!))
        let forwarded = receiver.received
        #expect(forwarded == [0, 53])
        canvas.toggleReadingBar(active: true, inverted: false)
        try press(125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
        #expect(session.readingBarPageIndex == 1)
        canvas.toggleReadingBar(active: false, inverted: false)
        let page = try #require(document.page(at: 1))
        let note = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 40, height: 20), forType: .square, withProperties: nil)
        canvas.restoreAnnotation(note, on: page)
        try press(51, String(UnicodeScalar(NSDeleteCharacter)!))
        #expect(!page.annotations.contains { $0 === note })
        #expect(receiver.received == forwarded)
    }

    @MainActor @Test func readingBarTogglesAndStepsAcrossPages() throws {
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        let document = try #require(PDFDocument(data: samplePDF()))
        let session = DocumentSession()
        session.pageCount = document.pageCount
        canvas.setDocument(document)
        canvas.apply(session: session)
        canvas.toggleReadingBar(active: true, inverted: false)
        #expect(session.isReadingBarActive)
        #expect(session.readingBarPageIndex == 0)
        canvas.moveReadingBar(deltaLines: 1)
        #expect(session.readingBarPageIndex == 1)
        canvas.toggleReadingBar(active: false, inverted: false)
        #expect(!session.isReadingBarActive)
    }

    @MainActor @Test func annotationDeleteAndRestoreRoundTrip() throws {
        let canvas = PDFCanvasView()
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        let page = try #require(document.page(at: 0))
        let note = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 60, height: 30), forType: .square, withProperties: nil)
        page.addAnnotation(note)
        #expect(page.annotations.contains { $0 === note })
        canvas.deleteAnnotation(note)
        #expect(!page.annotations.contains { $0 === note })
        canvas.restoreAnnotation(note, on: page)
        #expect(page.annotations.contains { $0 === note })
    }

    @MainActor @Test func restoredAnnotationCanBeResolvedWhenSelected() throws {
        let canvas = PDFCanvasView()
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        let page = try #require(document.page(at: 0))
        let note = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 60, height: 30), forType: .square, withProperties: nil)
        var registered: [PDFAnnotation] = []
        var selection: PDFAnnotation?
        canvas.onAnnotationsChanged = { registered = page.annotations }
        canvas.onAnnotationSelected = { selected in selection = registered.first { $0 === selected } }
        canvas.restoreAnnotation(note, on: page)
        #expect(selection === note)
    }

    @MainActor @Test func fitPageAndWidthRespectCropAndRotation() throws {
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        canvas.displayMode = .singlePage
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        canvas.scaleFactor = 1.5
        canvas.layoutSubtreeIfNeeded()
        let width = try #require(canvas.fittingScale(widthOnly: true))
        let page = try #require(canvas.fittingScale(widthOnly: false))
        #expect(abs(width - 600 / 160.0) < 0.01)
        #expect(abs(page - 300 / 100.0) < 0.01)
        canvas.jumpToPage(1, animated: false)
        let rotated = try #require(canvas.fittingScale(widthOnly: true))
        #expect(abs(rotated - 600 / 100.0) < 0.01)
    }

    @MainActor @Test func forwardScrollWheelScrollsUnderlyingPDFScrollView() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = PDFCanvasView()
        canvas.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        window.contentView = canvas
        let document = try #require(PDFDocument(data: samplePDF()))
        canvas.setDocument(document)
        canvas.layoutSubtreeIfNeeded()
        let pdfView = try #require(canvas.subviews.first as? PDFView)
        let scrollView = try #require(pdfView.subviews.first { $0 is NSScrollView } as? NSScrollView)
        let beforeY = scrollView.contentView.bounds.origin.y
        let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: cgEvent))
        canvas.forwardScrollWheel(with: event)
        #expect(scrollView.contentView.bounds.origin.y != beforeY)
    }

    @MainActor @Test func vectorCachePreservesCropAndLiveAnnotations() async throws {
        let data = largeFigurePDF()
        let reader = try #require(ReaderPDFDocument(data: data))
        await reader.preparation?.value
        let original = try #require(PDFDocument(data: data))
        let native = try #require(original.page(at: 0))
        let page = try #require(reader.page(at: 0))
        let ctx = try #require(CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 2560,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.scaleBy(x: 4, y: 4)
        func pixels(_ page: PDFPage) -> Data {
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
            page.draw(with: .cropBox, to: ctx)
            ctx.flush()
            return Data(bytes: ctx.data!, count: ctx.bytesPerRow * ctx.height)
        }
        #expect(reader.drawCachedPage(page, in: ctx))
        let baseline = pixels(native)
        #expect(pixels(page) == baseline)
        let note = PDFAnnotation(bounds: CGRect(x: 125, y: 40, width: 35, height: 40), forType: .square, withProperties: nil)
        note.interiorColor = .blue
        page.addAnnotation(note)
        #expect(pixels(page) != baseline)
        page.removeAnnotation(note)
        #expect(pixels(page) == baseline)
        ctx.scaleBy(x: 1.5, y: 1.5)
        #expect(!reader.drawCachedPage(page, in: ctx))
    }

    @MainActor @Test func ordinaryPagesRemainNative() throws {
        let document = try #require(ReaderPDFDocument(data: samplePDF()))
        #expect(document.preparation == nil)
    }

    private func largeFigurePDF() -> Data {
        let form = String(repeating: " ", count: 1 << 20) + "1 0 0 rg 37 69 80 50 re f"
        let paint = "/Figure Do"
        return pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 220 160] /CropBox [37 19 197 119] /Resources << /XObject << /Figure 5 0 R >> >> /Contents 4 0 R >>",
            "<< /Length \(paint.utf8.count) >>\nstream\n\(paint)\nendstream",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 220 160] /Resources << >> /Length \(form.utf8.count) >>\nstream\n\(form)\nendstream"
        ])
    }

    private func samplePDF() -> Data {
        let paint = "1 0 0 rg 37 69 80 50 re f"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 4 /Kids [4 0 R 5 0 R 6 0 R 7 0 R] >>",
            "<< /Length \(paint.utf8.count) >>\nstream\n\(paint)\nendstream"
        ] + [0, 90, 180, 270].map { rotation in
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 220 160] /CropBox [37 19 197 119] /Rotate \(rotation) /Contents 3 0 R >>"
        }
        return pdfData(objects: objects)
    }

    private func pdfData(objects: [String]) -> Data {
        var contents = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(contents.utf8.count)
            contents += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = contents.utf8.count
        contents += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { contents += String(format: "%010d 00000 n \n", offset) }
        contents += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(contents.utf8)
    }
}
