import AppKit
import Observation
import VersoEngine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let documents: PDFDocumentController
    private let recentMenu = NSMenu(title: "Open Recent")
    private var settingsWindow: NSWindowController?

    init(documents: PDFDocumentController) { self.documents = documents }

    func applicationWillFinishLaunching(_ notification: Notification) {
        installMenu()
        observeAppearance()
    }

    private func observeAppearance() {
        withObservationTracking {
            NSApp.appearance = ReadingSettings.shared.appearance.nsAppearance
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAppearance() }
        }
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { open(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { documents.openDocument(nil) }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in documents.recentDocumentURLs {
            let item = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        add("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:)), to: menu, target: documents)
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { open(url) }
    }

    @objc private func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: controller)
            window.title = "Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 680, height: 480)
            let defaultSize = NSSize(width: 780, height: 560)
            if !window.setFrameUsingName("VersoSettingsWindow") {
                window.setContentSize(defaultSize)
                window.center()
            }
            window.setFrameAutosaveName("VersoSettingsWindow")
            settingsWindow = NSWindowController(window: window)
        }
        settingsWindow?.showWindow(sender)
        settingsWindow?.window?.makeKeyAndOrderFront(sender)
    }

    @objc private func showHelp(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Verso Help"
        alert.informativeText = "Use Command–F to search text and Command–G to jump to a page. " +
            "Use the Markup Bar to add notes, and Command-click PDF text to find it in your configured source editor."
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    private func open(_ url: URL) {
        Task {
            do {
                if url.isFileURL { _ = try await documents.open(url); return }
                let sync = try SyncRequest(url)
                let document = try await documents.open(sync.pdf)
                await document.forwardSearch(source: sync.source, line: sync.line)
            } catch { NSApp.presentError(error) }
        }
    }

    private func installMenu() {
        let menu = NSMenu()
        let name = ProcessInfo.processInfo.processName
        let app = submenu(name, in: menu)
        add("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), to: app, target: NSApp)
        app.addItem(.separator())
        add("Settings…", #selector(showSettings(_:)), ",", to: app, target: self)
        app.addItem(.separator())
        add("Hide \(name)", #selector(NSApplication.hide(_:)), "h", to: app, target: NSApp)
        add("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], to: app, target: NSApp)
        add("Show All", #selector(NSApplication.unhideAllApplications(_:)), to: app, target: NSApp)
        app.addItem(.separator())
        add("Quit \(name)", #selector(NSApplication.terminate(_:)), "q", to: app, target: NSApp)
        installDocumentMenus(in: menu)
        let window = submenu("Window", in: menu)
        add("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", to: window)
        add("Zoom", #selector(NSWindow.performZoom(_:)), to: window)
        window.addItem(.separator())
        add("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), to: window, target: NSApp)
        let help = submenu("Help", in: menu)
        add("Verso Help", #selector(showHelp(_:)), "?", to: help, target: self)
        NSApp.mainMenu = menu
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private func installDocumentMenus(in menu: NSMenu) {
        let file = submenu("File", in: menu)
        add("Open…", #selector(NSDocumentController.openDocument(_:)), "o", to: file, target: documents)
        recentMenu.delegate = self
        file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recentMenu
        file.addItem(.separator())
        add("Close", #selector(NSWindow.performClose(_:)), "w", to: file)
        add("Save", #selector(NSDocument.save(_:)), "s", to: file)
        let exports = submenu("Export Notes", in: file)
        for format in NotesExportFormat.allCases {
            add("\(format.displayName)…", #selector(DocumentWindowController.exportNotes(_:)), to: exports).representedObject = format
        }
        add("Export Embedded PDF…", #selector(DocumentWindowController.exportEmbeddedPDF(_:)), to: file)

        let edit = submenu("Edit", in: menu)
        add("Undo", #selector(DocumentWindowController.undoAnnotationEdit(_:)), "z", to: edit)
        add("Redo", #selector(DocumentWindowController.redoAnnotationEdit(_:)), "z", [.command, .shift], to: edit)
        edit.addItem(.separator())
        add("Cut", #selector(NSText.cut(_:)), "x", to: edit)
        add("Copy", #selector(NSText.copy(_:)), "c", to: edit)
        add("Paste", #selector(NSText.paste(_:)), "v", to: edit)
        add("Select All", #selector(NSText.selectAll(_:)), "a", to: edit)
        edit.addItem(.separator())
        let find = submenu("Find", in: edit)
        add("Find…", #selector(DocumentWindowController.findText(_:)), "f", to: find)
        add("Find Next", #selector(DocumentWindowController.findNext(_:)), "g", to: find)
        add("Find Previous", #selector(DocumentWindowController.findPrevious(_:)), "g", [.command, .shift], to: find)
        let view = submenu("View", in: menu)
        add("Show Sidebar", #selector(DocumentWindowController.toggleLeftSidebar(_:)), "s", [.command, .option], to: view)
        add("Show Inspector", #selector(DocumentWindowController.toggleRightInspector(_:)), "i", [.command, .option], to: view)
        add("Show Markup Toolbar", #selector(DocumentWindowController.toggleMarkup(_:)), to: view)
        add("Take Snapshot", #selector(DocumentWindowController.takeSnapshot(_:)), "s", [.command, .shift], to: view)
        add("Show First Page as Cover", #selector(DocumentWindowController.toggleBookLayout(_:)), to: view)
        add("Split PDF", #selector(DocumentWindowController.toggleSplitPDF(_:)), to: view)
        add("Show Overview", #selector(DocumentWindowController.toggleOverview(_:)), to: view)
        add("Show Reading Bar", #selector(DocumentWindowController.toggleReadingBar(_:)), to: view)
        let tones = submenu("Paper Tone", in: view)
        for tone in PaperTone.allCases {
            let item = add(tone.displayName, #selector(DocumentWindowController.selectPaperTone(_:)), to: tones)
            item.image = NSImage(systemSymbolName: tone.symbolName, accessibilityDescription: tone.displayName)
            item.representedObject = tone
        }
        view.addItem(.separator())
        add("Zoom In", #selector(DocumentWindowController.zoomIn(_:)), "+", to: view)
        add("Zoom Out", #selector(DocumentWindowController.zoomOut(_:)), "-", to: view)
        add("Actual Size", #selector(DocumentWindowController.actualSize(_:)), "0", to: view)
        add("Automatic Zoom", #selector(DocumentWindowController.automaticZoom(_:)), "9", to: view)
        add("Fit Page", #selector(DocumentWindowController.fitPage(_:)), to: view)
        add("Fit Width", #selector(DocumentWindowController.fitWidth(_:)), to: view)
        add("Presentation Mode", #selector(DocumentWindowController.presentPDF(_:)), "p", [.command, .option], to: view)
        view.addItem(.separator())
        add("Show Toolbar", #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option], to: view)
        add("Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:)), to: view)

        let go = submenu("Go", in: menu)
        add("Next Page", #selector(DocumentWindowController.nextPage(_:)), "]", to: go)
        add("Previous Page", #selector(DocumentWindowController.previousPage(_:)), "[", to: go)
        add("Jump to Page…", #selector(DocumentWindowController.focusPageJump(_:)), "g", [.command, .option], to: go)
        go.addItem(.separator())
        add("Add Bookmark", #selector(DocumentWindowController.addBookmark(_:)), "d", to: go)
        add("Show Bookmarks", #selector(DocumentWindowController.toggleBookmarksPopover(_:)), "b", [.command, .shift], to: go)
    }

    private func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        parent.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    @discardableResult private func add(_ title: String, _ action: Selector, _ key: String = "",
                                        _ modifiers: NSEvent.ModifierFlags = .command,
                                        to menu: NSMenu, target: AnyObject? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}

private struct SyncRequest {
    let source: String
    let line: Int
    let pdf: URL

    init(_ url: URL) throws {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard url.scheme == "verso", url.host == "sync",
              let source = value("file").flatMap(Self.filePath),
              let line = value("line").flatMap(Int.init), line > 0,
              let path = value("pdf").flatMap(Self.filePath) else {
            throw NSError(domain: "VersoSync", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Verso forward-search link.",
                NSLocalizedRecoverySuggestionErrorKey: "Provide local absolute paths for file and pdf and a positive line number."
            ])
        }
        self.source = source
        self.line = line
        self.pdf = URL(fileURLWithPath: path)
    }

    private static func filePath(_ value: String) -> String? {
        if value.hasPrefix("/") { return value }
        guard let url = URL(string: value), url.isFileURL, url.host?.isEmpty != false || url.host == "localhost" else { return nil }
        return url.path
    }
}

@MainActor
final class ReaderToolbar: NSObject, NSToolbarDelegate {
    let toolbar = NSToolbar(identifier: NSToolbar.Identifier("PDFReader"))
    private let layout = NSToolbarItem.Identifier("Layout")
    private let zoom = NSToolbarItem.Identifier("Zoom")
    private let tone = NSToolbarItem.Identifier("Tone")
    private let splitPDF = NSToolbarItem.Identifier("SplitPDF")
    private let overview = NSToolbarItem.Identifier("Overview")
    private let markup = NSToolbarItem.Identifier("Markup")
    private let readingBar = NSToolbarItem.Identifier("ReadingBar")
    private let snapshot = NSToolbarItem.Identifier("Snapshot")
    private let bookmarks = NSToolbarItem.Identifier("Bookmarks")
    private let find = NSToolbarItem.Identifier("Find")
    private(set) weak var bookmarksItem: NSToolbarItem?

    override init() {
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace,
         zoom, .space, layout, tone, .space, markup, bookmarks, .space, find,
         .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .space,
         zoom, layout, tone, overview, markup, bookmarks, find, splitPDF, snapshot, readingBar,
         .inspectorTrackingSeparator, .toggleInspector]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case layout:
            return menuItem(id, title: "Page Layout", symbol: "book.pages", rows: PageLayoutMode.allCases.map {
                ($0.title, $0, #selector(DocumentWindowController.selectLayout(_:)))
            })
        case tone:
            return menuItem(id, title: "Paper Tone", symbol: "circle.lefthalf.filled", rows: PaperTone.allCases.map {
                ($0.displayName, $0, #selector(DocumentWindowController.selectPaperTone(_:)))
            })
        case zoom:
            let group = NSToolbarItemGroup(itemIdentifier: id)
            group.label = "Zoom"
            group.isBordered = true
            group.controlRepresentation = .expanded
            group.subitems = [
                button(.init("ZoomOut"), "Zoom Out", "minus.magnifyingglass", #selector(DocumentWindowController.zoomOut(_:))),
                button(.init("ZoomIn"), "Zoom In", "plus.magnifyingglass", #selector(DocumentWindowController.zoomIn(_:))),
            ]
            group.selectionMode = .momentary
            return group
        case find: return button(id, "Find", "magnifyingglass", #selector(DocumentWindowController.findText(_:)))
        case splitPDF: return button(id, "Split PDF", "rectangle.split.1x2", #selector(DocumentWindowController.toggleSplitPDF(_:)))
        case overview: return button(id, "Overview", "square.grid.2x2", #selector(DocumentWindowController.toggleOverview(_:)))
        case markup: return button(id, "Markup Toolbar", "pencil.tip.crop.circle", #selector(DocumentWindowController.toggleMarkup(_:)))
        case readingBar: return button(id, "Reading Bar", "text.line.first.and.arrowtriangle.forward", #selector(DocumentWindowController.toggleReadingBar(_:)))
        case snapshot: return button(id, "Take Snapshot", "viewfinder", #selector(DocumentWindowController.takeSnapshot(_:)))
        case bookmarks:
            let item = button(id, "Bookmarks", "bookmark", #selector(DocumentWindowController.toggleBookmarksPopover(_:)))
            bookmarksItem = item
            return item
        default: return nil
        }
    }

    private func button(_ id: NSToolbarItem.Identifier, _ title: String, _ symbol: String, _ selector: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = title
        item.paletteLabel = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.action = selector
        item.isBordered = true
        return item
    }

    private func menuItem<Value>(_ id: NSToolbarItem.Identifier, title: String, symbol: String,
                                 rows: [(String, Value, Selector)]) -> NSMenuToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: id)
        item.label = title
        item.paletteLabel = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        let menu = NSMenu(title: title)
        for (label, value, action) in rows {
            menu.addItem(withTitle: label, action: action, keyEquivalent: "").representedObject = value
        }
        item.menu = menu
        return item
    }
}
