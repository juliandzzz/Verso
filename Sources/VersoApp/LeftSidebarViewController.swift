import AppKit
import VersoEngine

@MainActor
final class LeftSidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate,
                                       NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let session: DocumentSession
    private let search: SearchEngine
    private let tabs = NSSegmentedControl()
    private let outline = NSOutlineView()
    private let results = NSTableView()
    private let query = NSSearchField()
    private let matchCount = NSTextField(labelWithString: "")
    private let navigation = NSSegmentedControl()
    private var chapters: [(page: Int, row: OutlineRow)] = []
    private var reflectingChapter = false
    private let thumbnails: PageThumbnailGrid
    private let outlineEmpty = NSTextField(labelWithString: "No Table of Contents")
    private let searchEmpty = NSTextField(labelWithString: "Type to search PDF…")
    private var roots: [OutlineRow] = []
    private var panes: [NSView] = []
    private var searchTask: Task<Void, Never>?
    private var allowsThumbnailRendering = true
    var onJump: ((Int) -> Void)?
    var onSearchHit: ((SearchHitItem) -> Void)?
    var onClearSearch: (() -> Void)?

    init(session: DocumentSession, search: SearchEngine, pipeline: ThumbnailPipeline) {
        self.session = session
        self.search = search
        thumbnails = PageThumbnailGrid(pipeline: pipeline, mode: .sidebar)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        tabs.segmentCount = SidebarTab.allCases.count
        tabs.segmentStyle = .automatic
        tabs.trackingMode = .selectOne
        tabs.target = self
        tabs.action = #selector(changeTab(_:))
        for tab in SidebarTab.allCases {
            tabs.setImage(NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title), forSegment: tab.rawValue)
            tabs.setToolTip(tab.title, forSegment: tab.rawValue)
        }

        configure(outline)
        outline.outlineTableColumn = outline.tableColumns.first
        outline.delegate = self
        outline.dataSource = self
        outline.target = self
        outline.action = #selector(jumpToChapter(_:))
        configure(results)
        results.delegate = self
        results.dataSource = self
        results.rowHeight = 42
        query.placeholderString = "Type to search PDF…"
        query.sendsWholeSearchString = true
        query.delegate = self
        query.target = self
        query.action = #selector(submitSearch(_:))
        query.stringValue = session.searchQuery
        let resultsScroll = pane(for: results, empty: searchEmpty)
        let controls = NSStackView(views: [matchCount, navigation])
        controls.distribution = .fill
        matchCount.setContentHuggingPriority(.defaultLow, for: .horizontal)
        matchCount.font = .preferredFont(forTextStyle: .callout)
        matchCount.textColor = .secondaryLabelColor
        matchCount.lineBreakMode = .byTruncatingTail
        navigation.segmentCount = 2
        navigation.trackingMode = .momentary
        navigation.target = self
        navigation.action = #selector(stepSearch(_:))
        for (index, label) in ["Previous Match", "Next Match"].enumerated() {
            let symbol = index == 0 ? "chevron.up" : "chevron.down"
            navigation.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: label), forSegment: index)
            navigation.setToolTip(label, forSegment: index)
        }
        let searchPane = NSStackView(views: [query, controls, resultsScroll])
        controls.widthAnchor.constraint(equalTo: searchPane.widthAnchor).isActive = true
        searchPane.orientation = .vertical
        searchPane.alignment = .leading
        searchPane.spacing = 10
        query.widthAnchor.constraint(equalTo: searchPane.widthAnchor).isActive = true
        resultsScroll.widthAnchor.constraint(equalTo: searchPane.widthAnchor).isActive = true

        addChild(thumbnails)
        let host = NSView()
        panes = [pane(for: outline, empty: outlineEmpty), thumbnails.view, searchPane]
        for pane in panes { pin(pane, inside: host) }
        thumbnails.onPick = { [weak self] page in self?.onJump?(page) }
        tabs.translatesAutoresizingMaskIntoConstraints = false
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabs)
        view.addSubview(host)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            tabs.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            host.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 12),
            host.leadingAnchor.constraint(equalTo: tabs.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: tabs.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10)
        ])
        selectTab(session.activeSidebarTab)
    }

    func reloadDocument() {
        _ = view
        roots = session.outlineRoots.map(OutlineRow.init)
        chapters.removeAll(keepingCapacity: true)
        func index(_ row: OutlineRow) {
            if let page = row.node.pageIndex { chapters.append((page, row)) }
            row.children.forEach { index($0) }
        }
        roots.forEach { index($0) }
        chapters.sort { $0.page < $1.page }
        reflectingChapter = true
        outline.reloadData()
        reflectingChapter = false
        reflectChapter(on: session.currentPageIndex)
        outlineEmpty.isHidden = !roots.isEmpty
        results.reloadData()
        updateSearchEmptyState()
        thumbnails.setPages(0, generation: session.documentGeneration)
    }

    func refreshThumbnails() { thumbnails.setPages(session.pageCount, generation: session.documentGeneration) }

    func setCurrentPage(_ page: Int) {
        thumbnails.setCurrentPage(page)
        reflectChapter(on: page)
    }

    func outlineViewItemDidExpand(_ notification: Notification) { reflectChapter(on: session.currentPageIndex) }
    func outlineViewItemDidCollapse(_ notification: Notification) { reflectChapter(on: session.currentPageIndex) }

    private func reflectChapter(on page: Int) {
        var current = chapters.last { $0.page <= page }?.row
        while let row = current, outline.row(forItem: row) < 0 { current = row.parent }
        let index = current.map { outline.row(forItem: $0) } ?? -1
        guard index != outline.selectedRow else { return }
        reflectingChapter = true
        defer { reflectingChapter = false }
        if index < 0 {
            outline.deselectAll(nil)
        } else {
            outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
    }

    func setThumbnailRenderingEnabled(_ enabled: Bool) {
        allowsThumbnailRendering = enabled
        thumbnails.setActive(enabled && session.activeSidebarTab == .thumbnails)
    }

    func focusSearch() {
        _ = view
        selectTab(.search)
        view.window?.makeFirstResponder(query)
        query.selectText(nil)
    }

    func refreshSearch() {
        searchTask?.cancel()
        let requested = session.searchQuery
        guard !requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !session.isIndexingSearch else {
            presentHits([])
            return
        }
        presentHits([])
        searchEmpty.stringValue = "Searching…"
        let caseSensitive = session.searchCaseSensitive
        let generation = session.documentGeneration
        searchTask = Task { [weak self, search] in
            let hits = await search.search(query: requested, caseSensitive: caseSensitive)
            guard let self, !Task.isCancelled, generation == session.documentGeneration else { return }
            presentHits(hits)
        }
    }

    @objc private func changeTab(_ sender: NSSegmentedControl) {
        guard let tab = SidebarTab(rawValue: sender.selectedSegment) else { return }
        selectTab(tab)
        if tab == .search { view.window?.makeFirstResponder(query) }
    }

    private func selectTab(_ tab: SidebarTab) {
        if session.activeSidebarTab != tab {
            session.activeSidebarTab = tab
            ReadingSettings.shared.preferredSidebarTabRaw = tab.rawValue
        }
        tabs.selectedSegment = tab.rawValue
        for (index, pane) in panes.enumerated() { pane.isHidden = index != tab.rawValue }
        thumbnails.setActive(allowsThumbnailRendering && tab == .thumbnails)
    }

    func controlTextDidChange(_ obj: Notification) {
        session.searchQuery = query.stringValue
        refreshSearch()
    }

    @objc private func submitSearch(_ sender: NSSearchField) {
        moveToMatch(backward: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
    }

    @objc private func stepSearch(_ sender: NSSegmentedControl) {
        moveToMatch(backward: sender.selectedSegment == 0)
    }

    func moveToMatch(backward: Bool) {
        guard let row = session.adjacentSearchHitIndex(backward: backward) else { return }
        selectTab(.search)
        if row == results.selectedRow {
            onSearchHit?(session.searchHits[row])
        } else {
            results.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        results.scrollRowToVisible(row)
    }

    private func updateMatchCount() {
        let count = session.searchHits.count
        navigation.isEnabled = count > 0
        if let index = session.activeSearchHitIndex {
            matchCount.stringValue = "\(index + 1) of \(count)"
        } else {
            matchCount.stringValue = count == 0 ? "" : (count == 1 ? "1 Match" : "\(count) Matches")
        }
    }

    private func presentHits(_ hits: [SearchHitItem]) {
        if !session.searchHits.isEmpty { onClearSearch?() }
        results.deselectAll(nil)
        session.searchHits = hits
        session.activeSearchHitIndex = nil
        results.reloadData()
        updateSearchEmptyState()
    }

    private func updateSearchEmptyState() {
        updateMatchCount()
        searchEmpty.isHidden = !session.searchHits.isEmpty
        if session.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchEmpty.stringValue = "Type to search PDF…"
        } else if session.isIndexingSearch {
            searchEmpty.stringValue = "Indexing PDF…"
        } else {
            searchEmpty.stringValue = "No Matches"
        }
    }

    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? OutlineRow)?.children ?? roots).count
    }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? OutlineRow)?.children ?? roots)[index]
    }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? OutlineRow)?.children.isEmpty == false
    }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let row = item as? OutlineRow else { return nil }
        let title = NSTextField(labelWithString: row.node.title)
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = row.node.title
        guard let page = row.node.pageIndex else { return title }
        let stack = NSStackView(views: [title, pageNumberLabel(page)])
        stack.distribution = .fill
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.alignment = .firstBaseline
        let cell = NSTableCellView()
        pin(stack, inside: cell)
        cell.textField = title
        return cell
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !reflectingChapter, outline.clickedRow < 0 else { return }
        jumpToChapter(outline)
    }

    @objc private func jumpToChapter(_ sender: NSOutlineView) {
        guard sender.selectedRow >= 0, let row = sender.item(atRow: sender.selectedRow) as? OutlineRow,
              let page = row.node.pageIndex else { return }
        onJump?(page)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { session.searchHits.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let hit = session.searchHits[row]
        let snippet = hit.snippet.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return searchResultCell(page: hit.pageIndex, text: snippet, query: session.searchQuery, caseSensitive: session.searchCaseSensitive)
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = results.selectedRow
        guard session.searchHits.indices.contains(row) else { return }
        session.activeSearchHitIndex = row
        updateMatchCount()
        onSearchHit?(session.searchHits[row])
    }

    private func pane(for table: NSTableView, empty label: NSTextField) -> NSView {
        let container = NSView()
        pin(scrollingView(table), inside: container)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 22),
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -4),
        ])
        return container
    }

    private func configure(_ table: NSTableView) {
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("text")))
        table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .sourceList
        table.backgroundColor = .clear
    }
}

