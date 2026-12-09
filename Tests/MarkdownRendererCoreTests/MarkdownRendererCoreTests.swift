import Foundation
import Testing
@testable import MarkdownRendererCore
#if canImport(AppKit)
import AppKit
#endif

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
        #expect(html.contains("<li><p>One</p>"))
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
        #expect(html.contains("<td>1</td>"))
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
        #expect(html.contains("<h2 id=\"requisitos-previos-2\">Requisitos previos</h2>"))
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

        #expect(rendered.html.contains("<pre class=\"mermaid\">"))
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
        #expect(!body.localizedCaseInsensitiveContains("onload"))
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

#if canImport(AppKit)
    @Test
    func nativeRenderProducesAttributedStringAndHeadingOffsets() throws {
        let markdown = """
        # Intro

        Paragraph body.

        ## Details

        More text.
        """

        let rendered = try renderer.renderNativeDocument(markdown: markdown)

        #expect(rendered.attributedString.length > 0)
        #expect(rendered.attributedString.string.contains("Paragraph body."))
        #expect(rendered.headings.count == 2)
        #expect(rendered.headings[0].anchor == "intro")
        #expect((rendered.headings[0].characterOffset ?? -1) >= 0)
        #expect((rendered.headings[1].characterOffset ?? -1) >= 0)
    }

    @Test
    func nativeFastModeDisablesTOCExtraction() throws {
        let markdown = """
        ## Section one
        """

        let rendered = try renderer.renderNativeDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(
                syntaxHighlightingEnabled: true,
                tocExtractionEnabled: true,
                fastMode: true
            )
        )

        #expect(rendered.headings.isEmpty)
    }

    @Test
    func nativeRenderDoesNotExposeSearchableShadowText() throws {
        let token = "UNIQUE_NATIVE_SHADOW_TOKEN"
        let markdown = """
        # Heading

        Body \(token)
        """

        let rendered = try renderer.renderNativeDocument(markdown: markdown)
        let occurrences = rendered.attributedString.string.components(separatedBy: token).count - 1

        #expect(occurrences == 1)
    }

    @Test
    func nativeRenderAddsBreathingRoomBeforeHeadings() throws {
        let markdown = """
        Intro line
        ## Heading
        """

        let rendered = try renderer.renderNativeDocument(markdown: markdown)
        let text = rendered.attributedString.string
        guard let headingRange = text.range(of: "Heading") else {
            #expect(Bool(false))
            return
        }

        let prefix = String(text[..<headingRange.lowerBound])
        #expect(prefix.hasSuffix("\n\n"))
    }

    @Test
    func nativeRenderAddsBreathingRoomAfterTablesBeforeParagraphs() throws {
        let markdown = """
        | Name | Value |
        | --- | --- |
        | Alpha | 1 |

        Summary after table.
        """

        let rendered = try renderer.renderNativeDocument(markdown: markdown)
        let text = rendered.attributedString.string
        guard let summaryRange = text.range(of: "Summary after table.") else {
            #expect(Bool(false))
            return
        }

        let prefix = String(text[..<summaryRange.lowerBound])
        #expect(prefix.hasSuffix("\n\n"))
        #expect(!text.contains("MDV_NATIVE_TABLE_SPACER"))
    }

    @Test
    func nativeRenderAppliesThemeTextColorAttributes() throws {
        let markdown = "Theme body text."
        let github = try renderer.renderNativeDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(theme: .github, appearance: .light)
        )
        let dracula = try renderer.renderNativeDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(theme: .dracula, appearance: .dark)
        )

        let githubColor = foregroundColor(in: github.attributedString, matching: markdown)
        let draculaColor = foregroundColor(in: dracula.attributedString, matching: markdown)

        #expect(githubColor != nil)
        #expect(draculaColor != nil)
        #expect(githubColor != draculaColor)
    }

    @Test @MainActor
    func nativeRenderCanBePreparedOffTheMainThread() async throws {
        let markdown = """
        # Title

        | A | B |
        | - | - |
        | 1 | 2 |

        ## Next
        """
        let renderer = renderer
        // Detached: runs on the cooperative pool, not the main actor.
        let prepared = try await Task.detached {
            try renderer.prepareNativeDocument(markdown: markdown)
        }.value

        let twoPhase = try renderer.finishNativeDocument(prepared)
        let onePhase = try renderer.renderNativeDocument(markdown: markdown)

        #expect(twoPhase.attributedString.string == onePhase.attributedString.string)
        #expect(twoPhase.headings == onePhase.headings)
        #expect(twoPhase.headings.map(\.anchor) == ["title", "next"])
    }

    @Test
    func nativeRenderRejectsMermaidDiagrams() throws {
        let markdown = """
        ```mermaid
        graph TD
            A --> B
        ```
        """

        do {
            _ = try renderer.renderNativeDocument(markdown: markdown)
            #expect(Bool(false), "Expected requiresHTMLPresentation error")
        } catch let error as MarkdownRenderError {
            switch error {
            case let .requiresHTMLPresentation(reason):
                #expect(reason.contains("Mermaid"))
            default:
                #expect(Bool(false), "Unexpected MarkdownRenderError: \(error.localizedDescription)")
            }
        }
    }

    private func foregroundColor(in attributed: NSAttributedString, matching text: String) -> String? {
        let range = (attributed.string as NSString).range(of: text)
        guard range.location != NSNotFound else {
            return nil
        }

        guard let color = attributed.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor else {
            return nil
        }

        guard let rgb = color.usingColorSpace(.sRGB) else {
            return nil
        }

        let red = Int(round(rgb.redComponent * 255))
        let green = Int(round(rgb.greenComponent * 255))
        let blue = Int(round(rgb.blueComponent * 255))
        return String(format: "%02x%02x%02x", red, green, blue)
    }
#endif
}
