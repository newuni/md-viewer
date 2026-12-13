import Foundation
import Testing
@testable import MarkdownRendererCore
#if canImport(AppKit)
import AppKit
#endif

/// Structural checks over `Fixtures/visual`, the documents that
/// `swift run md-viewer-snapshots` renders into a gallery for visual review.
///
/// Rendering gaps found in that review are wrapped in `withKnownIssue`: when one
/// gets fixed its test fails until the wrapper is removed, so the fix stays locked in.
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

    @Test
    func fixturesArePresent() {
        #expect(Self.fixtureNames.count >= 8)
    }

#if canImport(AppKit)
    @Test(arguments: VisualFixtureTests.fixtureNames)
    func fixtureRendersInBothEngines(name: String) throws {
        let markdown = try fixture(name)
        let html = try renderer.renderDocument(markdown: markdown, title: name)
        #expect(!html.headings.isEmpty)
        guard !html.requiresJavaScript else { return } // Mermaid documents use the web view.

        let native = try renderer.renderNativeDocument(markdown: markdown, title: name)
        #expect(native.headings.map(\.anchor) == html.headings.map(\.anchor))
        for heading in native.headings {
            let offset = try #require(heading.characterOffset, "No offset for \(heading.anchor)")
            #expect(offset < native.attributedString.length)
        }
    }

    @Test(arguments: VisualFixtureTests.fixtureNames)
    func codeBlocksKeepEveryLine(name: String) throws {
        let markdown = try fixture(name)
        guard try !renderer.renderDocument(markdown: markdown, title: name).requiresJavaScript else { return }

        let text = try renderer.renderNativeDocument(markdown: markdown, title: name)
            .attributedString.string
            .replacingOccurrences(of: "\u{00a0}", with: " ")
        withKnownIssue("Code with <…> loses text: HTMLFormatter does not escape it") {
            for line in codeLines(in: markdown) {
                #expect(text.contains(line), "Missing code line: \(line)")
            }
        } when: {
            name == "03-code"
        }
    }

    @Test
    func taskListCheckboxesSurviveNativeImport() throws {
        let native = try renderer.renderNativeDocument(markdown: "- [x] Hecho\n- [ ] Pendiente\n")
        withKnownIssue("NSAttributedString's HTML import drops <input> checkboxes") {
            #expect(native.attributedString.string.contains("☑"))
            #expect(native.attributedString.string.contains("☐"))
        }
    }
#endif

    @Test
    func escapesAngleBracketsInCodeAndText() throws {
        let html = try renderer.render(markdown: "Usa `Vec<String>` así.\n\n```ts\nlet x: Promise<User | null>\n```\n")
        withKnownIssue("HTMLFormatter emits text and code unescaped, so <User> becomes a tag") {
            #expect(html.contains("Vec&lt;String&gt;"))
            #expect(html.contains("&lt;User"))
        }
    }

    @Test
    func headingsKeepInlineFormatting() throws {
        let html = try renderer.render(markdown: "## Usa `render()` con **cuidado**\n")
        withKnownIssue("HTMLFormatter writes headings as plain text, backticks included") {
            #expect(html.contains("<code>render()</code>"))
            #expect(html.contains("<strong>cuidado</strong>"))
        }
    }

    @Test
    func tightListItemsAreNotParagraphs() throws {
        let html = try renderer.render(markdown: "- Uno\n- Dos\n")
        withKnownIssue("HTMLFormatter wraps every list item in <p>, so tight lists look loose") {
            #expect(html.contains("<li>Uno</li>"))
        }
    }

    @Test
    func headingSlugsMatchGitHub() throws {
        let document = try renderer.renderDocument(markdown: "## Instalación rápida\n")
        withKnownIssue("Slugs drop accents, so README links written for GitHub miss") {
            #expect(document.headings.first?.anchor == "instalación-rápida")
        }
    }

    @Test
    func githubAlertsAreRecognised() throws {
        let html = try renderer.render(markdown: "> [!WARNING]\n> Cuidado.\n")
        withKnownIssue("GitHub alerts render as a plain quote showing the [!WARNING] marker") {
            #expect(!html.contains("[!WARNING]"))
        }
    }
}
