import AppKit
import CoreGraphics
import Foundation
import PDFKit
import VersoCanvas
import VersoEngine
import Testing

@Suite
struct VersoCanvasTests {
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
        #expect(!snapshot.autoScales)
        canvas.jumpToPage(0, animated: false)
        canvas.restoreViewportSnapshot(snapshot)
        #expect(canvas.currentPage === document.page(at: 2))
        #expect(abs(canvas.scaleFactor - 1.5) < 0.05)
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

    private func samplePDF() -> Data {
        let paint = "1 0 0 rg 37 69 80 50 re f"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 4 /Kids [4 0 R 5 0 R 6 0 R 7 0 R] >>",
            "<< /Length \(paint.utf8.count) >>\nstream\n\(paint)\nendstream"
        ] + [0, 90, 180, 270].map { rotation in
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 220 160] /CropBox [37 19 197 119] /Rotate \(rotation) /Contents 3 0 R >>"
        }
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
