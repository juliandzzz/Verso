import AppKit
import Foundation
import Observation

public enum AppAppearance: String, CaseIterable, Identifiable, Sendable, Codable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

public enum PaperTone: String, CaseIterable, Identifiable, Sendable, Codable {
    case original
    case warmPaper
    case darkInvert
    case darkSepia

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "Original"
        case .warmPaper: return "Warm Paper"
        case .darkInvert: return "Dark Invert"
        case .darkSepia: return "Dark Sepia"
        }
    }

    public var symbolName: String {
        switch self {
        case .original: return "doc.plaintext"
        case .warmPaper: return "sun.max"
        case .darkInvert: return "moon.fill"
        case .darkSepia: return "moon.haze.fill"
        }
    }
}

public enum PresentationTransition: String, CaseIterable, Identifiable, Sendable, Codable {
    case fade
    case push
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fade: return "Crossfade"
        case .push: return "Slide Push"
        case .none: return "Instant"
        }
    }
}

public enum MarkupColorPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case yellow
    case pink
    case green
    case blue
    case purple

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .yellow: return "Yellow"
        case .pink: return "Pink"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        }
    }

    public var nsColor: NSColor {
        switch self {
        case .yellow: return .systemYellow
        case .pink: return .systemPink
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        }
    }

    public var hexString: String {
        NotesExporter.hexString(from: nsColor)
    }
}

public enum SyncEditorPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case vscode
    case cursor
    case zed
    case neovim
    case emacs
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vscode: return "VS Code"
        case .cursor: return "Cursor"
        case .zed: return "Zed"
        case .neovim: return "Neovim (nvr)"
        case .emacs: return "Emacs (emacsclient)"
        case .custom: return "Custom Command"
        }
    }

    public var defaultExecutable: String {
        switch self {
        case .vscode: return "/usr/local/bin/code"
        case .cursor: return "/usr/local/bin/cursor"
        case .zed: return "/usr/local/bin/zed"
        case .neovim: return "/opt/homebrew/bin/nvr"
        case .emacs: return "/opt/homebrew/bin/emacsclient"
        case .custom: return "/usr/bin/open"
        }
    }

    public var candidateExecutables: [String] {
        switch self {
        case .vscode:
            return [
                "/usr/local/bin/code",
                "/opt/homebrew/bin/code",
                "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
            ]
        case .cursor:
            return [
                "/usr/local/bin/cursor",
                "/opt/homebrew/bin/cursor",
                "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
            ]
        case .zed:
            return [
                "/usr/local/bin/zed",
                "/opt/homebrew/bin/zed",
                "/Applications/Zed.app/Contents/MacOS/cli",
            ]
        case .neovim:
            return ["/opt/homebrew/bin/nvr", "/usr/local/bin/nvr"]
        case .emacs:
            return ["/opt/homebrew/bin/emacsclient", "/usr/local/bin/emacsclient", "/Applications/Emacs.app/Contents/MacOS/bin/emacsclient"]
        case .custom:
            return []
        }
    }

    public var resolvedExecutablePath: String? {
        let manager = FileManager.default
        for candidate in candidateExecutables where manager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    public var defaultArgumentsTemplate: String {
        switch self {
        case .vscode, .cursor: return "-g %file:%line"
        case .zed: return "%file:%line"
        case .neovim: return "--remote +%line %file"
        case .emacs: return "--no-wait +%line %file"
        case .custom: return "%file"
        }
    }
}

