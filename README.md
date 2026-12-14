# MDViewer

Native macOS Markdown preview utility with Finder Quick Look support.

## Why

macOS preview support for `.md` files is inconsistent across tools and workflows. `MDViewer` provides:

- A lightweight native Markdown viewer app.
- A Quick Look extension to preview Markdown directly in Finder.
- A small CLI (`md-viewer`) for opening files or exporting HTML.

## Features

- GitHub-grade rendering: cmark-gfm (the parser behind GitHub's Markdown) produces the HTML, shown in WebKit with a careful stylesheet in the app, Quick Look and HTML export alike.
- Theme + appearance + typography controls (System/GitHub/Solarized/Dracula, Light/Dark/System, body/code sizes).
- Automatic render tiers (`small`/`medium`/`large`/`huge`) with manual Fast Mode override.
- Render `.md` and `.markdown` files with app-level viewing.
- Quick Look extension (`space` in Finder) for Markdown previews.
- HTML export from CLI for debugging and integrations.
- HTML sanitization plus a Content Security Policy; page scripts run only for Mermaid documents.
- Heading anchors generated the way GitHub does (accents kept), so README tables of contents work.
- GitHub alerts (`> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`), footnotes and task-list checkboxes.
- Syntax highlighting for fenced code blocks (Swift, JS/TS, Python, shell, SQL, JSON, YAML, TOML, Rust, Go, Kotlin/Java, C family, Ruby, PHP, CSS, HTML/XML, Dockerfile, diff).
- Local images next to the document are shown in the app, Quick Look and exported HTML.
- Links to other Markdown files open them in MDViewer; web links open in the browser.
- Mermaid diagrams that follow the selected theme and appearance.
- Live preview refresh when the source file changes on disk.
- Find-in-document (`Cmd+F`) with next/previous navigation and case-sensitive toggle.
- Collapsible outline sidebar for heading navigation (`h1`-`h4`) with active-section sync while you scroll.
- Copy-link action for headings directly from the outline context menu.
- Command Palette (`Cmd+K`) for quick actions (outline/theme/fast mode/open/export/reading mode/paste preview).
- Ultra-clean Reading Mode (`Ctrl+Cmd+R`) with centered text and hidden chrome.
- Quick paste-preview (`Cmd+Shift+V`) to open Markdown from clipboard without creating a file.
- Typography zoom shortcuts (`Cmd+=`, `Cmd+-`, `Cmd+0`).
- Large-file handling with automatic tiers and optional manual fast mode override.
- Front matter support (`--- ... ---`) without rendering it as document content.
- GitHub Flavored Markdown: tables with column alignment, task lists, strikethrough, autolinks.
- Enriched Quick Look preview metadata (title/description/keywords extraction).

Mermaid rendering is provided in HTML mode and uses the Mermaid browser runtime from jsDelivr.

## Requirements

- macOS 14+
- Xcode (full app build)
- Swift 6.0+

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

The gallery shows each fixture in light and dark as MDViewer displays it: a WKWebView loading the page with the document's own URL as base, local images inlined. Options: `--only 03-code,04-tables`, `--themes system,github,solarized,dracula`, `--appearances light,dark`, `--width 1000`. It needs a logged-in macOS session (it draws offscreen windows). `swift test` runs structural checks over the same fixtures: every code line survives, no Markdown syntax is left on screen and every in-page link has a target.

## CLI usage

```bash
swift run md-viewer --help
swift run md-viewer README.md
swift run md-viewer --export-html README.md -o README.html
```

## Installation from releases

Each release publishes `MDViewer.app.zip` and `MDViewer.app.zip.sha256`.

This project currently ships unsigned and not notarized binaries. On first run, Gatekeeper may block the app.

If needed:

```bash
xattr -dr com.apple.quarantine /Applications/MDViewer.app
```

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
