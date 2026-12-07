import AppKit
import Observation
import PDFKit
import QuartzCore
import VersoCanvas
import VersoEngine
import SwiftUI

@MainActor
final class FloatingGlassView: NSGlassEffectView {
    var onScrollWheel: ((NSEvent) -> Void)?
    var onMagnify: ((NSEvent) -> Void)?
    var onSmartMagnify: ((NSEvent) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        if let onScrollWheel { onScrollWheel(event) } else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        if let onMagnify { onMagnify(event) } else { super.magnify(with: event) }
    }

    override func smartMagnify(with event: NSEvent) {
        if let onSmartMagnify { onSmartMagnify(event) } else { super.smartMagnify(with: event) }
    }
}

@MainActor
func glassIsland<Content: View>(_ rootView: Content, radius: CGFloat = 24, interactive: Bool = true) -> FloatingGlassView {
    let host = NSHostingView(rootView: rootView)
    let glass = FloatingGlassView()
    glass.style = .regular
    glass.cornerRadius = radius
    glass.effectIsInteractive = interactive
    glass.contentView = host
    host.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        host.topAnchor.constraint(equalTo: glass.topAnchor), host.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
        host.leadingAnchor.constraint(equalTo: glass.leadingAnchor), host.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
    ])
    glass.translatesAutoresizingMaskIntoConstraints = false
    return glass
}

enum ChromeMotion {
    case status
    case slide(CGFloat)
    case overview
}

@MainActor
func animateChrome(_ view: NSView, shown: Bool, motion: ChromeMotion, completion: (@MainActor @Sendable () -> Void)? = nil) {
    let wasHidden = view.isHidden || view.alphaValue == 0
    if shown { view.isHidden = false }
    var duration = SKMotion.reduceMotion ? 0.12 : 0.24
    view.wantsLayer = true
    if let layer = view.layer {
        var transform = CATransform3DIdentity
        let animation: CABasicAnimation?
        switch motion {
        case .status:
            animation = nil
        case .slide(let distance):
            if SKMotion.reduceMotion { animation = nil } else {
                let spring = SKMotion.makeSpring(keyPath: "transform.translation.y", bounce: 0.08)
                spring.fromValue = wasHidden ? distance : (layer.presentation() ?? layer).transform.m42
                spring.toValue = shown ? 0 : distance
                transform = CATransform3DMakeTranslation(0, shown ? 0 : distance, 0)
                animation = spring
                duration = spring.duration
            }
        case .overview:
            if SKMotion.reduceMotion { animation = nil } else {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = wasHidden ? 0.96 : (layer.presentation() ?? layer).transform.m11
                scale.toValue = shown ? 1.0 : 0.96
                scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                scale.duration = duration
                let target: CGFloat = shown ? 1 : 0.96
                transform = CATransform3DMakeScale(target, target, 1)
                animation = scale
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        if let animation { layer.add(animation, forKey: "chromeMotion") }
        else { layer.removeAnimation(forKey: "chromeMotion") }
        CATransaction.commit()
    }
    NSAnimationContext.runAnimationGroup { context in
        context.duration = duration
        context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeInEaseOut)
        view.animator().alphaValue = shown ? 1 : 0
    } completionHandler: {
        if let completion { Task { @MainActor in completion() } }
    }
}

@MainActor
final class ReaderTrackingView: NSView {
    var onPointerMoved: ((CGPoint?) -> Void)?
    private var tracking: NSTrackingArea?
    private var wasInHotZone = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if tracking == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inHotZone = point.y <= bounds.minY + 96
        if inHotZone || wasInHotZone {
            wasInHotZone = inHotZone
            onPointerMoved?(inHotZone ? point : nil)
        }
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        guard wasInHotZone else { return }
        wasInHotZone = false
        onPointerMoved?(nil)
    }
}

@Observable @MainActor
final class PageJumpEditor {
    private(set) var isEditing = false
    var onEditingChanged: (() -> Void)?
    func show() { setEditing(true) }
    func hide() { setEditing(false) }

    private func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        withAnimation(SKMotion.capsule) { isEditing = editing }
        onEditingChanged?()
    }
}

enum ReaderZoom: Equatable {
    case automatic, page, width, scale(CGFloat)
}

