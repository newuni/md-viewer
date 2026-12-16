import Foundation
import Testing
@testable import MarkdownRendererCore

/// The Markup and Source views show the file itself: every line, every
/// character, with styling layered on top.
struct LineViewTests {
    private let renderer = MarkdownRenderer()

    private func render(_ markdown: String, _ mode: MarkdownViewMode, fastMode: Bool = false) throws -> RenderedMarkdownDocument {
        try renderer.renderDocument(
            markdown: markdown,
            options: MarkdownRenderOptions(fastMode: fastMode, viewMode: mode)
        )
    }

    /// The line elements of a Markup or Source page, as HTML.
    private func lineElements(of html: String) -> [String] {
        let afterBodyTag = html.components(separatedBy: "<body class=").last ?? html
        let body = afterBodyTag.drop { $0 != ">" }.dropFirst()
        return body.components(separatedBy: "\n").filter {
            $0.hasPrefix("<div class=\"l") || ($0.hasPrefix("<h") && $0.contains("class=\"l"))
        }
    }

    /// What each line shows: tags removed, entities decoded.
    private func lineTexts(of html: String) -> [String] {
        lineElements(of: html).map {
            $0.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
    }

    private func sourceLines(of markdown: String) -> [String] {
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if markdown.hasSuffix("\n") {
            lines.removeLast()
        }
        return lines
    }

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: VisualFixtureTests.fixturesDirectory.appending(path: "\(name).md"), encoding: .utf8)
    }

    // MARK: Nothing lost

    @Test(arguments: [MarkdownViewMode.markup, .source])
    func everyFixtureLineIsShownVerbatim(mode: MarkdownViewMode) throws {
        #expect(!VisualFixtureTests.fixtureNames.isEmpty)
        for name in VisualFixtureTests.fixtureNames {
            let markdown = try fixture(name)
            let document = try render(markdown, mode)
            #expect(lineTexts(of: document.html) == sourceLines(of: markdown), "\(name) in \(mode)")
        }
    }

    @Test
    func fastModeStillShowsEveryLineWithoutDecoration() throws {
        let markdown = try fixture("03-code")
        let document = try render(markdown, .source, fastMode: true)
        #expect(lineTexts(of: document.html) == sourceLines(of: markdown))
        let body = lineElements(of: document.html).joined(separator: "\n")
        #expect(!body.contains("tok-"))
        #expect(!body.contains("<strong>"))
    }

    @Test
    func headingAnchorsMatchTheRenderedView() throws {
        for name in VisualFixtureTests.fixtureNames {
            let markdown = try fixture(name)
            let rendered = try render(markdown, .rendered)
            for mode in [MarkdownViewMode.markup, .source] {
                let document = try render(markdown, mode)
                #expect(document.headings == rendered.headings, "\(name) in \(mode)")
                let lineAnchors = lineElements(of: document.html).compactMap { line -> String? in
                    guard line.hasPrefix("<h"), let range = line.range(of: #" id="[^"]+""#, options: .regularExpression) else {
                        return nil
                    }
                    return String(line[range].dropFirst(5).dropLast())
                }
                // Headings written as raw HTML are shown as HTML source, without an anchor.
                let markdownAnchors = rendered.headings.map(\.anchor).filter { !markdown.contains("id=\"\($0)\"") }
                #expect(lineAnchors == markdownAnchors, "\(name) in \(mode)")
            }
        }
    }

    // MARK: Safety

    @Test(arguments: [MarkdownViewMode.markup, .source])
    func rawHTMLIsShownAsText(mode: MarkdownViewMode) throws {
        let markdown = """
        <script>alert(1)</script>

        <img src=x onerror=alert(1)> and <b onclick="x()">bold</b>

        ![pic](" onerror="alert(1))

        ```mermaid
        graph TD; A-->B
        ```
        """
        let document = try render(markdown, mode)
        let body = lineElements(of: document.html).joined(separator: "\n")
        #expect(!document.requiresJavaScript)
        #expect(!document.html.contains("<script"))
        #expect(!body.contains("<img src=x"))
        #expect(!body.contains("<b "))
        #expect(!body.contains("src=\"\" onerror"))
        #expect(lineTexts(of: document.html) == sourceLines(of: markdown))
    }

    // MARK: Markup styling

    @Test
    func inlineMarkupIsStyledWithItsMarkersVisible() throws {
        let document = try render("Some **bold**, *italic*, `code` and [a link](https://example.com).", .markup)
        let line = try #require(lineElements(of: document.html).first)
        #expect(line.contains("<span class=\"m\">**</span><strong>bold</strong><span class=\"m\">**</span>"))
        #expect(line.contains("<span class=\"m\">*</span><em>italic</em><span class=\"m\">*</span>"))
        #expect(line.contains("<span class=\"cd\"><span class=\"m\">`</span>code<span class=\"m\">`</span></span>"))
        #expect(line.contains("<span class=\"a\">a link</span><span class=\"m\">](</span><span class=\"u\">https://example.com</span>"))
    }

    @Test
    func emphasisMaySpanLines() throws {
        let lines = lineElements(of: try render("Some **bold\ntext** here", .markup).html)
        #expect(lines.count == 2)
        #expect(lines[0].contains("<strong>bold</strong>"))
        #expect(lines[1].contains("<strong>text</strong><span class=\"m\">**</span>"))
    }

    @Test
    func headingsKeepTheirHashesAndAnchors() throws {
        let lines = lineElements(of: try render("## Título ##\n\nSetext\n======", .markup).html)
        #expect(lines[0] == "<h2 class=\"l\" id=\"título\"><span class=\"m\">##</span> Título <span class=\"m\">##</span></h2>")
        #expect(lines[2].hasPrefix("<h1 class=\"l\" id=\"setext\">Setext"))
        #expect(lines[3] == "<div class=\"l hu\"><span class=\"m\">======</span></div>")
    }

    @Test
    func listMarkersTaskBoxesAndQuotesAreMarked() throws {
        let lines = lineElements(of: try render("- [x] done\n- [ ] todo\n\n> [!NOTE]\n> Text", .markup).html)
        #expect(lines[0].contains("<span class=\"m\">-</span> <span class=\"m tk done\">[x]</span> done"))
        #expect(lines[1].contains("<span class=\"m tk\">[ ]</span> todo"))
        #expect(lines[3].hasPrefix("<div class=\"l q\">"))
        #expect(lines[3].contains("<span class=\"al al-note\">[!NOTE]</span>"))
    }

    @Test
    func tablesAndFrontMatterAreBlocks() throws {
        let markdown = "---\ntitle: Demo\n---\n| a | b |\n|---|---|\n| 1 | 2 |"
        let lines = lineElements(of: try render(markdown, .markup).html)
        #expect(lines[0].hasPrefix("<div class=\"l fm b0\">"))
        #expect(lines[2].hasPrefix("<div class=\"l fm b1\">"))
        #expect(lines[3].hasPrefix("<div class=\"l t th b0\"><span class=\"m\">|</span>"))
        #expect(lines[4].hasPrefix("<div class=\"l t td\">"))
        #expect(lines[5].hasPrefix("<div class=\"l t b1\">"))
    }

    @Test
    func imagesArePreviewedInMarkupOnly() throws {
        let markdown = "![A diagram](assets/diagram.png \"Title\")"
        #expect(try render(markdown, .markup).html.contains("<img src=\"assets/diagram.png\" alt=\"\">"))
        #expect(!(try render(markdown, .source).html.contains("<img")))
    }

    @Test
    func imagePreviewsFollowTheirLine() throws {
        let lines = lineElements(of: try render("See [![Logo](logo.svg)](https://example.com) ![B](b.svg)\nnext", .markup).html)
        #expect(lines[0].hasSuffix("<span class=\"m\">)</span><span class=\"img\"><img src=\"logo.svg\" alt=\"\"><img src=\"b.svg\" alt=\"\"></span></div>"))
        #expect(lines[1] == "<div class=\"l\">next</div>")
    }

    // MARK: Source styling

    @Test
    func codeBlocksAreHighlightedLineByLine() throws {
        let lines = lineElements(of: try render("```swift\n/* a\nb */\nlet x = 1\n```", .source).html)
        #expect(lines[0].hasPrefix("<div class=\"l c cf b0\">"))
        #expect(lines[1].contains("<span class=\"tok-comment\">/* a</span>"))
        #expect(lines[2].contains("<span class=\"tok-comment\">b */</span>"))
        #expect(lines[3].contains("tok-keyword"))
        #expect(lines[4].hasPrefix("<div class=\"l c cf b1\">"))
    }

    @Test
    func codeInsideListsAndQuotesKeepsItsPrefix() throws {
        let markdown = "> - item\n>\n>   ```js\n>   const a = 1;\n>   ```"
        let document = try render(markdown, .source)
        #expect(lineTexts(of: document.html) == sourceLines(of: markdown))
        let lines = lineElements(of: document.html)
        #expect(lines[3].hasPrefix("<div class=\"l c\"><span class=\"m\">&gt;</span>   <span class=\"tok-keyword\">const</span>"))
    }

    @Test
    func splitterReopensElementsAcrossLines() {
        #expect(HTMLLineSplitter.split("<span class=\"x\">a\nb</span>c\n<img src=\"y\">d") == [
            "<span class=\"x\">a</span>",
            "<span class=\"x\">b</span>c",
            "<img src=\"y\">d"
        ])
    }
}
