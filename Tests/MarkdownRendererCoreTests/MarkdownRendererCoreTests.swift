import Foundation
import Testing
@testable import MarkdownRendererCore

struct MarkdownRendererCoreTests {
    private let renderer = MarkdownRenderer()

    @Test
    func rendersHeadingsAndLists() throws {
        let markdown = """
        # Title

        - One
        - Two
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<h1 id=\"title\">Title</h1>"))
        #expect(html.contains("<ul>"))
        // Tight list: items are not wrapped in paragraphs.
        #expect(html.contains("<li>One</li>"))
    }

    @Test
    func rendersCodeFence() throws {
        let markdown = """
        ```swift
        let x = 1
        ```
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<pre><code"))
        #expect(html.contains("let x = 1"))
    }

    @Test
    func rendersTables() throws {
        let markdown = """
        | Name | Value |
        | ---- | ----- |
        | A    | 1     |
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<table>"))
        #expect(html.contains(#"<td class="mdv-nowrap">1</td>"#))
    }

    @Test
    func sanitizesScriptTags() throws {
        let markdown = """
        # Hello
        <script>alert('xss')</script>
        """

        let html = try renderer.render(markdown: markdown)

        #expect(!html.localizedCaseInsensitiveContains("<script"))
        #expect(html.contains("<h1 id=\"hello\">Hello</h1>"))
    }

    @Test
    func handlesEmptyInput() throws {
        let html = try renderer.render(markdown: "")

        #expect(html.contains("<!doctype html>"))
        #expect(html.contains("<body>"))
    }

    @Test
    func rendersFromFileURL() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("md-viewer-tests-\(UUID().uuidString)")
            .appendingPathExtension("md")

        try "# File Title\n\nBody from file.".write(to: fileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let rendered = try renderer.renderDocument(fileURL: fileURL)

        #expect(rendered.metadata.title == "File Title")
        #expect(rendered.html.contains("Body from file."))
    }

    @Test
    func fileURLRendererRejectsNonFileURLs() throws {
        let remoteURL = try #require(URL(string: "https://example.com/readme.md"))

        do {
            _ = try renderer.renderDocument(fileURL: remoteURL)
            #expect(Bool(false), "Expected invalidFileURL error")
        } catch let error as MarkdownRenderError {
            switch error {
            case let .invalidFileURL(url):
                #expect(url == remoteURL)
            default:
                #expect(Bool(false), "Unexpected MarkdownRenderError: \(error.localizedDescription)")
            }
        }
    }

    @Test
    func fileURLRendererRejectsNonUTF8Content() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("md-viewer-tests-bin-\(UUID().uuidString)")
            .appendingPathExtension("md")

        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        do {
            _ = try renderer.renderDocument(fileURL: fileURL)
            #expect(Bool(false), "Expected unsupportedEncoding error")
        } catch let error as MarkdownRenderError {
            switch error {
            case let .unsupportedEncoding(url):
                #expect(url == fileURL)
            default:
                #expect(Bool(false), "Unexpected MarkdownRenderError: \(error.localizedDescription)")
            }
        }
    }

    @Test
    func supportsUTF8Characters() throws {
        let markdown = "# Cancion\n\nHola, senor. Manana llegara el avion."
        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("Cancion"))
        #expect(html.contains("Manana"))
    }

    @Test
    func generatesHeadingAnchorsForTOCLinks() throws {
        let markdown = """
        ## Indice

        1. [Requisitos previos](#requisitos-previos)

        ## Requisitos previos
        ## Requisitos previos
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("href=\"#requisitos-previos\""))
        #expect(html.contains("<h2 id=\"requisitos-previos\">Requisitos previos</h2>"))
        // GitHub numbers repeated headings from 1.
        #expect(html.contains("<h2 id=\"requisitos-previos-1\">Requisitos previos</h2>"))
    }

    @Test
    func largeFileRendering() throws {
        let markdown = String(repeating: "- line\n", count: 170_000)
        #expect(markdown.utf8.count > 1_000_000)

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<ul>"))
        #expect(html.count > 1_000_000)
    }