struct PageStatusCapsule: View {
    let session: DocumentSession
    let editor: PageJumpEditor
    let jump: (Int) -> Void
    let zoom: (ReaderZoom) -> Void
    @State private var draft = ""
    @FocusState private var fieldIsFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            chromeButton("Previous Page", "chevron.left") { jump(session.currentPageIndex - 1) }
                .disabled(session.currentPageIndex <= 0)
            Group {
                if editor.isEditing {
                    TextField("Page", text: $draft)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .frame(width: 48)
                        .focused($fieldIsFocused)
                        .onAppear { draft = ""; fieldIsFocused = true }
                        .onSubmit(commit)
                        .onChange(of: fieldIsFocused) { _, focused in if !focused { editor.hide() } }
                        .onExitCommand { editor.hide() }
                        .accessibilityLabel("Jump to Page")
                    Text("/ \(session.pageCount)").foregroundStyle(.secondary)
                } else {
                    Button { editor.show() } label: {
                        Text(session.pageCount == 0 ? "No pages" : "\(session.currentPageIndex + 1) / \(session.pageCount)")
                            .monospacedDigit()
                            .frame(minWidth: 58)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to Page")
                    .accessibilityValue("Page \(session.currentPageIndex + 1) of \(session.pageCount)")
                    .help("Jump to Page (⌥⌘G)")
                    .disabled(session.pageCount == 0)
                }
            }
            .transition(.opacity)
            chromeButton("Next Page", "chevron.right") { jump(session.currentPageIndex + 1) }
                .disabled(session.currentPageIndex + 1 >= session.pageCount)
            Divider().frame(height: 14)
            Menu {
                Button("Automatic") { zoom(.automatic) }
                Button("Fit Page") { zoom(.page) }
                Button("Fit Width") { zoom(.width) }
                Divider()
                Button("Actual Size") { zoom(.scale(1)) }
                ForEach([50, 75, 125, 150, 200], id: \.self) { percent in
                    Button("\(percent)%") { zoom(.scale(CGFloat(percent) / 100)) }
                }
            } label: {
                Text(session.scaleFactor, format: .percent.precision(.fractionLength(0)))
                    .frame(minWidth: 40, minHeight: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Zoom level")
            .accessibilityValue(Text(session.scaleFactor, format: .percent.precision(.fractionLength(0))))
            ReloadIndicator(reload: session.lastReloadDate)
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal, 12).padding(.vertical, 7)
        .fixedSize()
    }

    private func commit() {
        guard let page = Int(draft.trimmingCharacters(in: .whitespaces)), (1...max(1, session.pageCount)).contains(page),
              session.pageCount > 0 else { NSSound.beep(); return }
        jump(page - 1)
        editor.hide()
    }
}

private struct ReloadIndicator: View {
    let reload: Date?
    @State private var visible = false

    var body: some View {
        Group {
            if visible {
                Label("Reloaded", systemImage: "arrow.clockwise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: reload) {
            guard let reload else { return }
            let remaining = 3 + reload.timeIntervalSinceNow
            visible = remaining > 0
            guard visible else { return }
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            visible = false
        }
    }
}

struct MarkupCapsule: View {
    @Bindable var session: DocumentSession
    let applyTool: () -> Void
    private let quickTools: [CanvasTool] = [.textSelect, .highlight, .underline, .strikeOut, .note, .ink]

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Tool", selection: Binding(get: { session.activeTool }, set: selectTool)) {
                    ForEach(CanvasTool.allCases) { tool in
                        Label(tool.title, systemImage: tool.symbolName).tag(tool)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Tools", systemImage: quickTools.contains(session.activeTool) ? "ellipsis.circle" : session.activeTool.symbolName)
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 24, minHeight: 24)
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Markup Tool")
            .accessibilityValue(session.activeTool.title)
            Divider().frame(height: 14)
            ForEach(quickTools) { tool in
                chromeButton(tool.title, tool.symbolName, selected: session.activeTool == tool) { selectTool(tool) }
            }
            if session.activeTool.isMarkupTool {
                Divider().frame(height: 14)
                AnnotationColorPicker(color: session.activeColor) { session.activeColor = $0; applyTool() }
            }
            if session.activeTool.usesLineWidth {
                Menu {
                    Picker("Line Width", selection: Binding(get: { session.activeLineWidth }, set: {
                        session.activeLineWidth = $0
                        applyTool()
                    })) {
                        ForEach(noteWidths(including: session.activeLineWidth), id: \.self) { width in
                            Text("\(width.formatted()) pt").tag(width)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text("\(session.activeLineWidth.formatted()) pt").monospacedDigit()
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Line width")
            }
        }
        .font(.callout).padding(.horizontal, 12).padding(.vertical, 6).fixedSize()
    }

    private func selectTool(_ tool: CanvasTool) {
        session.activeTool = tool
        applyTool()
    }
}

struct SelectionCapsule: View {
    let apply: (CanvasTool) -> Void
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            chromeButton("Copy", "document.on.document", action: copy)
            Divider().frame(height: 14)
            ForEach([CanvasTool.highlight, .underline, .strikeOut]) { tool in
                chromeButton(tool.title, tool.symbolName) { apply(tool) }
            }
        }
        .font(.callout).padding(.horizontal, 9).padding(.vertical, 4).fixedSize()
    }
}

struct AnnotationColorPicker: View {
    let color: NSColor
    let select: (NSColor) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MarkupColorPreset.allCases) { preset in
                Button { select(preset.nsColor) } label: {
                    Circle().fill(Color(nsColor: preset.nsColor)).frame(width: 13, height: 13)
                        .padding(2)
                        .overlay { Circle().strokeBorder(.primary.opacity(isSelected(preset.nsColor) ? 0.8 : 0), lineWidth: 1) }
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(preset.displayName)
                .accessibilityLabel(preset.displayName)
                .accessibilityAddTraits(isSelected(preset.nsColor) ? .isSelected : [])
            }
        }
    }