private final class OutlineRow: NSObject {
    weak var parent: OutlineRow?
    let node: OutlineNode
    let children: [OutlineRow]
    init(_ node: OutlineNode) {
        self.node = node
        children = node.children.map(OutlineRow.init)
        super.init()
        for child in children { child.parent = self }
    }
}

@MainActor
final class PageThumbnailGrid: NSViewController, NSCollectionViewDelegate {
    enum Mode { case sidebar, overview }
    private let mode: Mode
    private let pipeline: ThumbnailPipeline
    private let collection = NSCollectionView()
    private let targetSize = CGSize(width: 132, height: 164)
    private var source: NSCollectionViewDiffableDataSource<Int, Int>!
    private var generation = 0
    private var pageCount = 0
    private var active = true
    private var currentPage = 0
    var onPick: ((Int) -> Void)?

    init(pipeline: ThumbnailPipeline, mode: Mode) {
        self.pipeline = pipeline
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        collection.collectionViewLayout = makeLayout()
        collection.isSelectable = true
        collection.delegate = self
        collection.backgroundColors = mode == .sidebar ? [.clear] : [.windowBackgroundColor]
        collection.register(PageThumbnailItem.self, forItemWithIdentifier: PageThumbnailItem.reuseID)
        source = NSCollectionViewDiffableDataSource(collectionView: collection) { [weak self] collection, indexPath, page in
            let item = collection.makeItem(withIdentifier: PageThumbnailItem.reuseID, for: indexPath) as! PageThumbnailItem
            item.configure(page: page)
            item.setCurrent(page == self?.currentPage)
            return item
        }
        view = scrollingView(collection)
    }

