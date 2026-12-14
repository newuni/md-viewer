import Foundation

/// Heading anchors as GitHub writes them, so tables of contents written for
/// GitHub (`[Instalación](#instalación)`) work here too: lower case, letters,
/// marks, numbers, `-` and `_` kept, spaces turned into `-`, everything else
/// dropped. Repeated headings get `-1`, `-2`, …
struct HeadingSlugger {
    private var used: Set<String> = []
    private var counts: [String: Int] = [:]

    mutating func slug(for text: String) -> String {
        let base = Self.baseSlug(for: text)
        var candidate = base
        while used.contains(candidate) {
            let count = (counts[base] ?? 0) + 1
            counts[base] = count
            candidate = "\(base)-\(count)"
        }
        used.insert(candidate)
        return candidate
    }

    /// Records an anchor the author wrote by hand so generated ones avoid it.
    mutating func reserve(_ anchor: String) {
        used.insert(anchor)
    }

    static func baseSlug(for text: String) -> String {
        var slug = ""
        for scalar in text.lowercased().unicodeScalars {
            if scalar == " " {
                slug.append("-")
                continue
            }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark,
                 .decimalNumber, .letterNumber, .otherNumber,
                 .connectorPunctuation:
                slug.unicodeScalars.append(scalar)
            case .dashPunctuation where scalar == "-":
                slug.unicodeScalars.append(scalar)
            default:
                continue
            }
        }
        return slug.isEmpty ? "section" : slug
    }
}

/// GitHub's alert syntax: a block quote that starts with `[!NOTE]`, `[!TIP]`,
/// `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` becomes a titled callout.
enum GitHubAlerts {
    private struct Kind {
        let title: String
        let icon: String
    }

    private static let kinds: [String: Kind] = [
        "note": Kind(
            title: "Note",
            icon: #"<circle cx="8" cy="8" r="6.25"/><path d="M8 7.25v4"/><circle cx="8" cy="4.9" r=".55" fill="currentColor"/>"#
        ),
        "tip": Kind(
            title: "Tip",
            icon: #"<path d="M6 12.25h4M6.5 14.25h3M8 1.75a4.25 4.25 0 0 0-2.45 7.72c.56.4.95.98.95 1.65v.13h3v-.13c0-.67.39-1.25.95-1.65A4.25 4.25 0 0 0 8 1.75Z"/>"#
        ),
        "important": Kind(
            title: "Important",
            icon: #"<path d="M2.25 3.25a1 1 0 0 1 1-1h9.5a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1H8l-3.25 2.5v-2.5h-1.5a1 1 0 0 1-1-1Z"/><path d="M8 4.75v2.75"/><circle cx="8" cy="9.35" r=".55" fill="currentColor"/>"#
        ),
        "warning": Kind(
            title: "Warning",
            icon: #"<path d="M7.13 2.5a1 1 0 0 1 1.74 0l5.6 9.75a1 1 0 0 1-.87 1.5H2.4a1 1 0 0 1-.87-1.5Z"/><path d="M8 6.25v3"/><circle cx="8" cy="11.3" r=".55" fill="currentColor"/>"#
        ),
        "caution": Kind(
            title: "Caution",
            icon: #"<path d="M5.4 1.75h5.2l3.65 3.65v5.2l-3.65 3.65H5.4L1.75 10.6V5.4Z"/><path d="M8 4.75v3.75"/><circle cx="8" cy="10.85" r=".55" fill="currentColor"/>"#
        )
    ]

    private static let opening = try? NSRegularExpression(
        pattern: #"<blockquote>\s*<p>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\][ \t]*(\n|</p>\s*)"#,
        options: [.caseInsensitive]
    )

    static func apply(to html: String) -> String {
        guard html.contains("[!"), let opening else {
            return html
        }

        let output = NSMutableString(string: html)
        let matches = opening.matches(in: html, range: NSRange(location: 0, length: output.length))

        // Last to first, so earlier ranges stay valid.
        for match in matches.reversed() {
            let kindName = output.substring(with: match.range(at: 1)).lowercased()
            guard let kind = kinds[kindName] else {
                continue
            }
            let markerEndsParagraph = output.substring(with: match.range(at: 2)).hasPrefix("</p>")
            let contentStart = match.range.location + match.range.length
            guard let closing = closingBlockquote(in: output, from: contentStart) else {
                continue
            }

            output.replaceCharacters(in: closing, with: "</div>")
            let icon = """
            <svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">\(kind.icon)</svg>
            """
            let header = "<div class=\"markdown-alert markdown-alert-\(kindName)\"><p class=\"markdown-alert-title\">\(icon)\(kind.title)</p>\n"
                + (markerEndsParagraph ? "" : "<p>")
            output.replaceCharacters(in: match.range, with: header)
        }
        return output as String
    }

