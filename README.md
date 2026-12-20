# Verso

Academic PDF reader for Apple Silicon macOS with native PDFKit rendering, Rust SyncTeX/Typst sync, and SkimNotes.

**Status:** `v0.2.0` (early release) · **Requires:** Apple Silicon (`arm64`), macOS 27.0+ (`Package.swift` deployment target) · **Signing:** Ad-hoc signed (not notarized) · **License:** [MITNC-1.0](LICENSE) (MIT-style terms excluding Anthropic, PBC).

![Verso displaying an academic paper with its Table of Contents sidebar and unified toolbar](docs/assets/verso-hero.png)
*Verso rendering a Typst-compiled technical note with its AppKit sidebar outline and native `PDFKit` canvas.*

```bash
# Open a PDF, jump from a LaTeX/Typst editor to line 142, and keep reading across rebuilds:
open -a Verso paper.pdf
/Applications/Verso.app/Contents/SharedSupport/displayline 142 paper.pdf paper.tex
# -> opens verso://sync?line=142&pdf=.../paper.pdf&file=.../paper.tex
# -> reloads automatically on rebuild while keeping page, zoom, and scroll offset
# -> Cmd+Shift+Click in the PDF jumps back to VS Code, Cursor, Zed, Neovim, or Emacs
```

## Quick Start

### Install the prebuilt app (macOS 27.0+, Apple Silicon)

1. Download `Verso-0.2.0-arm64-macOS.zip` from [GitHub Releases](https://github.com/juliandzzz/Verso/releases/tag/v0.2.0), unzip it, and move `Verso.app` into `/Applications`.
2. Because `v0.2.0` is ad-hoc signed rather than Apple-notarized, Gatekeeper blocks first launch unless you clear quarantine (verify the SHA-256 checksum on the release page first, or build from source below instead):

```bash
xattr -dr com.apple.quarantine /Applications/Verso.app
open -a Verso paper.pdf
```

### Build from source

Building requires Apple Silicon macOS with Xcode (Swift 6, macOS 27 SDK, `actool`) and a Rust toolchain (`cargo`).

```bash
./build.sh           # Build Rust verso-core (release) + Debug Verso.app
./build.sh -R -r     # Build Release Verso.app and launch it
./build.sh -R paper.pdf
```

Run both test suites:

```bash
(cd crates/verso-core && cargo test)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## How It Works

![Isometric pipeline diagram of Verso showing Rust verso-core, native PDFView tiling, hardware Core Animation paper toning and overlays, AppKit Liquid Glass shell, and SkimNotes sidecar](docs/assets/verso-pipeline.svg)
*Rendering and sync pipeline: `verso-core` indexes full-text search and SyncTeX/Typst locations in Rust, Apple's native `PDFView` handles tiled rendering, zooming, text selection, and links, `PaperToneOverlayView` and `PDFPageOverlayViewProvider` layer hardware-blended paper tones and reading overlays, and AppKit drives the Liquid Glass window shell with live-scroll SwiftUI deferral.*

### Hardware-Blended Paper Tones

![Side-by-side comparison of Verso's four paper tones: Original, Warm Paper, Dark Invert, and Dark Sepia](docs/assets/verso-paper-tones.png)
*The same page rendered across Verso's four paper tones (`Original`, `Warm Paper`, `Dark Invert`, `Dark Sepia`) using a zero-`CIFilter` Core Animation blend overlay (`multiplyBlendMode` / `differenceBlendMode`).*

## Editor Sync & Notes

- **Forward sync (editor to PDF):** Point your editor at `/Applications/Verso.app/Contents/SharedSupport/displayline` (or `./scripts/displayline` in a source checkout). It accepts Skim-compatible flags (`-r`, `-b`, `-g`, `-o`) and opens `verso://sync?line=<line>&pdf=<pdf>[&file=<source>]`.
- **Inverse sync (PDF to editor):** `Cmd+Shift+Click` text in Verso. Built-in presets in Settings (`Cmd+,`) cover VS Code, Cursor, Zed, Neovim (`nvr`), Emacs (`emacsclient`), or a custom command with `%file` and `%line` placeholders.
- **Sync mechanisms:** LaTeX uses native Rust `.synctex` / `.synctex.gz` parsing. Typst uses heuristic matching against sibling `<stem>.typ` or `main.typ` via `typst-syntax` AST and page-text anchors (Typst does not emit `.synctex`, so accuracy depends on matching text).
- **Hot reload:** Enabled by default (`verso.autoReloadEnabled`); watches the parent directory for atomic writes from `pdflatex`, `latexmk`, or `typst watch`, validates `%%EOF`, and restores page index, zoom scale, and scroll offset.
- **SkimNotes & reading tools:** Reads and writes Skim-compatible extended attributes and `.pdfd` bundles via the bundled `SkimNotes` library (`Packages/SkimNotes`), exports notes to Markdown, JSON, Plain Text, or a flattened embedded PDF, and includes Split PDF, Reading Bar, Snapshots, Bookmarks, Overview thumbnails, and Presentation mode.

## Verso vs. Alternatives

| Criterion | Verso | Skim | macOS Preview | Sioyek |
| --- | --- | --- | --- | --- |
| Renderer | Native `PDFKit` (`PDFView`) + hardware CA blend tones | `PDFKit` (`PDFView`) | `PDFKit` (`PDFView`) | MuPDF + OpenGL |
| LaTeX / Typst sync | Native `.synctex(.gz)` + heuristic Typst AST/anchor sync | Native SyncTeX | None | SyncTeX via external config |
| Annotations & notes | SkimNotes xattr/`.pdfd` read/write + MD/JSON/TXT export | Native SkimNotes | Standard embedded PDF annotations | Separate SQLite database |
| Forms, signatures, editing | Not supported | Limited | Full forms, signatures, page edits | Not supported |
| Platform & maturity | Apple Silicon, macOS 27.0+ only; `v0.2.0` ad-hoc signed | Intel + Apple Silicon macOS; mature, notarized | Built into macOS | macOS, Linux, Windows; mature |

Choose **Skim** if you need Intel Macs, macOS 26 or earlier, notarized builds, or AppleScript automation. Choose **Preview** if you fill forms, sign PDFs, or rearrange pages. Choose **Sioyek** if you want cross-platform keyboard-first navigation or portal windows on Linux/Windows.

## When NOT to Use Verso

- **macOS 26 or earlier, Intel Macs, Linux, or Windows:** `Package.swift` sets the deployment target to macOS 27.0 (`arm64`, using macOS 26+ `NSGlassEffectView` APIs), and releases ship Apple Silicon binaries only.
- **PDF editing, forms, signatures, or OCR:** Verso is a reader and annotator; it does not edit page content, fill interactive AcroForms, sign documents, or run OCR.
- **Notarized enterprise distribution or OSI open-source reuse:** `v0.2.0` is ad-hoc signed and licensed under source-available [MITNC-1.0](LICENSE) (not an OSI-approved license).
- **Cloud sync or mobile companions:** Bookmarks, reading positions, disk cache, and SkimNotes are stored strictly locally.

## Further Reading

- Architecture, module dependency DAG, and contributor/agent invariants: [AGENTS.md](AGENTS.md)
- Prebuilt releases and SHA-256 checksums: [GitHub Releases](https://github.com/juliandzzz/Verso/releases)

## License

MIT + NO CLAUDE License (`MITNC-1.0`). See [LICENSE](LICENSE).
