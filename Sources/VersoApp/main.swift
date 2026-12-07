import AppKit

let application = NSApplication.shared
let documents = PDFDocumentController()
let delegate = AppDelegate(documents: documents)
application.setActivationPolicy(.regular)
application.delegate = delegate
withExtendedLifetime(delegate) { application.run() }