    @Test
    func highlightsSwiftCodeBlocks() throws {
        let markdown = """
        ```swift
        let total = 42
        // note
        if total > 10 { return }
        ```
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("class=\"tok-keyword\">let</span>"))
        #expect(html.contains("class=\"tok-number\">42</span>"))
        #expect(html.contains("class=\"tok-comment\">// note</span>"))
    }

    @Test
    func rendersMermaidFencesAsHTMLDiagrams() throws {
        let markdown = """
        ```mermaid
        graph TD
            Start --> Stop
        ```
        """

        let rendered = try renderer.renderDocument(markdown: markdown)

        #expect(rendered.html.contains("<pre class=\"mdv-mermaid\">"))
        #expect(rendered.html.contains("graph TD"))
        #expect(rendered.html.contains("Start --&gt; Stop"))
        #expect(rendered.html.contains("import mermaid from \"https://cdn.jsdelivr.net/npm/mermaid@11.13.0/dist/mermaid.esm.min.mjs\""))
    }

    @Test
    func includesDocumentMetadataTags() throws {
        let markdown = """
        # Build release docs

        This markdown file describes release automation.
        """

        let rendered = try renderer.renderDocument(markdown: markdown, title: "fallback.md")

        #expect(rendered.metadata.title == "Build release docs")
        #expect(rendered.metadata.description.contains("release automation"))
        #expect(rendered.headings.contains(where: { $0.level == 1 && $0.anchor == "build-release-docs" }))
        #expect(rendered.html.contains("<meta name=\"description\""))
        #expect(rendered.html.contains("<meta name=\"keywords\""))
    }

    @Test
    func canDisableTOCExtractionWhileKeepingAnchors() throws {
        let markdown = """
        ## Section one
        """

        let rendered = try renderer.renderDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(tocExtractionEnabled: false)
        )

        #expect(rendered.headings.isEmpty)
        #expect(rendered.html.contains("<h2 id=\"section-one\">Section one</h2>"))
    }

    @Test
    func fastModeDisablesHighlightAndTOC() throws {
        let markdown = """
        ## Heading

        ```swift
        let total = 42
        ```
        """

        let rendered = try renderer.renderDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(
                syntaxHighlightingEnabled: true,
                tocExtractionEnabled: true,
                fastMode: true
            )
        )

        #expect(rendered.headings.isEmpty)
        #expect(!rendered.html.contains("class=\"tok-keyword\">"))
        #expect(rendered.html.contains("<h2 id=\"heading\">Heading</h2>"))
    }

    @Test
    func stripsFrontMatterFromRenderedBodyAndUsesItAsMetadata() throws {
        let markdown = """
        ---
        title: Real title from front matter
        description: Custom metadata description
        tags: [docs, api]
        ---

        # Body heading

        Content body.
        """

        let rendered = try renderer.renderDocument(markdown: markdown, title: "fallback.md")

        #expect(rendered.metadata.title == "Real title from front matter")
        #expect(rendered.metadata.description == "Custom metadata description")
        #expect(rendered.metadata.keywords == ["docs", "api"])
        #expect(!rendered.html.contains("title: Real title from front matter"))
        #expect(rendered.html.contains("<h1 id=\"body-heading\">Body heading</h1>"))
    }

    @Test
    func supportsCoreGitHubFlavoredMarkdownConstructs() throws {
        let markdown = """
        - [ ] Pending
        - [x] Done

        ~~strikethrough~~

        | Col A | Col B |
        | ----- | ----- |
        | 1     | 2     |
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("type=\"checkbox\""))
        #expect(html.contains("<del>strikethrough</del>"))
        #expect(html.contains("<table>"))
    }

    @Test
    func autolinksPlainURLs() throws {
        let markdown = "Visit https://example.com/docs for details."

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<a href=\"https://example.com/docs\">https://example.com/docs</a>"))
    }

    @Test
    func autolinkKeepsTrailingPunctuationOutsideAnchor() throws {
        let markdown = "See https://example.com/docs, then continue."

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<a href=\"https://example.com/docs\">https://example.com/docs</a>, then continue."))
    }

    @Test
    func autolinkSkipsURLsInCodeAndExistingLinks() throws {
        let markdown = """
        Use `https://example.com/inline` inside code.

        [Existing](https://example.com/already-linked)

        ```
        https://example.com/fenced
        ```
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<code>https://example.com/inline</code>"))
        #expect(html.contains("href=\"https://example.com/already-linked\""))
        #expect(!html.contains("href=\"<a href=\""))
        #expect(html.contains("<pre><code>https://example.com/fenced"))
    }

    @Test
    func sanitizesJavaScriptLinksAndInlineEventHandlers() throws {
        let markdown = #"""
        <a href="javascript:alert('x')" onclick="evil()">click</a>
        <img src='javascript:alert(1)' onerror='evil()'>
        """#

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("href=\"#\""))
        #expect(html.contains("src='#'"))
        #expect(!html.localizedCaseInsensitiveContains("onclick="))
        #expect(!html.localizedCaseInsensitiveContains("onerror="))
    }

    @Test
    func sanitizesUnquotedAndObfuscatedPayloads() throws {
        let markdown = """
        <img src=x onerror=alert(1)>

        <svg/onload=alert(2)>

        <a href="java\tscript:alert(3)">tab</a>

        <a href="&#106;avascript&colon;alert(4)">entities</a>

        <a href=" JAVASCRIPT:alert(5)">spaces</a>

        <iframe src="https://example.com"></iframe>

        <meta http-equiv="refresh" content="0;url=https://example.com">

        <object data="data:text/html,evil"><p>fallback</p></object>

        <svg><a><animate attributeName="href" values="javascript:alert(6)"/></a></svg>
        """

        let html = try renderer.render(markdown: markdown)
        let body = html.components(separatedBy: "<body").last ?? html

        #expect(!body.localizedCaseInsensitiveContains("onerror"))
        // Not a tag for CommonMark (or GitHub): it is shown as escaped text.
        #expect(!body.contains("<svg/onload"))
        #expect(body.contains("&lt;svg/onload=alert(2)&gt;"))
        #expect(!body.localizedCaseInsensitiveContains("script:"))
        #expect(!body.localizedCaseInsensitiveContains("<iframe"))
        #expect(!body.localizedCaseInsensitiveContains("<meta"))
        #expect(!body.localizedCaseInsensitiveContains("<object"))
        #expect(!body.localizedCaseInsensitiveContains("<animate"))
        #expect(body.contains("<p>fallback</p>"))
        #expect(body.contains("<img src=\"x\">"))

        // Like a browser, an unclosed iframe swallows the rest of the document.
        let unclosed = HTMLSanitizer.sanitize("<p>before</p><iframe src=x><img src=x onerror=alert(1)>")
        #expect(unclosed == "<p>before</p>")
    }

    @Test
    func sanitizerFollowsBrowserCommentAndQuoteRules() throws {
        let payloads = [
            "<!--> <img src=x onerror=alert(1)> -->",
            "<b a\"> <img src=x onerror=alert(1)> \"</b>",
            "<p title='>'><img src=x onerror=alert(1)></p>",
            "<script>alert(1)</script><p>after</p>",
            "<SCRIPT >alert(1)</SCRIPT ><p>after</p>"
        ]

        for payload in payloads {
            let sanitized = HTMLSanitizer.sanitize(payload)
            #expect(!sanitized.localizedCaseInsensitiveContains("onerror"), "\(payload) -> \(sanitized)")
            #expect(!sanitized.localizedCaseInsensitiveContains("alert(1)</script"), "\(payload) -> \(sanitized)")
        }
        #expect(HTMLSanitizer.sanitize("<script>alert(1)</script><p>after</p>") == "<p>after</p>")
    }

    @Test
    func sanitizerKeepsSafeMarkupUntouched() throws {
        let safe = #"<p class="note" data-x='1'>Hi <a href="https://example.com/?a=1&amp;b=2">link</a> <img src="data:image/png;base64,AAAA" alt=""> <input type="checkbox" disabled="" /></p><!-- note -->"#
        #expect(HTMLSanitizer.sanitize(safe) == safe.replacingOccurrences(of: "<!-- note -->", with: ""))
        #expect(HTMLSanitizer.sanitize("a < b and c > d") == "a < b and c > d")
    }

    @Test
    func contentSecurityPolicyAllowsOnlyRendererScripts() throws {
        let plain = try renderer.renderDocument(markdown: "# Plain")
        #expect(!plain.requiresJavaScript)
        #expect(plain.html.contains("http-equiv=\"Content-Security-Policy\""))
        #expect(plain.html.contains("script-src 'none'"))

        let diagram = try renderer.renderDocument(markdown: """
        ```mermaid
        graph TD; A-->B
        ```
        """)
        #expect(diagram.requiresJavaScript)
        let nonce = try #require(diagram.html.firstMatch(of: /nonce="([0-9A-F]+)"/)?.1)
        #expect(diagram.html.contains("script-src 'nonce-\(nonce)' https://cdn.jsdelivr.net"))
    }

    @Test
    func autolinkExcludesTrailingParentheses() throws {
        let markdown = "See (https://example.com/path)."

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("(<a href=\"https://example.com/path\">https://example.com/path</a>)."))
    }

    @Test
    func preservesExistingHeadingIDs() throws {
        let markdown = #"""
        <h2 id="custom-anchor">Section</h2>
        """#

        let rendered = try renderer.renderDocument(markdown: markdown)

        #expect(rendered.html.contains("<h2 id=\"custom-anchor\">Section</h2>"))
        #expect(rendered.headings.contains(where: { $0.anchor == "custom-anchor" }))
    }

    @Test
    func frontMatterSupportsFoldedDescriptionLines() throws {
        let markdown = """
        ---
        title: Release Notes
        description: First line
          second line
        keywords: swift, markdown
        ---

        Body section.
        """

        let rendered = try renderer.renderDocument(markdown: markdown)

        #expect(rendered.metadata.title == "Release Notes")
        #expect(rendered.metadata.description == "First line second line")
        #expect(rendered.metadata.keywords.contains("swift"))
        #expect(rendered.metadata.keywords.contains("markdown"))
    }

    @Test
    func fileURLRendererWrapsUnreadablePathErrors() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("md-viewer-missing-\(UUID().uuidString).md")

        do {
            _ = try renderer.renderDocument(fileURL: missing)
            #expect(Bool(false), "Expected unreadableFile error")
        } catch let error as MarkdownRenderError {
            switch error {
            case let .unreadableFile(url, underlying):
                #expect(url == missing)
                #expect(!underlying.localizedDescription.isEmpty)
            default:
                #expect(Bool(false), "Unexpected MarkdownRenderError: \(error.localizedDescription)")
            }
        }
    }

    @Test
    func headingSlugsFollowGitHub() {
        #expect(HeadingSlugger.baseSlug(for: "Instalación rápida") == "instalación-rápida")
        #expect(HeadingSlugger.baseSlug(for: "API & SDK (v2)") == "api--sdk-v2")
        #expect(HeadingSlugger.baseSlug(for: "snake_case and kebab-case") == "snake_case-and-kebab-case")
        #expect(HeadingSlugger.baseSlug(for: "🚀 Launch") == "-launch")
        #expect(HeadingSlugger.baseSlug(for: "!!!") == "section")

        var slugger = HeadingSlugger()
        #expect(slugger.slug(for: "Notes") == "notes")
        #expect(slugger.slug(for: "Notes") == "notes-1")
        #expect(slugger.slug(for: "Notes") == "notes-2")
    }

    @Test
    func headingsKeepInlineFormattingAndAnchorFromPlainText() throws {
        let rendered = try renderer.renderDocument(markdown: "## The `render()` call is **fast**")

        #expect(rendered.html.contains(#"<h2 id="the-render-call-is-fast">The <code>render()</code> call is <strong>fast</strong></h2>"#))
        #expect(rendered.headings.first?.text == "The render() call is fast")
    }

    @Test
    func escapesAngleBracketsInTextAndCode() throws {
        let markdown = """
        Generic `Vec<String>` and a literal <User | null> in text.

        ```ts
        function f(): Promise<User | null> { return null }
        ```
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("<code>Vec&lt;String&gt;</code>"))
        #expect(html.contains(#"<span class="tok-type">Promise</span>&lt;<span class="tok-type">User</span>"#))
        #expect(!html.contains("Promise<User"))
    }

    @Test
    func turnsGitHubAlertsIntoCallouts() throws {
        let markdown = """
        > [!WARNING]
        > Back up first.

        > [!tip]
        >
        > Second paragraph form.

        > A plain quote with [!NOTE] inside.
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains(#"<div class="markdown-alert markdown-alert-warning">"#))
        #expect(html.contains("Warning</p>\n<p>Back up first.</p>\n</div>"))
        #expect(html.contains(#"<div class="markdown-alert markdown-alert-tip">"#))
        #expect(html.contains("<p>Second paragraph form.</p>"))
        #expect(!html.contains("[!WARNING]"))
        #expect(!html.contains("[!tip]"))
        #expect(html.contains("<blockquote>\n<p>A plain quote with [!NOTE] inside.</p>\n</blockquote>"))
    }

    @Test
    func tableCellsKeepAlignmentAndShortValuesOnOneLine() throws {
        let markdown = """
        | Left | Right |
        | :--- | ----: |
        | 2026-01-10 | A cell with a much longer sentence that may wrap |
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains(#"<td style="text-align: left" class="mdv-nowrap">2026-01-10</td>"#))
        #expect(html.contains(#"<td style="text-align: right">A cell with a much longer sentence that may wrap</td>"#))
    }

    @Test
    func rendersFootnotes() throws {
        let markdown = """
        Claim[^1].

        [^1]: Source.
        """

        let html = try renderer.render(markdown: markdown)

        #expect(html.contains("data-footnote-ref"))
        #expect(html.contains(#"class="footnotes""#))
        #expect(html.contains("Source."))
    }

    @Test
    func highlighterKeepsEveryCharacterAndEscapesIt() {
        let code = #"let s = "a<b" // x && y"#
        let escaped = code
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")

        let highlighted = SyntaxHighlighter.highlight(escapedCode: escaped, language: "swift")
        let visibleText = highlighted
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")

        #expect(visibleText == code)
        #expect(highlighted.contains(#"<span class="tok-keyword">let</span>"#))
        #expect(highlighted.contains(#"<span class="tok-string">"a&lt;b"</span>"#))
        #expect(highlighted.contains(#"<span class="tok-comment">// x &amp;&amp; y</span>"#))
    }

    @Test
    func highlighterLeavesUnknownLanguagesAndRawMarkupAlone() {
        #expect(SyntaxHighlighter.highlight(escapedCode: "a &lt; b", language: "brainfuck") == "a &lt; b")
        #expect(SyntaxHighlighter.highlight(escapedCode: "<b>x</b>", language: "swift") == "<b>x</b>")
        #expect(SyntaxHighlighter.highlight(escapedCode: "x", language: nil) == "x")
    }

    @Test
    func embedsLocalImagesAsDataURLs() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "mdv-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appending(path: "img"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let documentURL = directory.appending(path: "README.md")
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>"#
        try Data(svg.utf8).write(to: directory.appending(path: "img/logo one.svg"))
        try Data("not an image".utf8).write(to: directory.appending(path: "notes.txt"))

        let markdown = """
        ![Logo](img/logo%20one.svg) ![Remote](https://example.com/a.png) ![Missing](img/none.png) ![Text](notes.txt)
        """
        let rendered = try renderer.renderDocument(markdown: markdown)
        let embedded = renderer.embeddingLocalImages(in: rendered, relativeTo: documentURL)

        #expect(embedded.html.contains("src=\"data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())\""))
        #expect(embedded.html.contains(#"src="https://example.com/a.png""#))
        #expect(embedded.html.contains(#"src="img/none.png""#))
        #expect(embedded.html.contains(#"src="notes.txt""#))

        let overBudget = renderer.embeddingLocalImages(in: rendered, relativeTo: documentURL, byteBudget: 4)
        #expect(overBudget.html.contains(#"src="img/logo%20one.svg""#))
    }

    @Test
    func themesExposeTheirPageBackground() {
        #expect(MarkdownTheme.github.pageBackgroundHex(dark: false) == "#ffffff")
        #expect(MarkdownTheme.github.pageBackgroundHex(dark: true) == "#0d1117")
        #expect(MarkdownRenderer().renderTheme(.dracula).contains(MarkdownTheme.dracula.pageBackgroundHex(dark: true)))
    }

    @Test
    func appearanceIsAppliedToTheRootElement() throws {
        let dark = try renderer.render(markdown: "x", options: MarkdownRenderOptions(appearance: .dark))
        let system = try renderer.render(markdown: "x", options: MarkdownRenderOptions(appearance: .system))

        #expect(dark.contains(#"<html lang="en" class="theme-dark">"#))
        #expect(system.contains(#"<html lang="en">"#))
        #expect(system.contains("@media (prefers-color-scheme: dark)"))
    }

    @Test
    func searchableTextStaysOutOfThePage() throws {
        let html = try renderer.render(markdown: "# Title\n\nBody")

        #expect(html.contains(#"<div id="mdv-search-shadow" hidden>"#))
    }
}

private extension MarkdownRenderer {
    func renderTheme(_ theme: MarkdownTheme) -> String {
        (try? render(markdown: "x", options: MarkdownRenderOptions(theme: theme, appearance: .dark))) ?? ""
    }
}