    func setPages(_ count: Int, generation: Int) {
        _ = view
        self.generation = generation
        pageCount = count
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems(Array(0..<count))
        source.apply(snapshot, animatingDifferences: false)
    }

    func setCurrentPage(_ page: Int) {
        guard currentPage != page else { return }
        currentPage = page
        for case let item as PageThumbnailItem in collection.visibleItems() { item.setCurrent(item.page == page) }
    }

    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        for case let item as PageThumbnailItem in collection.visibleItems() {
            if active {
                render(item)
            } else {
                item.task?.cancel()
                item.task = nil
                item.imageView?.image = nil
            }
        }
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        guard let item = item as? PageThumbnailItem else { return }
        item.setCurrent(item.page == currentPage)
        if active { render(item) }
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        guard let item = item as? PageThumbnailItem else { return }
        item.task?.cancel()
        item.task = nil
        guard active, let page = item.page else { return }
        Task { [weak self, pipeline] in
            guard let self, active, !collection.visibleItems().contains(where: { ($0 as? PageThumbnailItem)?.page == page }) else { return }
            await pipeline.cancel(pageIndex: page)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.first, let page = source.itemIdentifier(for: index) else { return }
        collectionView.deselectItems(at: indexPaths)
        onPick?(page)
    }

    private func render(_ item: PageThumbnailItem) {
        guard let page = item.page else { return }
        let size = targetSize
        let scale = view.window?.backingScaleFactor ?? 2
        let generation = generation
        let neighbors = ((page + 1)..<min(page + 5, max(page + 1, pageCount))).map { $0 }
        item.task?.cancel()
        item.task = Task { [weak self, weak item, pipeline] in
            guard !Task.isCancelled else { return }
            await pipeline.prefetch(pageIndices: neighbors, targetSize: size, scale: scale)
            guard !Task.isCancelled else { return }
            let image = await pipeline.thumbnail(pageIndex: page, targetSize: size, scale: scale)
            guard let self, let item, !Task.isCancelled, self.generation == generation, item.page == page, let image else { return }
            item.imageView?.image = NSImage(cgImage: image, size: .zero)
        }
    }