    private func isSelected(_ candidate: NSColor) -> Bool {
        NotesExporter.hexString(from: color) == NotesExporter.hexString(from: candidate)
    }
}

func noteWidths(including width: CGFloat) -> [CGFloat] { Set([1, 2, 4, 6, width]).sorted() }

@MainActor private func chromeButton(_ title: String, _ symbol: String, selected: Bool = false,
                                     action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol).frame(minWidth: 24, minHeight: 24)
            .background(selected ? Color.accentColor.opacity(0.20) : .clear, in: .circle)
            .contentShape(.rect)
    }
    .buttonStyle(.plain).help(title).accessibilityLabel(title)
    .accessibilityAddTraits(selected ? .isSelected : [])
}

struct BookmarksPopoverView: View {
    let store: BookmarkStore
    let open: (BookmarkEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Bookmarks", systemImage: "bookmark").font(.headline)
                .padding(.horizontal, 14).padding(.top, 14)
            if store.bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "bookmark",
                                       description: Text("Press ⌘D to save the current page."))
            } else {
                List(store.bookmarks) { entry in
                    HStack {
                        Button { open(entry) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).fontWeight(.medium).lineLimit(1)
                                Text("\(entry.fileURL.lastPathComponent) · Page \(entry.pageIndex + 1)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }.buttonStyle(.plain)
                        Button { store.removeBookmark(id: entry.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Remove Bookmark").accessibilityLabel("Remove Bookmark")
                    }
                }.listStyle(.plain)
            }
        }
        .frame(width: 320, height: 264)
    }
}

@MainActor
final class PresentationController: NSWindowController {
    private let laser = PresentationLaserView(frame: .zero)
    private let canvas = PDFCanvasView(mode: .presentation)
    private let state = PresentationState()
    private var hud: NSGlassEffectView?
    private var hudVisible = true
    private var hideTask: Task<Void, Never>?
    var onExit: ((Int) -> Void)?

