import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VersoEngine

private enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case reading
    case annotations
    case sync
    case storage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .reading: return "Reading"
        case .annotations: return "Annotations"
        case .sync: return "Editor Sync"
        case .storage: return "Storage & Data"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Appearance, automatic reload, and floating controls"
        case .reading: return "Paper tones, page layout, zoom, and presentation"
        case .annotations: return "Default markup color, stroke width, and SkimNotes"
        case .sync: return "Bidirectional LaTeX SyncTeX and Typst source linking"
        case .storage: return "Disk cache, reading library, and portable settings"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .reading: return "book.pages.fill"
        case .annotations: return "highlighter"
        case .sync: return "arrow.left.arrow.right"
        case .storage: return "internaldrive.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .reading: return .blue
        case .annotations: return .orange
        case .sync: return .indigo
        case .storage: return .teal
        }
    }
}

struct SettingsView: View {
    @Bindable private var settings = ReadingSettings.shared
    @State private var selectedPane: SettingsPane = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $selectedPane) { pane in
                Label {
                    Text(pane.title)
                        .font(.body)
                } icon: {
                    SettingsBadgeIcon(symbol: pane.symbolName, tint: pane.tint, size: 22)
                }
                .tag(pane)
                .padding(.vertical, 2)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 205, max: 230)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detailContent(for: selectedPane)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .navigationTitle(selectedPane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 680, minHeight: 480)
    }

    @ViewBuilder
    private func detailContent(for pane: SettingsPane) -> some View {
        switch pane {
        case .general:
            GeneralSettingsPane(settings: settings)
        case .reading:
            ReadingSettingsPane(settings: settings)
        case .annotations:
            AnnotationsSettingsPane(settings: settings)
        case .sync:
            SyncSettingsPane(settings: settings)
        case .storage:
            StorageSettingsPane(settings: settings)
        }
    }
}

// MARK: - Pane Header & Icon Badge

private struct SettingsBadgeIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(tint.gradient)
            Image(systemName: symbol)
                .font(.system(size: size * 0.54, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct PaneHeader: View {
    let pane: SettingsPane

    var body: some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: pane.symbolName, tint: pane.tint, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title)
                    .font(.title3.weight(.semibold))
                Text(pane.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }
}

// MARK: - 1. General

private struct GeneralSettingsPane: View {
    @Bindable var settings: ReadingSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(pane: .general)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            Form {
            Section("Appearance") {
                HStack(spacing: 14) {
                    ForEach(AppAppearance.allCases) { option in
                        AppearanceCard(
                            appearance: option,
                            selected: settings.appearance == option
                        ) {
                            settings.appearance = option
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }

            Section("Documents") {
                Toggle(isOn: $settings.autoReloadEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-reload PDFs when changed on disk")
                        Text("Preserves your current page, zoom, and scroll offset after LaTeX or Typst builds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $settings.rememberReadingPosition) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember reading position")
                        Text("Reopens each PDF at its last page, scroll offset, and zoom level.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Floating Controls") {
                Picker("Auto-hide status pill", selection: $settings.floatingChromeAutoHideSeconds) {
                    Text("1 s").tag(1.0)
                    Text("2.5 s").tag(2.5)
                    Text("5 s").tag(5.0)
                    Text("Never").tag(0.0)
                }
                .pickerStyle(.segmented)
            }
        }
            .formStyle(.grouped)
        }
    }
}

private struct AppearanceCard: View {
    let appearance: AppAppearance
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    switch appearance {
                    case .light:
                        windowPreview(dark: false)
                    case .dark:
                        windowPreview(dark: true)
                    case .system:
                        ZStack {
                            windowPreview(dark: false)
                            windowPreview(dark: true)
                                .mask(alignment: .trailing) {
                                    GeometryReader { geo in
                                        Rectangle().frame(width: geo.size.width / 2)
                                            .offset(x: geo.size.width / 2)
                                    }
                                }
                        }
                    }
                }
                .frame(height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: selected ? 2.5 : 1)
                }
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)

                HStack(spacing: 4) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(appearance.displayName)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func windowPreview(dark: Bool) -> some View {
        let bg = dark ? Color(red: 0.13, green: 0.14, blue: 0.16) : Color(red: 0.94, green: 0.95, blue: 0.97)
        let sidebar = dark ? Color(red: 0.18, green: 0.19, blue: 0.22) : Color(red: 0.88, green: 0.89, blue: 0.92)
        let page = dark ? Color(red: 0.24, green: 0.25, blue: 0.28) : Color.white
        let line = dark ? Color.white.opacity(0.28) : Color.black.opacity(0.18)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Circle().fill(Color.red.opacity(0.8)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.yellow.opacity(0.8)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.green.opacity(0.8)).frame(width: 4.5, height: 4.5)
                }
                RoundedRectangle(cornerRadius: 2).fill(line).frame(height: 3)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 18, height: 3)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: 34)
            .background(sidebar)

            ZStack {
                bg
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: 28, height: 3.5)
                    RoundedRectangle(cornerRadius: 1.5).fill(line).frame(height: 2.5)
                    RoundedRectangle(cornerRadius: 1.5).fill(line).frame(height: 2.5)
                    RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: 36, height: 2.5)
                }
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(page, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(7)
            }
        }
    }
}

