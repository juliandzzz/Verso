import AppKit
import PDFKit
import VersoEngine
import SkimNotes
import SwiftUI

@MainActor
final class RightInspectorViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation {
    private unowned let document: VersoPDFDocument
    private var session: DocumentSession { document.session }
    private let list = AnnotationTable()
    private let filter = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private enum Row {
        case page(Int), note(AnnotationRecord)
    }
    private var rows: [Row] = []
    private var updatingSelection = false
    var onJump: ((AnnotationRecord) -> Void)?
    var onDelete: ((PDFAnnotation) -> Void)?

    init(document: VersoPDFDocument) {
        self.document = document
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        let properties = NSHostingController(rootView: InspectorProperties(
            session: session, canEdit: { [weak self] id in self?.document.annotation(for: id)?.isSkimNote == true },
            edit: { [weak self] id, edit in self?.change(id, edit: edit) }
        ))
        addChild(properties)
        count.font = .preferredFont(forTextStyle: .headline)
        filter.placeholderString = "Filter annotations"
        filter.delegate = self
        filter.sendsSearchStringImmediately = true
        list.onDelete = { [weak self] in self?.deleteSelectedNote() }
        let menu = NSMenu()
        let delete = menu.addItem(withTitle: "Delete Annotation", action: #selector(deleteFromMenu(_:)), keyEquivalent: "")
        delete.target = self
        list.menu = menu
        list.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("annotation")))
        list.headerView = nil
        list.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        list.style = .sourceList
        list.floatsGroupRows = false
        list.backgroundColor = .clear
        list.delegate = self
        list.dataSource = self

        let scroll = scrollingView(list)
        empty.textColor = .secondaryLabelColor
        empty.font = .preferredFont(forTextStyle: .callout)
        empty.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(empty)
        let stack = NSStackView(views: [count, filter, scroll, NSBox.separator(), properties.view])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
        ])
        for row in stack.arrangedSubviews { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        refresh()
    }

    func refresh(_ record: AnnotationRecord) {
        guard session.annotationFilterText.isEmpty, let row = rows.indices.first(where: { note(at: $0)?.id == record.id }) else {
            refresh()
            return
        }
        rows[row] = .note(record)
        list.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
    }

    func refresh() {
        _ = view
        updatingSelection = true
        let notes = session.filteredAnnotations
        count.stringValue = "Annotations (\(notes.count))"
        empty.stringValue = session.annotations.isEmpty ? "No Annotations" : "No Matching Annotations"
        empty.isHidden = !notes.isEmpty
        rows.removeAll(keepingCapacity: true)
        var page: Int?
        for note in notes {
            if note.pageIndex != page {
                rows.append(.page(note.pageIndex))
                page = note.pageIndex
            }
            rows.append(.note(note))
        }
        list.reloadData()
        reflectSelection()
        updatingSelection = false
    }

    func reflectSelection() {
        let wasUpdating = updatingSelection
        updatingSelection = true
        defer { updatingSelection = wasUpdating }
        if let id = session.selectedAnnotationID, let row = rows.indices.first(where: { note(at: $0)?.id == id }) {
            list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            if list.window != nil { list.scrollRowToVisible(row) }
        } else {
            list.deselectAll(nil)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        session.annotationFilterText = filter.stringValue
        refresh()
    }

    private func note(at row: Int) -> AnnotationRecord? {
        guard rows.indices.contains(row), case .note(let note) = rows[row] else { return nil }
        return note
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { note(at: row) == nil }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { note(at: row) != nil }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { note(at: row) == nil ? 24 : 30 }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .page(let page):
            return NSTextField(labelWithString: "Page \(page + 1)")
        case .note(let note):
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: note.tool?.symbolName ?? "note.text", accessibilityDescription: note.subtype)
            icon.contentTintColor = NotesExporter.color(fromHex: note.colorHex)
            let title = NSTextField(labelWithString: note.contents.isEmpty ? (note.tool?.title ?? note.subtype) : note.contents)
            title.toolTip = note.contents.isEmpty ? nil : note.contents
            title.lineBreakMode = .byTruncatingTail
            title.font = .preferredFont(forTextStyle: .callout)
            let stack = NSStackView(views: [icon, title])
            stack.alignment = .centerY
            icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
            let cell = NSTableCellView()
            pin(stack, inside: cell)
            cell.textField = title
            cell.imageView = icon
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSelection else { return }
        let record = note(at: list.selectedRow)
        session.selectedAnnotationID = record?.id
        if let record { onJump?(record) }
    }

    private func editableNote(at row: Int) -> PDFAnnotation? {
        guard let note = note(at: row), let annotation = document.annotation(for: note.id), annotation.isSkimNote else { return nil }
        return annotation
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { editableNote(at: list.clickedRow) != nil }

    @objc private func deleteFromMenu(_ sender: NSMenuItem) {
        if let annotation = editableNote(at: list.clickedRow) { onDelete?(annotation) }
    }

    private func deleteSelectedNote() {
        if let annotation = editableNote(at: list.selectedRow) { onDelete?(annotation) }
    }

    private func change(_ id: UUID, edit: InspectorEdit) {
        guard let annotation = document.annotation(for: id), annotation.isSkimNote else { return }
        switch edit {
        case .color(let color):
            document.editAnnotation(annotation, at: \.color, to: color, actionName: "Note Color")
        case .width(let width):
            guard annotation.border?.lineWidth != width else { return }
            let border = annotation.border.map { $0.copy() as! PDFBorder } ?? PDFBorder()
            border.lineWidth = width
            document.editAnnotation(annotation, at: \.border, to: border, actionName: "Note Line Width")
        case .contents(let contents):
            document.editAnnotation(annotation, at: \.contents, to: contents, actionName: "Note Text")
        }
    }
}

private enum InspectorEdit {
    case color(NSColor)
    case width(CGFloat)
    case contents(String)
}

private struct InspectorProperties: View {
    let session: DocumentSession
    let canEdit: (UUID) -> Bool
    let edit: (UUID, InspectorEdit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let record = session.selectedAnnotation {
                editor(for: record)
                    .disabled(!canEdit(record.id))
                if !canEdit(record.id) { Text("Embedded PDF annotation · Read only").foregroundStyle(.secondary) }
            } else {
                LabeledContent("Pages", value: session.pageCount.formatted())
                if session.syncBackend != .none {
                    Label(session.syncBackend == .synctex ? "SyncTeX" : "Typst sync", systemImage: "link")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editor(for record: AnnotationRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.tool?.title ?? record.subtype).font(.headline)
            AnnotationColorPicker(color: NotesExporter.color(fromHex: record.colorHex)) { edit(record.id, .color($0)) }
            if record.tool?.usesLineWidth == true {
                Picker("Line width", selection: Binding(get: { record.lineWidth }, set: { edit(record.id, .width($0)) })) {
                    ForEach(noteWidths(including: record.lineWidth), id: \.self) { width in
                        Text("\(width.formatted()) pt").tag(width)
                    }
                }
            }
            Text("Note").foregroundStyle(.secondary)
            TextEditor(text: Binding(get: { record.contents }, set: { edit(record.id, .contents($0)) }))
                .id(record.id)
                .frame(height: 76)
                .accessibilityLabel("Note text")
        }
    }
}

private final class AnnotationTable: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 51 || event.keyCode == 117),
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            onDelete?()
        } else {
            super.keyDown(with: event)
        }
    }
}

private extension NSBox {
    static func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }
}
