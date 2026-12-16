import Foundation

public enum MarkdownRenderError: LocalizedError {
    case invalidFileURL(URL)
    case unreadableFile(URL, Error)
    case unsupportedEncoding(URL)

    public var errorDescription: String? {
        switch self {
        case let .invalidFileURL(url):
            return "The path \(url.path) is not a local file URL."
        case let .unreadableFile(url, error):
            return "Failed to read \(url.lastPathComponent): \(error.localizedDescription)"
        case let .unsupportedEncoding(url):
            return "The file \(url.lastPathComponent) is not valid UTF-8 text."
        }
    }
}

public struct MarkdownRenderMetadata: Equatable, Sendable {
    public let title: String
    public let description: String
    public let keywords: [String]
    public let searchableText: String

    public init(title: String, description: String, keywords: [String], searchableText: String) {
        self.title = title
        self.description = description
        self.keywords = keywords
        self.searchableText = searchableText
    }
}

public enum MarkdownTheme: String, Equatable, Sendable {
    case system
    case github
    case solarized
    case dracula
}

public enum MarkdownAppearance: String, Equatable, Sendable {
    case system
    case light
    case dark
}

/// How a document is shown: rendered, as Markdown with its markup styled
/// but visible, or as plain source with line numbers.
public enum MarkdownViewMode: String, CaseIterable, Equatable, Sendable {
    case rendered
    case markup
    case source
}

public struct MarkdownRenderOptions: Equatable, Sendable {
    public var syntaxHighlightingEnabled: Bool
    public var tocExtractionEnabled: Bool
    public var fastMode: Bool
    public var theme: MarkdownTheme
    public var appearance: MarkdownAppearance
    public var bodyFontSize: Int
    public var codeFontSize: Int
    public var viewMode: MarkdownViewMode

    public init(
        syntaxHighlightingEnabled: Bool = true,
        tocExtractionEnabled: Bool = true,
        fastMode: Bool = false,
        theme: MarkdownTheme = .system,
        appearance: MarkdownAppearance = .system,
        bodyFontSize: Int = 16,
        codeFontSize: Int = 14,
        viewMode: MarkdownViewMode = .rendered
    ) {
        self.syntaxHighlightingEnabled = syntaxHighlightingEnabled
        self.tocExtractionEnabled = tocExtractionEnabled
        self.fastMode = fastMode
        self.theme = theme
        self.appearance = appearance
        self.bodyFontSize = bodyFontSize
        self.codeFontSize = codeFontSize
        self.viewMode = viewMode
    }
}

public struct HeadingItem: Equatable, Sendable {
    public let level: Int
    public let text: String
    public let anchor: String
    public let characterOffset: Int?

    public init(level: Int, text: String, anchor: String, characterOffset: Int? = nil) {
        self.level = level
        self.text = text
        self.anchor = anchor
        self.characterOffset = characterOffset
    }
}

public struct RenderedMarkdownDocument: Equatable, Sendable {
    public let html: String
    public let metadata: MarkdownRenderMetadata
    public let headings: [HeadingItem]
    /// True when the page needs JavaScript to display correctly (Mermaid diagrams).
    /// Viewers should keep JavaScript disabled otherwise.
    public let requiresJavaScript: Bool

    public init(
        html: String,
        metadata: MarkdownRenderMetadata,
        headings: [HeadingItem] = [],
        requiresJavaScript: Bool = false
    ) {
        self.html = html
        self.metadata = metadata
        self.headings = headings
        self.requiresJavaScript = requiresJavaScript
    }
}

public struct MarkdownRenderer: Sendable {
    private static let searchableShadowElementID = "mdv-search-shadow"
    private static let mermaidOrigin = "https://cdn.jsdelivr.net"
    private static let mermaidModuleURL = "\(mermaidOrigin)/npm/mermaid@11.13.0/dist/mermaid.esm.min.mjs"

    public init() {}

    public func render(
        markdown: String,
        title: String = "Markdown Preview",
        options: MarkdownRenderOptions = MarkdownRenderOptions()
    ) throws -> String {
        try renderDocument(markdown: markdown, title: title, options: options).html
    }