public struct SettingsSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var appearance: AppAppearance
    public var paperTone: PaperTone
    public var autoReloadEnabled: Bool
    public var rememberReadingPosition: Bool
    public var syncEditorPreset: SyncEditorPreset
    public var customEditorCommand: String
    public var customEditorArguments: String
    public var defaultAutoScales: Bool
    public var defaultScaleFactor: Double
    public var showReadingBarInverted: Bool
    public var presentationTransition: PresentationTransition
    public var diskCacheEnabled: Bool
    public var floatingChromeAutoHideSeconds: Double
    public var defaultAnnotationColorHex: String
    public var defaultAnnotationLineWidth: Double
    public var leftSidebarCollapsed: Bool
    public var rightInspectorCollapsed: Bool
    public var preferredSidebarTabRaw: Int
    public var preferredLayoutModeRaw: Int
    public var preferredDisplaysAsBook: Bool

    public static let defaults = SettingsSnapshot(
        schemaVersion: currentSchemaVersion,
        appearance: .system,
        paperTone: .original,
        autoReloadEnabled: true,
        rememberReadingPosition: true,
        syncEditorPreset: .vscode,
        customEditorCommand: SyncEditorPreset.vscode.defaultExecutable,
        customEditorArguments: SyncEditorPreset.vscode.defaultArgumentsTemplate,
        defaultAutoScales: true,
        defaultScaleFactor: 1.0,
        showReadingBarInverted: false,
        presentationTransition: .fade,
        diskCacheEnabled: true,
        floatingChromeAutoHideSeconds: 2.5,
        defaultAnnotationColorHex: MarkupColorPreset.yellow.hexString,
        defaultAnnotationLineWidth: 2.0,
        leftSidebarCollapsed: false,
        rightInspectorCollapsed: true,
        preferredSidebarTabRaw: SidebarTab.outline.rawValue,
        preferredLayoutModeRaw: PageLayoutMode.singlePageContinuous.rawValue,
        preferredDisplaysAsBook: false
    )

    public init(
        schemaVersion: Int = SettingsSnapshot.currentSchemaVersion,
        appearance: AppAppearance = .system,
        paperTone: PaperTone = .original,
        autoReloadEnabled: Bool = true,
        rememberReadingPosition: Bool = true,
        syncEditorPreset: SyncEditorPreset = .vscode,
        customEditorCommand: String = SyncEditorPreset.vscode.defaultExecutable,
        customEditorArguments: String = SyncEditorPreset.vscode.defaultArgumentsTemplate,
        defaultAutoScales: Bool = true,
        defaultScaleFactor: Double = 1.0,
        showReadingBarInverted: Bool = false,
        presentationTransition: PresentationTransition = .fade,
        diskCacheEnabled: Bool = true,
        floatingChromeAutoHideSeconds: Double = 2.5,
        defaultAnnotationColorHex: String = MarkupColorPreset.yellow.hexString,
        defaultAnnotationLineWidth: Double = 2.0,
        leftSidebarCollapsed: Bool = false,
        rightInspectorCollapsed: Bool = true,
        preferredSidebarTabRaw: Int = SidebarTab.outline.rawValue,
        preferredLayoutModeRaw: Int = PageLayoutMode.singlePageContinuous.rawValue,
        preferredDisplaysAsBook: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.appearance = appearance
        self.paperTone = paperTone
        self.autoReloadEnabled = autoReloadEnabled
        self.rememberReadingPosition = rememberReadingPosition
        self.syncEditorPreset = syncEditorPreset
        self.customEditorCommand = customEditorCommand
        self.customEditorArguments = customEditorArguments
        self.defaultAutoScales = defaultAutoScales
        self.defaultScaleFactor = Self.clampedScale(defaultScaleFactor)
        self.showReadingBarInverted = showReadingBarInverted
        self.presentationTransition = presentationTransition
        self.diskCacheEnabled = diskCacheEnabled
        self.floatingChromeAutoHideSeconds = Self.clampedAutoHide(floatingChromeAutoHideSeconds)
        self.defaultAnnotationColorHex = defaultAnnotationColorHex.isEmpty ? MarkupColorPreset.yellow.hexString : defaultAnnotationColorHex
        self.defaultAnnotationLineWidth = Self.clampedLineWidth(defaultAnnotationLineWidth)
        self.leftSidebarCollapsed = leftSidebarCollapsed
        self.rightInspectorCollapsed = rightInspectorCollapsed
        self.preferredSidebarTabRaw = SidebarTab(rawValue: preferredSidebarTabRaw)?.rawValue ?? SidebarTab.outline.rawValue
        self.preferredLayoutModeRaw = PageLayoutMode(rawValue: preferredLayoutModeRaw)?.rawValue ?? PageLayoutMode.singlePageContinuous.rawValue
        self.preferredDisplaysAsBook = preferredDisplaysAsBook
    }

    static func clampedScale(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0.25), 4.0) : 1.0
    }

    static func clampedLineWidth(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 1.0), 12.0) : 2.0
    }

    static func clampedAutoHide(_ value: Double) -> Double {
        guard value.isFinite else { return 2.5 }
        if value <= 0 { return 0 }
        return min(max(value, 0.5), 30.0)
    }
}

