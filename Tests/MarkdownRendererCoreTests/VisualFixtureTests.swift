import Foundation
import Testing
@testable import MarkdownRendererCore

/// Structural checks over `Fixtures/visual`, the documents that
/// `swift run md-viewer-snapshots` renders into a gallery for visual review.
/// They guard what the screenshots showed broken before the renderer moved
/// to cmark-gfm's HTML: lost code, raw syntax on screen and dead links.
struct VisualFixtureTests {
    static let fixturesDirectory = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/visual")

    static let fixtureNames: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: fixturesDirectory.path)) ?? [])
        .filter { $0.hasSuffix(".md") }
        .map { String($0.dropLast(3)) }
        .sorted()

    private let renderer = MarkdownRenderer()

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: Self.fixturesDirectory.appending(path: "\(name).md"), encoding: .utf8)
    }

    /// Lines inside fenced code blocks (Mermaid excluded), without the fence's indentation.
    private func codeLines(in markdown: String) -> [String] {
        var lines: [String] = []
        var fenceIndent: Int?
        var isMermaid = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.drop { $0 == " " }
            let indent = line.count - trimmed.count
            if trimmed.hasPrefix("```") {
                if fenceIndent == nil {
                    fenceIndent = indent
                    isMermaid = trimmed.dropFirst(3).hasPrefix("mermaid")
                } else {
                    fenceIndent = nil
                }
                continue
            }
            guard let fenceIndent, !isMermaid else { continue }
            let content = String(line.dropFirst(min(fenceIndent, indent)))
            if !content.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append(content)
            }
        }
        return lines
    }

    /// What a reader sees: the body without tags, with entities decoded.
    private func visibleText(of html: String) -> String {
        let body = html.components(separatedBy: "<body>").last ?? html
        return body
            .replacingOccurrences(of: #"<div id="mdv-search-shadow"[\s\S]*?</div>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    @Test
    func fixturesArePresent() {
        #expect(Self.fixtureNames.count >= 8)
    }

    @Test(arguments: VisualFixtureTests.fixtureNames)
    func headingsHaveUniqueAnchorsThatInPageLinksReach(name: String) throws {
        let document = try renderer.renderDocument(markdown: try fixture(name), title: name)
        let anchors = document.headings.map(\.anchor)
        #expect(!anchors.isEmpty)
        #expect(Set(anchors).count == anchors.count, "Repeated anchors: \(anchors)")

        let ids = Set(matches(of: #"\sid="([^"]+)""#, in: document.html))
        for link in matches(of: ##"href="#([^"]+)""##, in: document.html) {
            let target = link.removingPercentEncoding ?? link
            #expect(ids.contains(target), "Link #\(link) has no target in \(name)")
        }
    }

    @Test(arguments: VisualFixtureTests.fixtureNames)
    func codeBlocksKeepEveryLine(name: String) throws {
        let markdown = try fixture(name)
        let text = visibleText(of: try renderer.render(markdown: markdown, title: name))
        for line in codeLines(in: markdown) {
            #expect(text.contains(line), "Missing code line in \(name): \(line)")
        }
    }

    @Test(arguments: VisualFixtureTests.fixtureNames)
    func noMarkdownSyntaxIsLeftOnScreen(name: String) throws {
        let text = visibleText(of: try renderer.render(markdown: try fixture(name), title: name))
        for marker in ["[!NOTE]", "[!TIP]", "[!IMPORTANT]", "[!WARNING]", "[!CAUTION]", "- [ ]", "- [x]", "](#"] {
            #expect(!text.contains(marker), "\(name) shows \(marker)")
        }
    }

    @Test
    func taskListsRenderCheckboxesInline() throws {
        let html = try renderer.render(markdown: try fixture("02-lists"))
        #expect(html.contains(#"<li><input type="checkbox" checked="" disabled="" /> Configurar el proyecto</li>"#))
        #expect(html.contains(#"<li><input type="checkbox" disabled="" /> Publicar la release</li>"#))
    }

    @Test
    func everyAlertKindIsRecognised() throws {
        let html = try renderer.render(markdown: try fixture("05-quotes"))
        for kind in ["note", "tip", "important", "warning", "caution"] {
            #expect(html.contains("markdown-alert-\(kind)\""), "No \(kind) alert")
        }
    }

    @Test
    func readmeTableOfContentsTargetsAccentedHeadings() throws {
        let document = try renderer.renderDocument(markdown: try fixture("06-readme"))
        #expect(document.headings.map(\.anchor).contains("instalación"))
        #expect(document.headings.map(\.anchor).contains("configuración"))
    }

    @Test
    func readmeLocalImageIsEmbedded() throws {
        let url = Self.fixturesDirectory.appending(path: "06-readme.md")
        let document = renderer.embeddingLocalImages(in: try renderer.renderDocument(fileURL: url), relativeTo: url)
        #expect(document.html.contains(#"src="data:image/svg+xml;base64,"#))
        #expect(document.html.contains(#"src="docs/captura.png""#))
    }

    private func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, range: range).map { (text as NSString).substring(with: $0.range(at: 1)) }
    }
}