    private func makeLayout() -> NSCollectionViewCompositionalLayout {
        let mode = mode
        return NSCollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let columns = mode == .sidebar ? 1 : max(1, Int(width / 176))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
            item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(196)),
                subitem: item, count: columns)
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
            return section
        }
    }
}

@MainActor
private final class PageThumbnailItem: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("page-thumbnail")
    private(set) var page: Int?
    var task: Task<Void, Never>?
    private let ring = NSBox()

    override func loadView() {
        let image = NSImageView()
        image.imageScaling = .scaleProportionallyUpOrDown
        imageView = image
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        textField = label
        ring.boxType = .custom
        ring.cornerRadius = 8
        ring.fillColor = .clear
        ring.borderColor = .clear
        ring.borderWidth = 2
        ring.contentViewMargins = NSSize(width: 4, height: 4)
        ring.contentView = image
        let stack = NSStackView(views: [ring, label])
        stack.orientation = .vertical
        stack.spacing = 5
        stack.alignment = .centerX
        let preferredWidth = ring.widthAnchor.constraint(equalToConstant: 140)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredWidth,
            ring.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            ring.heightAnchor.constraint(equalToConstant: 164),
        ])
        view = NSView()
        pin(stack, inside: view)
    }

    func configure(page: Int) {
        _ = view
        self.page = page
        textField?.stringValue = String(page + 1)
    }

    func setCurrent(_ isCurrent: Bool) {
        ring.borderColor = isCurrent ? .controlAccentColor : .clear
        textField?.textColor = isCurrent ? .labelColor : .secondaryLabelColor
        if let page { view.setAccessibilityLabel(isCurrent ? "Page \(page + 1), current page" : "Page \(page + 1)") }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        page = nil
        imageView?.image = nil
    }
}

@MainActor func scrollingView(_ documentView: NSView) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    documentView.autoresizingMask = [.width]
    scroll.documentView = documentView
    return scroll
}

@MainActor func pin(_ child: NSView, inside parent: NSView) {
    child.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(child)
    NSLayoutConstraint.activate([
        child.topAnchor.constraint(equalTo: parent.topAnchor), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        child.leadingAnchor.constraint(equalTo: parent.leadingAnchor), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor)
    ])
}

@MainActor private func pageNumberLabel(_ page: Int) -> NSTextField {
    let pageBadge = NSTextField(labelWithString: "\(page + 1)")
    pageBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    pageBadge.textColor = .secondaryLabelColor
    pageBadge.alignment = .right
    pageBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
    pageBadge.setContentHuggingPriority(.required, for: .horizontal)
    pageBadge.setAccessibilityLabel("Page \(page + 1)")
    return pageBadge
}

@MainActor private func searchResultCell(page: Int, text: String, query: String, caseSensitive: Bool) -> NSView {
    let cell = NSTableCellView()
    let pageBadge = pageNumberLabel(page)
    let label = NSTextField(wrappingLabelWithString: text)
    label.maximumNumberOfLines = 2
    label.lineBreakMode = .byTruncatingTail
    label.font = .systemFont(ofSize: 12)
    let match = (text as NSString).range(of: query, options: caseSensitive ? [] : .caseInsensitive)
    if match.location != NSNotFound {
        let snippet = NSMutableAttributedString(string: text)
        snippet.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: match)
        label.attributedStringValue = snippet
    }
    let row = NSStackView(views: [pageBadge, label])
    row.alignment = .centerY
    row.spacing = 8
    row.edgeInsets = NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
    pin(row, inside: cell)
    cell.textField = label
    return cell
}