    /// The `</blockquote>` that closes the one opened just before `start`.
    private static func closingBlockquote(in html: NSMutableString, from start: Int) -> NSRange? {
        var depth = 1
        var cursor = start
        while cursor < html.length {
            let remaining = NSRange(location: cursor, length: html.length - cursor)
            let nextOpen = html.range(of: "<blockquote", options: [.caseInsensitive], range: remaining)
            let nextClose = html.range(of: "</blockquote>", options: [.caseInsensitive], range: remaining)
            guard nextClose.location != NSNotFound else {
                return nil
            }
            if nextOpen.location != NSNotFound, nextOpen.location < nextClose.location {
                depth += 1
                cursor = nextOpen.location + nextOpen.length
            } else {
                depth -= 1
                if depth == 0 {
                    return nextClose
                }
                cursor = nextClose.location + nextClose.length
            }
        }
        return nil
    }
}

/// Replaces local image references with `data:` URLs, for viewers that show
/// the page without access to the document's folder (Quick Look).
enum LocalImageEmbedder {
    private static let mimeTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "svg": "image/svg+xml", "bmp": "image/bmp", "ico": "image/x-icon",
        "tif": "image/tiff", "tiff": "image/tiff", "heic": "image/heic", "avif": "image/avif"
    ]

    private static let imageSource = try? NSRegularExpression(
        pattern: #"(<img\b[^>]*?\ssrc\s*=\s*)("([^"]*)"|'([^']*)')"#,
        options: [.caseInsensitive]
    )

    static func embed(in html: String, relativeTo documentURL: URL, byteBudget: Int) -> String {
        guard html.range(of: "<img", options: .caseInsensitive) != nil, let imageSource else {
            return html
        }

        let directory = documentURL.deletingLastPathComponent()
        let output = NSMutableString(string: html)
        let matches = imageSource.matches(in: html, range: NSRange(location: 0, length: output.length))
        var remainingBudget = byteBudget
        var replacements: [(NSRange, String)] = []

        for match in matches {
            let valueRange = match.range(at: 3).location != NSNotFound ? match.range(at: 3) : match.range(at: 4)
            guard valueRange.location != NSNotFound else {
                continue
            }
            let source = output.substring(with: valueRange)
                .replacingOccurrences(of: "&amp;", with: "&")
            guard let fileURL = localFileURL(for: source, in: directory),
                  let mimeType = mimeTypes[fileURL.pathExtension.lowercased()],
                  let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  size <= remainingBudget,
                  let data = try? Data(contentsOf: fileURL) else {
                continue
            }
            remainingBudget -= size
            replacements.append((valueRange, "data:\(mimeType);base64,\(data.base64EncodedString())"))
        }

        for (range, value) in replacements.reversed() {
            output.replaceCharacters(in: range, with: value)
        }
        return output as String
    }

    private static func localFileURL(for source: String, in directory: URL) -> URL? {
        guard !source.isEmpty, !source.hasPrefix("#") else {
            return nil
        }
        if let url = URL(string: source), let scheme = url.scheme {
            return scheme.lowercased() == "file" ? url : nil
        }
        let decoded = source.removingPercentEncoding ?? source
        let path = decoded.split(separator: "?", maxSplits: 1).first.map(String.init) ?? decoded
        if path.hasPrefix("/") {
            return URL(filePath: path)
        }
        return directory.appending(path: path).standardizedFileURL
    }
}

public extension MarkdownRenderer {
    /// Inlines the images a document references from its own disk as `data:`
    /// URLs, up to `byteBudget` bytes in total. Remote images are left alone.
    func embeddingLocalImages(
        in document: RenderedMarkdownDocument,
        relativeTo documentURL: URL,
        byteBudget: Int = 20 * 1024 * 1024
    ) -> RenderedMarkdownDocument {
        RenderedMarkdownDocument(
            html: LocalImageEmbedder.embed(in: document.html, relativeTo: documentURL, byteBudget: byteBudget),
            metadata: document.metadata,
            headings: document.headings,
            requiresJavaScript: document.requiresJavaScript
        )
    }
}