/// Typed, observable application settings backed by UserDefaults (no global didChange observer).
@Observable
@MainActor
public final class ReadingSettings {
    public static let shared = ReadingSettings()

    private let defaults: UserDefaults

    private enum Key {
        static let appearance = "verso.appearance"
        static let paperTone = "verso.paperTone"
        static let autoReloadEnabled = "verso.autoReloadEnabled"
        static let rememberReadingPosition = "verso.rememberReadingPosition"
        static let syncEditorPreset = "verso.syncEditorPreset"
        static let customEditorCommand = "verso.customEditorCommand"
        static let customEditorArguments = "verso.customEditorArguments"
        static let defaultAutoScales = "verso.defaultAutoScales"
        static let defaultScaleFactor = "verso.defaultScaleFactor"
        static let showReadingBarInverted = "verso.showReadingBarInverted"
        static let presentationTransition = "verso.presentationTransition"
        static let diskCacheEnabled = "verso.diskCacheEnabled"
        static let floatingChromeAutoHideSeconds = "verso.floatingChromeAutoHideSeconds"
        static let defaultAnnotationColorHex = "verso.defaultAnnotationColorHex"
        static let defaultAnnotationLineWidth = "verso.defaultAnnotationLineWidth"
        static let leftSidebarCollapsed = "verso.leftSidebarCollapsed"
        static let rightInspectorCollapsed = "verso.rightInspectorCollapsed"
        static let preferredSidebarTab = "verso.preferredSidebarTab"
        static let preferredLayoutMode = "verso.preferredLayoutMode"
        static let preferredDisplaysAsBook = "verso.preferredDisplaysAsBook"
    }

    public var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    public var paperTone: PaperTone {
        didSet { defaults.set(paperTone.rawValue, forKey: Key.paperTone) }
    }

    public var autoReloadEnabled: Bool {
        didSet { defaults.set(autoReloadEnabled, forKey: Key.autoReloadEnabled) }
    }

    public var rememberReadingPosition: Bool {
        didSet { defaults.set(rememberReadingPosition, forKey: Key.rememberReadingPosition) }
    }

    public var syncEditorPreset: SyncEditorPreset {
        didSet { defaults.set(syncEditorPreset.rawValue, forKey: Key.syncEditorPreset) }
    }

    public var customEditorCommand: String {
        didSet { defaults.set(customEditorCommand, forKey: Key.customEditorCommand) }
    }

    public var customEditorArguments: String {
        didSet { defaults.set(customEditorArguments, forKey: Key.customEditorArguments) }
    }

    public var defaultAutoScales: Bool {
        didSet { defaults.set(defaultAutoScales, forKey: Key.defaultAutoScales) }
    }

    public var defaultScaleFactor: Double {
        didSet {
            let clamped = SettingsSnapshot.clampedScale(defaultScaleFactor)
            if clamped != defaultScaleFactor { defaultScaleFactor = clamped; return }
            defaults.set(clamped, forKey: Key.defaultScaleFactor)
        }
    }

    public var showReadingBarInverted: Bool {
        didSet { defaults.set(showReadingBarInverted, forKey: Key.showReadingBarInverted) }
    }

    public var presentationTransition: PresentationTransition {
        didSet { defaults.set(presentationTransition.rawValue, forKey: Key.presentationTransition) }
    }

    public var diskCacheEnabled: Bool {
        didSet { defaults.set(diskCacheEnabled, forKey: Key.diskCacheEnabled) }
    }