    init(screen: NSScreen, pdf: PDFKit.PDFDocument, page: Int, tone: PaperTone) {
        let window = PresentationWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.backgroundColor = .black
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        let surface = ReaderTrackingView(frame: window.contentView?.bounds ?? .zero)
        surface.onPointerMoved = { [weak self] point in
            if point == nil { self?.laser.hideLaser() }
        }
        window.contentView = surface
        state.count = pdf.pageCount
        state.page = page
        pin(canvas, inside: surface)
        pin(laser, inside: surface)
        canvas.setDocument(pdf)
        canvas.displayMode = .singlePage
        canvas.backgroundColor = .black
        canvas.autoScales = true
        canvas.applyPaperTone(tone)
        canvas.jumpToPage(page, animated: false)
        canvas.onPageChanged = { [weak self] page in self?.state.page = page; self?.reveal() }

        let hud = glassIsland(PresentationHUD(state: state, step: { [weak self] in self?.move($0) },
                                              exit: { [weak self] in self?.finish() },
                                              toggleLaser: { [weak self] in self?.toggleLaser() },
                                              hover: { [weak self] in self?.setHover($0) }))
        surface.addSubview(hud)
        NSLayoutConstraint.activate([
            hud.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            hud.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -26),
        ])
        self.hud = hud
        window.onPointer = { [weak self] event in
            self?.updateLaser(at: event.locationInWindow, optionPressed: event.modifierFlags.contains(.option))
            if event.type != .flagsChanged { self?.reveal() }
        }
        window.onResignKey = { [weak self] in self?.laser.hideLaser() }
        window.onStep = { [weak self] in self?.move($0) }
        window.onExit = { [weak self] in self?.finish() }
        reveal()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func replacePDF(_ pdf: PDFKit.PDFDocument) {
        let page = min(state.page, max(0, pdf.pageCount - 1))
        laser.clearTrail()
        state.count = pdf.pageCount
        canvas.setDocument(pdf)
        canvas.jumpToPage(page, animated: false)
    }

    private func move(_ step: Int) {
        guard state.count > 0 else { return }
        laser.clearTrail()
        let style = PresentationTransitionStyle(rawValue: ReadingSettings.shared.presentationTransition.rawValue) ?? .fade
        canvas.goToPresentationPage(min(max(0, state.page + step), state.count - 1), transition: style)
        reveal()
    }
    private func finish() {
        laser.hideLaser()
        hideTask?.cancel()
        onExit?(state.page)
    }
    private func setHover(_ hovering: Bool) {
        state.hovering = hovering
        if hovering { laser.hideLaser() }
        reveal()
    }
    private func reveal() {
        setHUDVisible(true)
        hideTask?.cancel()
        guard !state.hovering else { return }
        let seconds = ReadingSettings.shared.floatingChromeAutoHideSeconds
        guard seconds > 0 else { return }
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.setHUDVisible(false)
        }
    }

    private func setHUDVisible(_ visible: Bool) {
        guard let hud, hudVisible != visible else { return }
        hudVisible = visible
        animateChrome(hud, shown: visible, motion: .status) { [weak self, weak hud] in
            if self?.hudVisible == false { hud?.isHidden = true }
        }
    }

    private func toggleLaser() {
        guard let window else { return }
        state.laserEnabled.toggle()
        updateLaser(at: window.mouseLocationOutsideOfEventStream, optionPressed: NSEvent.modifierFlags.contains(.option))
    }

    private func updateLaser(at point: CGPoint, optionPressed: Bool) {
        let local = laser.convert(point, from: nil)
        if (state.laserEnabled || optionPressed), !state.hovering, laser.bounds.contains(local) {
            laser.updateLaser(at: local)
        } else {
            laser.hideLaser()
        }
    }
}

@Observable @MainActor
private final class PresentationState {
    var count = 0
    var page = 0
    var hovering = false
    var laserEnabled = false
}

private struct PresentationHUD: View {
    let state: PresentationState
    let step: (Int) -> Void
    let exit: () -> Void
    let toggleLaser: () -> Void
    let hover: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            chromeButton("Previous Page", "chevron.left") { step(-1) }.disabled(state.page <= 0)
            Text("\(state.page + 1) / \(state.count)").monospacedDigit()
            chromeButton("Next Page", "chevron.right") { step(1) }.disabled(state.page + 1 >= state.count)
            Divider().frame(height: 14)
            chromeButton("Laser Pointer (hold Option temporarily)", "laser.burst", selected: state.laserEnabled, action: toggleLaser)
            chromeButton("Exit Presentation", "xmark", action: exit)
        }
        .font(.callout).padding(.horizontal, 12).padding(.vertical, 8).fixedSize()
        .onHover(perform: hover)
    }
}

private final class PresentationWindow: NSWindow {
    var onPointer: ((NSEvent) -> Void)?
    var onResignKey: (() -> Void)?
    var onStep: ((Int) -> Void)?
    var onExit: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func sendEvent(_ event: NSEvent) {
        if [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .flagsChanged].contains(event.type) { onPointer?(event) }
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            switch event.keyCode {
            case 53: onExit?(); return
            case 123, 126, 116: onStep?(-1); return
            case 124, 125, 121, 49: onStep?(1); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}
