# Verso Architecture Map

Clean-room Swift 6 + Rust macOS 26/27 academic PDF reader. Native `PDFKit.PDFView` canvas with public `PDFPageOverlayViewProvider` and hardware Core Animation blend overlays; zero Objective-C runtime swizzling, zero KVO, zero `NSArrayController`, zero `NSVisualEffectView`.

## Module Dependency DAG

- `crates/verso-core/` (Rust `staticlib` + `rlib`): SyncTeX parser (`src/synctex.rs`), Typst AST/anchor sync (`src/typst_sync.rs`), UTF-16 full-text search index (`src/search_index.rs`), C ABI (`src/ffi.rs`, `include/verso_core.h`).
- `Sources/CVersoCore/`: Thin C modulemap exposing `verso_core.h` to Swift.
- `Packages/SkimNotes/`: Pure Swift 6 xattr / `.pdfd` / `.skim` persistence library and CLI tools (`skimnotes`, `skimpdf`) preserved for full SkimNotes format interoperability.
- `Sources/VersoEngine/`: Non-UI Swift 6 engine (`DocumentSession`, `ReadingSettings`, `ThumbnailPipeline`, `HotReloadCoordinator`, `SearchEngine`, `SyncBridge`, `NotesExporter`, `BookmarkStore`, `DocumentDiskCache`). Single source of truth via `@Observable @MainActor`.
- `Sources/VersoCanvas/`: Native `PDFKit.PDFView` canvas (`PDFCanvasView` hosting `NativePDFView`), public `PDFPageOverlayViewProvider` (`PageOverlayProvider` for Reading Bar, selection handles, drawing preview, snapshot marquee, SyncTeX pulse), hardware Core Animation blend paper toning (`PaperToneShader` / `PaperToneOverlayView`), `PresentationLaserLayer`, and `Motion`.
  - `ReaderPDFDocument.swift`: display-only cache for large vector streams. PDFKit tile workers reuse unannotated page rasters and draw current annotations separately. Each reload owns a new cache; high zoom and unsupported geometry use native drawing.
- `Sources/VersoApp/`: AppKit window shell (`NSSplitViewController` + `NSToolbar` + Diffable `NSCollectionView`/`NSOutlineView`) + SwiftUI Liquid Glass islands (`NSGlassEffectView` capsules, Inspector property editor, Settings), with live-scroll SwiftUI update deferral.

## Architectural Invariants

- **AppKit owns window chrome, focus/responder routing, PDF canvas, and large collections** (`NSOutlineView`, `NSCollectionView` Diffable). SwiftUI is strictly confined to floating Liquid Glass capsules, Inspector property forms, and Settings, and live-scroll defers SwiftUI updates until `didEndLiveScrollNotification`.
- **Native PDF interaction**: `PDFCanvasView` embeds native `PDFView` for tiling, scrolling, zoom, text selection, and links, and attaches transient overlays exclusively through `PDFPageOverlayViewProvider` using `overlayView.convert(pdfView.convert(..., from: page), from: pdfView)` geometry.
- **PDFKit compatibility**: Prefer public APIs. The only nonpublic exception is the optional document-analysis switch in `PDFView+DocumentAnalysis.swift`, applied before assigning a document to avoid automatic Vision work. If unavailable, keep native behavior. Verify per-view isolation and native text selection on SDK changes. No KVO, swizzling, private view traversal, or global preferences.
- **Hardware Core Animation paper toning (zero `CIFilter` on `PDFView.layer`)**: `PaperToneOverlayView` is a pass-through (`hitTest -> nil`) sibling overlay using `CALayer.compositingFilter` (`multiplyBlendMode` / `differenceBlendMode`, hidden on `.original`) with pre-compensated `PDFView.backgroundColor` so scrolling stays at full compositor speed.
- **Verification commands**: `(cd crates/verso-core && cargo test)`, `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`, `./build.sh` / `./build.sh -R`.