    public func renderDocument(
        markdown: String,
        title: String = "Markdown Preview",
        options: MarkdownRenderOptions = MarkdownRenderOptions()
    ) throws -> RenderedMarkdownDocument {
        let normalizedOptions = normalizedOptions(for: options)
        if normalizedOptions.viewMode != .rendered {
            return renderLineView(markdown: markdown, title: title, options: normalizedOptions)
        }
        let preprocessed = preprocessMarkdown(markdown)
        let rawHTML = CommonMarkHTML.render(preprocessed.bodyMarkdown)
        let sanitizedHTML = sanitize(html: rawHTML)
        let anchored = addHeadingAnchors(
            html: sanitizedHTML,
            collectTOC: normalizedOptions.tocExtractionEnabled
        )
        let alertedHTML = GitHubAlerts.apply(to: anchored.html)
        let tableHTML = keepShortTableCellsOnOneLine(in: alertedHTML)
        let processedCodeBlocks = processCodeBlocks(
            html: tableHTML,
            syntaxHighlightingEnabled: normalizedOptions.syntaxHighlightingEnabled
        )
        let bodyHTML = processedCodeBlocks.html
        let metadata = buildMetadata(
            fromBodyHTML: bodyHTML,
            fallbackTitle: title,
            frontMatter: preprocessed.frontMatter
        )
        let finalHTML = wrapInDocument(
            bodyHTML: bodyHTML,
            metadata: metadata,
            options: normalizedOptions,
            includesMermaid: processedCodeBlocks.containsMermaid
        )
        return RenderedMarkdownDocument(
            html: finalHTML,
            metadata: metadata,
            headings: anchored.headings,
            requiresJavaScript: processedCodeBlocks.containsMermaid
        )
    }

    public func render(
        fileURL: URL,
        options: MarkdownRenderOptions = MarkdownRenderOptions()
    ) throws -> String {
        try renderDocument(fileURL: fileURL, options: options).html
    }

    public func renderDocument(
        fileURL: URL,
        options: MarkdownRenderOptions = MarkdownRenderOptions()
    ) throws -> RenderedMarkdownDocument {
        let markdown = try loadMarkdown(from: fileURL)
        return try renderDocument(
            markdown: markdown,
            title: fileURL.lastPathComponent,
            options: options
        )
    }

    private func loadMarkdown(from fileURL: URL) throws -> String {
        guard fileURL.isFileURL else {
            throw MarkdownRenderError.invalidFileURL(fileURL)
        }

        do {
            let data = try Data(contentsOf: fileURL)
            guard let markdown = String(data: data, encoding: .utf8) else {
                throw MarkdownRenderError.unsupportedEncoding(fileURL)
            }
            return markdown
        } catch let error as MarkdownRenderError {
            throw error
        } catch {
            throw MarkdownRenderError.unreadableFile(fileURL, error)
        }
    }

    private func normalizedOptions(for options: MarkdownRenderOptions) -> MarkdownRenderOptions {
        guard options.fastMode else {
            return options
        }

        return MarkdownRenderOptions(
            syntaxHighlightingEnabled: false,
            tocExtractionEnabled: false,
            fastMode: true,
            theme: options.theme,
            appearance: options.appearance,
            bodyFontSize: options.bodyFontSize,
            codeFontSize: options.codeFontSize,
            viewMode: options.viewMode
        )
    }

    func preprocessMarkdown(_ markdown: String) -> (bodyMarkdown: String, frontMatter: [String: String]) {
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let firstLine = lines.first else {
            return (markdown, [:])
        }

        guard firstLine.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            return (markdown, [:])
        }

        var closingIndex: Int?
        for index in 1..<lines.count {
            let line = String(lines[index]).trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "---" || line == "..." {
                closingIndex = index
                break
            }
        }

        guard let closingIndex else {
            return (markdown, [:])
        }

        let frontMatterLines = lines[1..<closingIndex].map(String.init)
        let parsedFrontMatter = parseFrontMatter(lines: frontMatterLines)