    /// Seconds before floating controls auto-hide; `0` keeps them visible until dismissed.
    public var floatingChromeAutoHideSeconds: Double {
        didSet {
            let clamped = SettingsSnapshot.clampedAutoHide(floatingChromeAutoHideSeconds)
            if clamped != floatingChromeAutoHideSeconds { floatingChromeAutoHideSeconds = clamped; return }
            defaults.set(clamped, forKey: Key.floatingChromeAutoHideSeconds)
        }
    }

    public var defaultAnnotationColorHex: String {
        didSet { defaults.set(defaultAnnotationColorHex, forKey: Key.defaultAnnotationColorHex) }
    }

    public var defaultAnnotationLineWidth: Double {
        didSet {
            let clamped = SettingsSnapshot.clampedLineWidth(defaultAnnotationLineWidth)
            if clamped != defaultAnnotationLineWidth { defaultAnnotationLineWidth = clamped; return }
            defaults.set(clamped, forKey: Key.defaultAnnotationLineWidth)
        }
    }

    public var leftSidebarCollapsed: Bool {
        didSet { defaults.set(leftSidebarCollapsed, forKey: Key.leftSidebarCollapsed) }
    }

    public var rightInspectorCollapsed: Bool {
        didSet { defaults.set(rightInspectorCollapsed, forKey: Key.rightInspectorCollapsed) }
    }

    public var preferredSidebarTabRaw: Int {
        didSet { defaults.set(preferredSidebarTabRaw, forKey: Key.preferredSidebarTab) }
    }

    public var preferredLayoutModeRaw: Int {
        didSet { defaults.set(preferredLayoutModeRaw, forKey: Key.preferredLayoutMode) }
    }

    public var preferredDisplaysAsBook: Bool {
        didSet { defaults.set(preferredDisplaysAsBook, forKey: Key.preferredDisplaysAsBook) }
    }

    public var preferredLayoutMode: PageLayoutMode {
        get { PageLayoutMode(rawValue: preferredLayoutModeRaw) ?? .singlePageContinuous }
        set { if preferredLayoutModeRaw != newValue.rawValue { preferredLayoutModeRaw = newValue.rawValue } }
    }

    public var preferredSidebarTab: SidebarTab {
        get { SidebarTab(rawValue: preferredSidebarTabRaw) ?? .outline }
        set { if preferredSidebarTabRaw != newValue.rawValue { preferredSidebarTabRaw = newValue.rawValue } }
    }

    public var defaultAnnotationColor: NSColor {
        get { NotesExporter.color(fromHex: defaultAnnotationColorHex) }
        set {
            let hex = NotesExporter.hexString(from: newValue)
            if defaultAnnotationColorHex != hex { defaultAnnotationColorHex = hex }
        }
    }

