import PDFKit

// PDFKit can start Vision analysis as soon as a page enters the viewport.
// Neither accessor is public. Optional Objective-C sends leave PDFKit in
// control if a future runtime drops either one.
@objc private protocol VersoDocumentAnalysis {
    @objc optional func isDocumentAnalysisEnabled() -> Bool
    @objc optional func setDocumentAnalysisEnabled(_ enabled: Bool)
}

extension PDFView {
    var automaticDocumentAnalysisEnabled: Bool? {
        (self as AnyObject).isDocumentAnalysisEnabled?()
    }

    func disableAutomaticDocumentAnalysis() {
        guard automaticDocumentAnalysisEnabled == true else { return }
        (self as AnyObject).setDocumentAnalysisEnabled?(false)
    }
}