        let remaining = lines[(closingIndex + 1)...].map(String.init).joined(separator: "\n")
        return (remaining, parsedFrontMatter)
    }

    private func parseFrontMatter(lines: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var currentKey: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            if rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t"), let currentKey {
                let extraValue = line
                if !extraValue.isEmpty {
                    let existing = result[currentKey] ?? ""
                    result[currentKey] = existing.isEmpty ? extraValue : "\(existing) \(extraValue)"
                }
                continue
            }

            guard let separatorIndex = line.firstIndex(of: ":") else {
                continue
            }

            let rawKey = String(line[..<separatorIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = rawKey.lowercased()
            var value = String(line[line.index(after: separatorIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)

            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            } else if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }

            if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
            }

            result[key] = value
            currentKey = key
        }

        return result
    }

    func sanitize(html: String) -> String {
        HTMLSanitizer.sanitize(html)
    }

    func addHeadingAnchors(html: String, collectTOC: Bool) -> (html: String, headings: [HeadingItem]) {
        guard let regex = try? NSRegularExpression(
            pattern: #"<h([1-6])([^>]*)>([\s\S]*?)</h\1>"#,
            options: [.caseInsensitive]
        ) else {
            return (html, [])
        }

        let nsHTML = html as NSString
        let range = NSRange(location: 0, length: nsHTML.length)
        let matches = regex.matches(in: html, options: [], range: range)

        let output = NSMutableString(string: html)
        var offset = 0
        var slugs = HeadingSlugger()
        var headings: [HeadingItem] = []

        for match in matches {
            guard
                match.numberOfRanges == 4,
                let levelRange = Range(match.range(at: 1), in: html),
                let attrsRange = Range(match.range(at: 2), in: html),
                let innerRange = Range(match.range(at: 3), in: html)
            else {
                continue
            }

            let level = String(html[levelRange])
            let attributes = String(html[attrsRange])
            let innerHTML = String(html[innerRange])
            let levelNumber = Int(level) ?? 1

            let plainText = innerHTML
                .replacing(pattern: #"<[^>]+>"#, with: "")
                .decodeBasicHTMLEntities()
                .collapsingWhitespace()

            let existingID = attributes.firstMatch(
                pattern: #"\bid\s*=\s*\"([^\"]+)\""#,
                options: [.caseInsensitive]
            ) ?? attributes.firstMatch(
                pattern: #"\bid\s*=\s*'([^']+)'"#,
                options: [.caseInsensitive]
            )

            let anchor: String
            let replacement: String?
            if let existingID {
                anchor = existingID
                slugs.reserve(existingID)
                replacement = nil
            } else {
                let uniqueSlug = slugs.slug(for: plainText)
                anchor = uniqueSlug
                replacement = "<h\(level)\(attributes) id=\"\(uniqueSlug)\">\(innerHTML)</h\(level)>"
            }

            if collectTOC, !plainText.isEmpty {
                headings.append(HeadingItem(level: levelNumber, text: plainText, anchor: anchor))
            }

            if let replacement {
                let adjustedRange = NSRange(
                    location: match.range.location + offset,
                    length: match.range.length
                )
                output.replaceCharacters(in: adjustedRange, with: replacement)
                offset += (replacement as NSString).length - match.range.length
            }
        }

        return (output as String, headings)
    }

    /// Short cells (dates, amounts, names) never wrap mid-value: a wide table
    /// scrolls sideways instead of printing "2026-" over "01-10".
    private func keepShortTableCellsOnOneLine(in html: String) -> String {
        guard html.contains("<td") || html.contains("<th"),
              let regex = try? NSRegularExpression(
                pattern: #"<(td|th)(\s[^>]*)?>([\s\S]*?)</\1>"#,
                options: [.caseInsensitive]
              ) else {
            return html
        }

        let output = NSMutableString(string: html)
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: output.length))
        for match in matches.reversed() {
            let attributesRange = match.range(at: 2)
            let attributes = attributesRange.location == NSNotFound ? "" : output.substring(with: attributesRange)
            guard !attributes.lowercased().contains("class=") else {
                continue
            }
            let text = output.substring(with: match.range(at: 3))
                .replacing(pattern: #"<[^>]+>"#, with: "")
                .decodeBasicHTMLEntities()
                .collapsingWhitespace()
            guard !text.isEmpty, text.count <= 24 else {
                continue
            }
            let tag = output.substring(with: match.range(at: 1))
            let openingTagRange = NSRange(
                location: match.range.location,
                length: 1 + match.range(at: 1).length + (attributesRange.location == NSNotFound ? 0 : attributesRange.length) + 1
            )
            output.replaceCharacters(in: openingTagRange, with: "<\(tag)\(attributes) class=\"mdv-nowrap\">")
        }
        return output as String
    }

    private func processCodeBlocks(
        html: String,
        syntaxHighlightingEnabled: Bool
    ) -> (html: String, containsMermaid: Bool) {
        guard let regex = try? NSRegularExpression(
            pattern: #"<pre><code(?:\s+class=\"([^\"]*)\")?>([\s\S]*?)</code></pre>"#,
            options: [.caseInsensitive]
        ) else {
            return (html, false)
        }

        let nsHTML = html as NSString
        let range = NSRange(location: 0, length: nsHTML.length)
        let matches = regex.matches(in: html, options: [], range: range)

        let output = NSMutableString(string: html)
        var offset = 0
        var containsMermaid = false

        for match in matches {
            guard match.numberOfRanges == 3 else {
                continue
            }

            let classString: String
            if let classRange = Range(match.range(at: 1), in: html), match.range(at: 1).location != NSNotFound {
                classString = String(html[classRange])
            } else {
                classString = ""
            }

            guard let codeRange = Range(match.range(at: 2), in: html) else {
                continue
            }

            let codeHTML = String(html[codeRange])
            let language = codeLanguage(fromClass: classString)
            let replacement: String
            if language == "mermaid" {
                containsMermaid = true
                // Not "mermaid": Mermaid's own start-on-load would render those with its default config.
                replacement = "<pre class=\"mdv-mermaid\">\(codeHTML)</pre>"
            } else {
                let renderedCode = syntaxHighlightingEnabled
                    ? SyntaxHighlighter.highlight(escapedCode: codeHTML, language: language)
                    : codeHTML
                let classAttribute = classString.isEmpty ? "" : " class=\"\(classString)\""
                replacement = "<pre><code\(classAttribute)>\(renderedCode)</code></pre>"
            }

            let adjustedRange = NSRange(
                location: match.range.location + offset,
                length: match.range.length
            )
            output.replaceCharacters(in: adjustedRange, with: replacement)
            offset += (replacement as NSString).length - match.range.length
        }

        return (output as String, containsMermaid)
    }

    private func codeLanguage(fromClass classString: String) -> String? {
        guard let match = classString.firstMatch(pattern: #"language-([a-zA-Z0-9_+-]+)"#) else {
            return nil
        }
        return match.lowercased()
    }

    func buildMetadata(
        fromBodyHTML bodyHTML: String,
        fallbackTitle: String,
        frontMatter: [String: String]
    ) -> MarkdownRenderMetadata {
        let firstHeading = extractFirstMatch(
            pattern: #"<h1[^>]*>([\s\S]*?)</h1>"#,
            in: bodyHTML
        )?.strippingHTMLTags().decodeBasicHTMLEntities().trimmingCharacters(in: .whitespacesAndNewlines)

        let firstParagraph = extractFirstMatch(
            pattern: #"<p>([\s\S]*?)</p>"#,
            in: bodyHTML
        )?.strippingHTMLTags().decodeBasicHTMLEntities().collapsingWhitespace()

        let searchableText = bodyHTML
            .strippingHTMLTags()
            .decodeBasicHTMLEntities()
            .collapsingWhitespace()

        let frontMatterTitle = frontMatter["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let frontMatterDescription = frontMatter["description"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let frontMatterKeywords = frontMatter["tags"] ?? frontMatter["keywords"]

        let title = (frontMatterTitle?.isEmpty == false)
            ? frontMatterTitle!
            : (firstHeading?.isEmpty == false ? firstHeading! : fallbackTitle)

        let description = (frontMatterDescription?.isEmpty == false)
            ? frontMatterDescription!
            : (firstParagraph?.isEmpty == false ? firstParagraph! : searchableText.prefix(220).description)

        let keywords: [String]
        if let frontMatterKeywords, !frontMatterKeywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            keywords = frontMatterKeywords
                .split(whereSeparator: { $0 == "," || $0 == ";" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            keywords = extractKeywords(from: searchableText)
        }

        return MarkdownRenderMetadata(
            title: title,
            description: description,
            keywords: keywords,
            searchableText: String(searchableText.prefix(12_000))
        )
    }

    private func extractFirstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, options: [], range: range), match.numberOfRanges > 1 else {
            return nil
        }
        return (text as NSString).substring(with: match.range(at: 1))
    }

    private func extractKeywords(from plainText: String) -> [String] {
        let words = plainText
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }

        var counts: [String: Int] = [:]
        for word in words {
            counts[word, default: 0] += 1
        }

        return counts
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(12)
            .map(\.key)
    }

    func wrapInDocument(
        bodyHTML: String,
        metadata: MarkdownRenderMetadata,
        options: MarkdownRenderOptions,
        includesMermaid: Bool,
        bodyClass: String? = nil
    ) -> String {
        let escapedTitle = escapeHTML(metadata.title)
        let escapedDescription = escapeHTML(metadata.description)
        let escapedKeywords = escapeHTML(metadata.keywords.joined(separator: ", "))

        let rootClass: String
        switch options.appearance {
        case .light: rootClass = " class=\"theme-light\""
        case .dark: rootClass = " class=\"theme-dark\""
        case .system: rootClass = ""
        }

        // Only the renderer's own script may run: Markdown content cannot guess the nonce.
        let scriptNonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let contentSecurityPolicy = Self.contentSecurityPolicy(
            scriptNonce: includesMermaid ? scriptNonce : nil
        )
        let mermaidScript = includesMermaid ? """
            <script type="module" nonce="\(scriptNonce)">
            \(DocumentStyle.mermaidInitializer(moduleURL: Self.mermaidModuleURL))
            </script>
        """ : ""

        return """
        <!doctype html>
        <html lang="en"\(rootClass)>
        <head>
            <meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escapedTitle)</title>
            <meta name="description" content="\(escapedDescription)">
            <meta name="keywords" content="\(escapedKeywords)">
            <style>
        \(DocumentStyle.css(options: options, includesMermaid: includesMermaid))
            </style>
        \(mermaidScript)
        </head>
        <body\(bodyClass.map { " class=\"\($0)\"" } ?? "")>
        \(bodyHTML)
        <div id="\(Self.searchableShadowElementID)" hidden>\(escapeHTML(metadata.searchableText))</div>
        </body>
        </html>
        """
    }

    /// Blocks scripts, frames, plugins and form submissions from document content.
    /// Images and media may still load from anywhere, as in any Markdown viewer.
    static func contentSecurityPolicy(scriptNonce: String?) -> String {
        let scriptSource = scriptNonce.map { "'nonce-\($0)' \(mermaidOrigin)" } ?? "'none'"
        let connectSource = scriptNonce == nil ? "'none'" : mermaidOrigin
        return [
            "default-src 'none'",
            "script-src \(scriptSource)",
            "connect-src \(connectSource)",
            "style-src 'unsafe-inline'",
            "img-src * data: blob: file:",
            "media-src * data: blob: file:",
            "font-src data:",
            "object-src 'none'",
            "frame-src 'none'",
            "base-uri 'none'",
            "form-action 'none'"
        ].joined(separator: "; ")
    }

    func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

}

private extension String {
    func firstMatch(pattern: String, options: NSRegularExpression.Options = []) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }

        let range = NSRange(location: 0, length: utf16.count)
        guard let match = regex.firstMatch(in: self, options: [], range: range), match.numberOfRanges > 1 else {
            return nil
        }
        guard let swiftRange = Range(match.range(at: 1), in: self) else {
            return nil
        }
        return String(self[swiftRange])
    }

    func replacing(pattern: String, with replacement: String, options: NSRegularExpression.Options = []) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return self
        }
        let range = NSRange(location: 0, length: utf16.count)
        return regex.stringByReplacingMatches(in: self, options: [], range: range, withTemplate: replacement)
    }

    func strippingHTMLTags() -> String {
        replacing(pattern: #"<[^>]+>"#, with: " ")
    }

    func decodeBasicHTMLEntities() -> String {
        self
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    func collapsingWhitespace() -> String {
        replacing(pattern: #"\s+"#, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