    public var snapshot: SettingsSnapshot {
        SettingsSnapshot(
            appearance: appearance,
            paperTone: paperTone,
            autoReloadEnabled: autoReloadEnabled,
            rememberReadingPosition: rememberReadingPosition,
            syncEditorPreset: syncEditorPreset,
            customEditorCommand: customEditorCommand,
            customEditorArguments: customEditorArguments,
            defaultAutoScales: defaultAutoScales,
            defaultScaleFactor: defaultScaleFactor,
            showReadingBarInverted: showReadingBarInverted,
            presentationTransition: presentationTransition,
            diskCacheEnabled: diskCacheEnabled,
            floatingChromeAutoHideSeconds: floatingChromeAutoHideSeconds,
            defaultAnnotationColorHex: defaultAnnotationColorHex,
            defaultAnnotationLineWidth: defaultAnnotationLineWidth,
            leftSidebarCollapsed: leftSidebarCollapsed,
            rightInspectorCollapsed: rightInspectorCollapsed,
            preferredSidebarTabRaw: preferredSidebarTabRaw,
            preferredLayoutModeRaw: preferredLayoutModeRaw,
            preferredDisplaysAsBook: preferredDisplaysAsBook
        )
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let base = SettingsSnapshot.defaults
        self.appearance = defaults.string(forKey: Key.appearance).flatMap(AppAppearance.init) ?? base.appearance
        self.paperTone = defaults.string(forKey: Key.paperTone).flatMap(PaperTone.init) ?? base.paperTone
        self.autoReloadEnabled = defaults.object(forKey: Key.autoReloadEnabled) == nil ? base.autoReloadEnabled : defaults.bool(forKey: Key.autoReloadEnabled)
        self.rememberReadingPosition = defaults.object(forKey: Key.rememberReadingPosition) == nil ? base.rememberReadingPosition : defaults.bool(forKey: Key.rememberReadingPosition)
        self.syncEditorPreset = defaults.string(forKey: Key.syncEditorPreset).flatMap(SyncEditorPreset.init) ?? base.syncEditorPreset
        self.customEditorCommand = defaults.string(forKey: Key.customEditorCommand) ?? base.customEditorCommand
        self.customEditorArguments = defaults.string(forKey: Key.customEditorArguments) ?? base.customEditorArguments
        self.defaultAutoScales = defaults.object(forKey: Key.defaultAutoScales) == nil ? base.defaultAutoScales : defaults.bool(forKey: Key.defaultAutoScales)
        self.defaultScaleFactor = defaults.object(forKey: Key.defaultScaleFactor) == nil ? base.defaultScaleFactor : SettingsSnapshot.clampedScale(defaults.double(forKey: Key.defaultScaleFactor))
        self.showReadingBarInverted = defaults.object(forKey: Key.showReadingBarInverted) == nil ? base.showReadingBarInverted : defaults.bool(forKey: Key.showReadingBarInverted)
        self.presentationTransition = defaults.string(forKey: Key.presentationTransition).flatMap(PresentationTransition.init) ?? base.presentationTransition
        self.diskCacheEnabled = defaults.object(forKey: Key.diskCacheEnabled) == nil ? base.diskCacheEnabled : defaults.bool(forKey: Key.diskCacheEnabled)
        self.floatingChromeAutoHideSeconds = defaults.object(forKey: Key.floatingChromeAutoHideSeconds) == nil ? base.floatingChromeAutoHideSeconds : SettingsSnapshot.clampedAutoHide(defaults.double(forKey: Key.floatingChromeAutoHideSeconds))
        self.defaultAnnotationColorHex = defaults.string(forKey: Key.defaultAnnotationColorHex) ?? base.defaultAnnotationColorHex
        self.defaultAnnotationLineWidth = defaults.object(forKey: Key.defaultAnnotationLineWidth) == nil ? base.defaultAnnotationLineWidth : SettingsSnapshot.clampedLineWidth(defaults.double(forKey: Key.defaultAnnotationLineWidth))
        self.leftSidebarCollapsed = defaults.object(forKey: Key.leftSidebarCollapsed) == nil ? base.leftSidebarCollapsed : defaults.bool(forKey: Key.leftSidebarCollapsed)
        self.rightInspectorCollapsed = defaults.object(forKey: Key.rightInspectorCollapsed) == nil ? base.rightInspectorCollapsed : defaults.bool(forKey: Key.rightInspectorCollapsed)
        self.preferredSidebarTabRaw = SidebarTab(rawValue: defaults.integer(forKey: Key.preferredSidebarTab))?.rawValue ?? base.preferredSidebarTabRaw
        self.preferredLayoutModeRaw = PageLayoutMode(rawValue: defaults.integer(forKey: Key.preferredLayoutMode))?.rawValue ?? base.preferredLayoutModeRaw
        self.preferredDisplaysAsBook = defaults.object(forKey: Key.preferredDisplaysAsBook) == nil ? base.preferredDisplaysAsBook : defaults.bool(forKey: Key.preferredDisplaysAsBook)
    }