// MARK: - 2. Reading

private struct ReadingSettingsPane: View {
    @Bindable var settings: ReadingSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(pane: .reading)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            Form {
            Section("Paper Tone") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    ForEach(PaperTone.allCases) { tone in
                        PaperToneCard(tone: tone, selected: settings.paperTone == tone) {
                            settings.paperTone = tone
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Layout & Zoom") {
                Picker("Default layout", selection: Binding(
                    get: { settings.preferredLayoutMode },
                    set: { settings.preferredLayoutMode = $0 }
                )) {
                    ForEach(PageLayoutMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Toggle("Book mode (cover page alone in two-page layouts)", isOn: $settings.preferredDisplaysAsBook)
                Toggle("Fit page to window on open", isOn: $settings.defaultAutoScales)
                if !settings.defaultAutoScales {
                    LabeledContent("Default zoom") {
                        HStack(spacing: 10) {
                            Slider(value: $settings.defaultScaleFactor, in: 0.5...2.5, step: 0.05)
                                .frame(width: 170)
                            Text(settings.defaultScaleFactor, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                                .frame(width: 46, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Reading Bar & Presentation") {
                Toggle("Dim outside the reading bar", isOn: $settings.showReadingBarInverted)
                Picker("Presentation transition", selection: $settings.presentationTransition) {
                    ForEach(PresentationTransition.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
            .formStyle(.grouped)
        }
    }
}

private struct PaperToneCard: View {
    let tone: PaperTone
    let selected: Bool
    let action: () -> Void

    private var palette: (gutter: Color, page: Color, ink: Color, subtle: Color) {
        switch tone {
        case .original:
            return (Color(red: 0.90, green: 0.91, blue: 0.93), .white, Color(white: 0.14), Color(white: 0.52))
        case .warmPaper:
            return (Color(red: 0.89, green: 0.85, blue: 0.78), Color(red: 0.973, green: 0.933, blue: 0.863), Color(red: 0.16, green: 0.13, blue: 0.10), Color(red: 0.48, green: 0.42, blue: 0.35))
        case .darkInvert:
            return (Color(red: 0.06, green: 0.065, blue: 0.073), Color(red: 0.095, green: 0.10, blue: 0.115), Color(red: 0.91, green: 0.91, blue: 0.90), Color(red: 0.56, green: 0.57, blue: 0.59))
        case .darkSepia:
            return (Color(red: 0.06, green: 0.05, blue: 0.04), Color(red: 0.085, green: 0.072, blue: 0.060), Color(red: 0.90, green: 0.84, blue: 0.75), Color(red: 0.56, green: 0.49, blue: 0.41))
        }
    }

    var body: some View {
        let colors = palette
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        colors.gutter
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Aa")
                                .font(.system(size: 13, weight: .semibold, design: .serif))
                                .foregroundStyle(colors.ink)
                            RoundedRectangle(cornerRadius: 1).fill(colors.subtle).frame(height: 2.5)
                            RoundedRectangle(cornerRadius: 1).fill(colors.subtle).frame(height: 2.5)
                            RoundedRectangle(cornerRadius: 1).fill(colors.subtle.opacity(0.6)).frame(width: 34, height: 2.5)
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(colors.page, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                        .padding(7)
                    }
                    .frame(height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: selected ? 2.5 : 1)
                    }

                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white, Color.accentColor)
                            .padding(5)
                    }
                }

                Text(tone.displayName)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 3. Annotations

private struct AnnotationsSettingsPane: View {
    @Bindable var settings: ReadingSettings
    private let strokeWidths: [Double] = [1, 2, 4, 6]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(pane: .annotations)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            Form {
            Section("Default Markup Style") {
                LabeledContent("Highlight & ink color") {
                    HStack(spacing: 10) {
                        ForEach(MarkupColorPreset.allCases) { preset in
                            let isSelected = settings.defaultAnnotationColorHex.caseInsensitiveCompare(preset.hexString) == .orderedSame
                            Button {
                                settings.defaultAnnotationColorHex = preset.hexString
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: preset.nsColor))
                                    .frame(width: 20, height: 20)
                                    .padding(3)
                                    .overlay {
                                        Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(preset.displayName)
                            .accessibilityLabel(preset.displayName)
                        }
                    }
                }

                LabeledContent("Default stroke width") {
                    Picker("Stroke width", selection: $settings.defaultAnnotationLineWidth) {
                        ForEach(strokeWidths, id: \.self) { width in
                            Text("\(Int(width)) pt").tag(width)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                LabeledContent("Preview") {
                    RoundedRectangle(cornerRadius: settings.defaultAnnotationLineWidth / 2, style: .continuous)
                        .fill(Color(nsColor: settings.defaultAnnotationColor))
                        .frame(width: 120, height: max(2, settings.defaultAnnotationLineWidth))
                        .padding(.vertical, 6)
                }
            }

            Section("SkimNotes Storage") {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Non-destructive sidecar persistence")
                            .font(.callout.weight(.medium))
                        Text("Annotations are saved in Skim-compatible extended attributes (xattr) and .pdfd bundles, keeping compiler-generated PDFs untouched across rebuilds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
            .formStyle(.grouped)
        }
    }
}

// MARK: - 4. Editor Sync

private struct SyncSettingsPane: View {
    @Bindable var settings: ReadingSettings
    @State private var copiedCLI = false

    private var displaylinePath: String {
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/SharedSupport/displayline").path(percentEncoded: false)
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        return "/Applications/Verso.app/Contents/SharedSupport/displayline"
    }

    private var activeExecutable: (path: String, found: Bool) {
        if settings.syncEditorPreset == .custom {
            let expanded = (settings.customEditorCommand as NSString).expandingTildeInPath
            let ok = !expanded.isEmpty && FileManager.default.isExecutableFile(atPath: expanded)
            return (settings.customEditorCommand, ok)
        }
        if let resolved = settings.syncEditorPreset.resolvedExecutablePath {
            return (resolved, true)
        }
        return (settings.syncEditorPreset.defaultExecutable, false)
    }

    private var commandPreview: String {
        let execName = URL(fileURLWithPath: activeExecutable.path).lastPathComponent
        let template = settings.syncEditorPreset == .custom
            ? settings.customEditorArguments
            : settings.syncEditorPreset.defaultArgumentsTemplate
        let rendered = template
            .replacingOccurrences(of: "%file", with: "paper.tex")
            .replacingOccurrences(of: "%line", with: "142")
        return "\(execName.isEmpty ? "editor" : execName) \(rendered)"
    }

    var body: some View {
        let status = activeExecutable
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(pane: .sync)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            Form {
            Section("Inverse Sync (⌘⇧Click in PDF)") {
                Picker("Source editor", selection: $settings.syncEditorPreset) {
                    ForEach(SyncEditorPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                if settings.syncEditorPreset == .custom {
                    HStack(spacing: 8) {
                        TextField("Executable path", text: $settings.customEditorCommand)
                            .font(.system(.body, design: .monospaced))
                        Button("Choose…") { chooseExecutable() }
                    }
                    TextField("Arguments", text: $settings.customEditorArguments)
                        .font(.system(.body, design: .monospaced))
                    Text("Placeholders: %file (source file path) and %line (1-based line number).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Executable") {
                    HStack(spacing: 6) {
                        Image(systemName: status.found ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(status.found ? .green : .orange)
                        Text(status.path.isEmpty ? "Not configured" : status.path)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                LabeledContent("Command preview") {
                    Text(commandPreview)
                        .font(.system(.caption, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }

            Section("Forward Sync CLI (Editor → PDF)") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Configure your LaTeX or Typst build tool to invoke displayline:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(displaylinePath)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(displaylinePath, forType: .string)
                            copiedCLI = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.8))
                                copiedCLI = false
                            }
                        } label: {
                            Label(copiedCLI ? "Copied" : "Copy", systemImage: copiedCLI ? "checkmark" : "doc.on.doc")
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
            .formStyle(.grouped)
        }
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.title = "Choose Editor Executable"
        if panel.runModal() == .OK, let url = panel.url {
            settings.customEditorCommand = url.path(percentEncoded: false)
        }
    }
}

// MARK: - 5. Storage & Data

private struct StorageSettingsPane: View {
    @Bindable var settings: ReadingSettings
    @State private var bookmarks = BookmarkStore.shared
    @State private var byteCount: Int?
    @State private var clearingCache = false
    @State private var statusBanner: (message: String, isError: Bool)?
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(pane: .storage)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Divider()
            Form {
            Section("Disk Cache") {
                Toggle("Cache extracted PDF text and thumbnails on disk", isOn: $settings.diskCacheEnabled)
                LabeledContent("Cache size") {
                    HStack(spacing: 10) {
                        Text(byteCount.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "Calculating…")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([DocumentDiskCache.shared.cacheDirectoryURL])
                        }
                        Button("Clear Cache") {
                            clearingCache = true
                            Task {
                                await DocumentDiskCache.shared.purgeAll()
                                byteCount = await DocumentDiskCache.shared.totalBytes()
                                clearingCache = false
                            }
                        }
                        .disabled(clearingCache || byteCount == 0)
                    }
                }
            }
            .task {
                while !Task.isCancelled {
                    if !clearingCache { byteCount = await DocumentDiskCache.shared.totalBytes() }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }

            Section("Reading Library") {
                LabeledContent("Saved reading positions") {
                    HStack(spacing: 10) {
                        Text("\(bookmarks.readingPositionCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Clear History") {
                            bookmarks.clearReadingPositions()
                            showBanner("Cleared saved reading positions. Bookmarks were kept.", isError: false)
                        }
                        .disabled(bookmarks.readingPositionCount == 0)
                    }
                }
                LabeledContent("Bookmarks") {
                    HStack(spacing: 10) {
                        Text("\(bookmarks.bookmarks.count)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Reveal Folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([bookmarks.storageDirectoryURL])
                        }
                    }
                }
            }

            Section("Settings Backup & Reset") {
                HStack(spacing: 10) {
                    Button("Export Settings…") { exportSettings() }
                    Button("Import Settings…") { importSettings() }
                    Spacer()
                    Button("Reset to Defaults…", role: .destructive) { confirmReset = true }
                }
                if let statusBanner {
                    HStack(spacing: 6) {
                        Image(systemName: statusBanner.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(statusBanner.isError ? .red : .green)
                        Text(statusBanner.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
            .formStyle(.grouped)
        }
        .confirmationDialog("Reset all settings to defaults?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset All Settings", role: .destructive) {
                settings.resetToDefaults()
                showBanner("All settings were restored to defaults.", isError: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your bookmarks, reading positions, and PDF annotations will not be affected.")
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "verso-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settings.exportJSON()
            try data.write(to: url, options: .atomic)
            showBanner("Exported settings to \(url.lastPathComponent).", isError: false)
        } catch {
            showBanner("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            try settings.importJSON(data)
            showBanner("Imported settings from \(url.lastPathComponent).", isError: false)
        } catch {
            showBanner("Invalid settings file: \(error.localizedDescription)", isError: true)
        }
    }

    private func showBanner(_ message: String, isError: Bool) {
        statusBanner = (message, isError)
    }
}