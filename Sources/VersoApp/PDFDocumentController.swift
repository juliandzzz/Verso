import AppKit
import UniformTypeIdentifiers

@MainActor
final class PDFDocumentController: NSDocumentController {
    static let pdfType = UTType.pdf.identifier
    static let bundleType = "net.sourceforge.skim-app.pdfd"

    override func typeForContents(of url: URL) throws -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": Self.pdfType
        case "pdfd": Self.bundleType
        default: try super.typeForContents(of: url)
        }
    }

    override func documentClass(forType typeName: String) -> AnyClass? {
        switch typeName {
        case Self.pdfType, Self.bundleType: VersoPDFDocument.self
        default: super.documentClass(forType: typeName)
        }
    }

    override var documentClassNames: [String] { [NSStringFromClass(VersoPDFDocument.self)] }

    override func beginOpenPanel(_ panel: NSOpenPanel, forTypes inTypes: [String]?, completionHandler: @escaping (Int) -> Void) {
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf, UTType(importedAs: Self.bundleType, conformingTo: .package)]
        panel.begin { response in completionHandler(response.rawValue) }
    }

    func open(_ url: URL) async throws -> VersoPDFDocument {
        let (document, _) = try await openDocument(withContentsOf: url, display: true)
        guard let pdf = document as? VersoPDFDocument else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return pdf
    }
}