    public func apply(_ snapshot: SettingsSnapshot) {
        let normalized = SettingsSnapshot(
            schemaVersion: SettingsSnapshot.currentSchemaVersion,
            appearance: snapshot.appearance,
            paperTone: snapshot.paperTone,
            autoReloadEnabled: snapshot.autoReloadEnabled,
            rememberReadingPosition: snapshot.rememberReadingPosition,
            syncEditorPreset: snapshot.syncEditorPreset,
            customEditorCommand: snapshot.customEditorCommand,
            customEditorArguments: snapshot.customEditorArguments,
            defaultAutoScales: snapshot.defaultAutoScales,
            defaultScaleFactor: snapshot.defaultScaleFactor,
            showReadingBarInverted: snapshot.showReadingBarInverted,
            presentationTransition: snapshot.presentationTransition,
            diskCacheEnabled: snapshot.diskCacheEnabled,
            floatingChromeAutoHideSeconds: snapshot.floatingChromeAutoHideSeconds,
            defaultAnnotationColorHex: snapshot.defaultAnnotationColorHex,
            defaultAnnotationLineWidth: snapshot.defaultAnnotationLineWidth,
            leftSidebarCollapsed: snapshot.leftSidebarCollapsed,
            rightInspectorCollapsed: snapshot.rightInspectorCollapsed,
            preferredSidebarTabRaw: snapshot.preferredSidebarTabRaw,
            preferredLayoutModeRaw: snapshot.preferredLayoutModeRaw,
            preferredDisplaysAsBook: snapshot.preferredDisplaysAsBook
        )
        if appearance != normalized.appearance { appearance = normalized.appearance }
        if paperTone != normalized.paperTone { paperTone = normalized.paperTone }
        if autoReloadEnabled != normalized.autoReloadEnabled { autoReloadEnabled = normalized.autoReloadEnabled }
        if rememberReadingPosition != normalized.rememberReadingPosition { rememberReadingPosition = normalized.rememberReadingPosition }
        if syncEditorPreset != normalized.syncEditorPreset { syncEditorPreset = normalized.syncEditorPreset }
        if customEditorCommand != normalized.customEditorCommand { customEditorCommand = normalized.customEditorCommand }
        if customEditorArguments != normalized.customEditorArguments { customEditorArguments = normalized.customEditorArguments }
        if defaultAutoScales != normalized.defaultAutoScales { defaultAutoScales = normalized.defaultAutoScales }
        if defaultScaleFactor != normalized.defaultScaleFactor { defaultScaleFactor = normalized.defaultScaleFactor }
        if showReadingBarInverted != normalized.showReadingBarInverted { showReadingBarInverted = normalized.showReadingBarInverted }
        if presentationTransition != normalized.presentationTransition { presentationTransition = normalized.presentationTransition }
        if diskCacheEnabled != normalized.diskCacheEnabled { diskCacheEnabled = normalized.diskCacheEnabled }
        if floatingChromeAutoHideSeconds != normalized.floatingChromeAutoHideSeconds { floatingChromeAutoHideSeconds = normalized.floatingChromeAutoHideSeconds }
        if defaultAnnotationColorHex != normalized.defaultAnnotationColorHex { defaultAnnotationColorHex = normalized.defaultAnnotationColorHex }
        if defaultAnnotationLineWidth != normalized.defaultAnnotationLineWidth { defaultAnnotationLineWidth = normalized.defaultAnnotationLineWidth }
        if leftSidebarCollapsed != normalized.leftSidebarCollapsed { leftSidebarCollapsed = normalized.leftSidebarCollapsed }
        if rightInspectorCollapsed != normalized.rightInspectorCollapsed { rightInspectorCollapsed = normalized.rightInspectorCollapsed }
        if preferredSidebarTabRaw != normalized.preferredSidebarTabRaw { preferredSidebarTabRaw = normalized.preferredSidebarTabRaw }
        if preferredLayoutModeRaw != normalized.preferredLayoutModeRaw { preferredLayoutModeRaw = normalized.preferredLayoutModeRaw }
        if preferredDisplaysAsBook != normalized.preferredDisplaysAsBook { preferredDisplaysAsBook = normalized.preferredDisplaysAsBook }
    }

    public func resetToDefaults() {
        apply(.defaults)
    }

    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    public func importJSON(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(SettingsSnapshot.self, from: data)
        apply(decoded)
    }
}
