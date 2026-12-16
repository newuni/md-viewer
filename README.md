# MDViewer

Native macOS Markdown preview utility with Finder Quick Look support.

## Why

macOS preview support for `.md` files is inconsistent across tools and workflows. `MDViewer` provides:

- A lightweight native Markdown viewer app.
- A Quick Look extension to preview Markdown directly in Finder.
- A small CLI (`md-viewer`) for opening files or exporting HTML.

## Features

- GitHub-grade rendering: cmark-gfm (the parser behind GitHub's Markdown) produces the HTML, shown in WebKit with a careful stylesheet in the app, Quick Look and HTML export alike.
- Three views per window, from the toolbar or `Cmd+1` / `Cmd+2` / `Cmd+3`: **Preview** (rendered), **Markup** (the Markdown text with headings, emphasis, code and links styled but their markers visible, images previewed below their markup) and **Source** (the file as text, with line numbers and syntax colours). Switching keeps your place, and the outline, find and heading links work in all three.
- Theme + appearance + typography controls (System/GitHub/Solarized/Dracula, Light/Dark/System, body/code sizes).
- Render `.md` and `.markdown` files with app-level viewing.
- Quick Look extension (`space` in Finder) for Markdown previews.
- Self-contained HTML export (local images inlined) from the app's Command Palette and the CLI.
- HTML sanitization plus a Content Security Policy; page scripts run only for Mermaid documents.
- Heading anchors generated the way GitHub does (accents kept), so README tables of contents work.
- GitHub alerts (`> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`), footnotes and task-list checkboxes.
- Syntax highlighting for fenced code blocks (Swift, JS/TS, Python, shell, SQL, JSON, YAML, TOML, Rust, Go, Kotlin/Java, C family, Ruby, PHP, CSS, HTML/XML, Dockerfile, diff).
- Local images next to the document are shown in the app, Quick Look and exported HTML.
- Links to other Markdown files open them in MDViewer; web links open in the browser; other local files are revealed in Finder.
- Mermaid diagrams that follow the selected theme and appearance.
- Live preview refresh when the source file changes on disk.
- Find-in-document (`Cmd+F`) with next/previous navigation and case-sensitive toggle.
- Collapsible outline sidebar for heading navigation (`h1`-`h4`) with active-section sync while you scroll.
- Copy-link action for headings directly from the outline context menu.
- Command Palette (`Cmd+K`) for quick actions (views/outline/theme/fast mode/open/export/reading mode/paste preview).
- Ultra-clean Reading Mode (`Ctrl+Cmd+R`) with centered text and hidden chrome.
- Quick paste-preview (`Cmd+Shift+V`) to open Markdown from clipboard without creating a file.
- Typography zoom shortcuts (`Cmd+=`, `Cmd+-`, `Cmd+0`).
- Large-file handling: files of 500 KB or more open in Fast Mode (no syntax highlighting or outline); toggle it from the Command Palette, or from the banner shown for files of 5 MB or more.
- Front matter support (`--- ... ---`) without rendering it as document content.
- GitHub Flavored Markdown: tables with column alignment, task lists, strikethrough, autolinks.
- Enriched Quick Look preview metadata (title/description/keywords extraction).

Mermaid diagrams load the Mermaid runtime from jsDelivr, so they need a network connection. Documents with diagrams are the only ones where page scripts run, and only the renderer's own script is allowed.

## Requirements

- macOS 14+
- Xcode (full app build)
- Swift 6.0+ (the Command Line Tools are enough for `swift test`, the CLI and the visual snapshots)

## Local development

1. Install dependencies:

```bash
brew install xcodegen
```

2. Generate Xcode project:

```bash
./scripts/generate_xcodeproj.sh
```

3. Build/test core package:

```bash
swift test
```

4. Open project:

```bash
open MDViewer.xcodeproj
```

### Visual snapshots

`Fixtures/visual/` holds demanding Markdown documents (typography, nested lists, code in many languages, tables, quotes and alerts, a GitHub-style README, Mermaid, edge cases). Render them the way the app does and review the result:

```bash
swift run md-viewer-snapshots
open artifacts/visual/index.html
```

The gallery shows each fixture in light and dark as MDViewer displays it: a WKWebView loading the page with the document's own URL as base, local images inlined. Options: `--only 03-code,04-tables`, `--themes system,github,solarized,dracula`, `--appearances light,dark`, `--modes rendered,markup,source`, `--width 1000`. It needs a logged-in macOS session (it draws offscreen windows). `swift test` runs structural checks over the same fixtures: every code line survives, no Markdown syntax is left on screen, every in-page link has a target, and the Markup and Source views show every line of the file verbatim.

## CLI usage

```bash
swift run md-viewer --help
swift run md-viewer README.md                                 # open in MDViewer
swift run md-viewer --export-html README.md -o README.html    # self-contained HTML, local images inlined
swift run md-viewer --export-html README.md -o README.html --view source   # or markup
```

## Installation from releases

Each release publishes `MDViewer.app.zip` and `MDViewer.app.zip.sha256`. With the GitHub CLI:

```bash
gh release download --repo newuni/md-viewer --pattern 'MDViewer.app.zip*' --dir ~/Downloads
cd ~/Downloads && shasum -a 256 MDViewer.app.zip && cat MDViewer.app.zip.sha256   # both hashes must match
ditto -x -k MDViewer.app.zip /Applications
```

This project currently ships unsigned and not notarized binaries. On first run, Gatekeeper may block the app. If needed:

```bash
xattr -dr com.apple.quarantine /Applications/MDViewer.app
```

Release builds open and render documents, but Finder does not load the Quick Look extension from an unsigned app (see below).

## Quick Look behavior

Pressing `space` in Finder should render Markdown directly with the extension. The `Open with MDViewer` button is system UI and cannot be removed, but you should not need to click it for preview.

Important: Quick Look extensions are only loaded when the host app is properly code-signed. Unsigned release builds can still open files, but Finder may fallback to plain text preview.
For local development, open the Xcode project and set a team in `Signing & Capabilities` for `MDViewerApp` and `MDViewerQuickLookExtension`.

If Finder still shows plain text preview, refresh Quick Look services:

```bash
qlmanage -r
qlmanage -r cache
killall Finder
pluginkit -m -A -D -p com.apple.quicklook.preview | grep com.newuni.mdviewer.quicklook
```

## Open source

- License: MIT
- Contributions: see `CONTRIBUTING.md`
- Security policy: see `SECURITY.md`

## Roadmap

See [roadmap.md](roadmap.md).
