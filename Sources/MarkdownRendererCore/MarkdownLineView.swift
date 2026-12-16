import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// The Markup and Source views: the Markdown file line by line, with every
/// character of it on screen. Markup styles headings, emphasis, code and
/// links but leaves their markers visible; Source shows the text in a fixed
/// font with line numbers and syntax colours.
///
/// cmark-gfm tells which lines are headings, code, HTML or tables; a small
/// scanner styles the inline markup. Styling never drops text: each line is
/// written out whole, escaped, whatever the scanner makes of it.
extension MarkdownRenderer {
    func renderLineView(markdown: String, title: String, options: MarkdownRenderOptions) -> RenderedMarkdownDocument {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if normalized.hasSuffix("\n") {
            lines.removeLast()
        }

        let frontMatterEnd = LineClassifier.frontMatterEnd(in: lines)
        let bodyStart = frontMatterEnd.map { $0 + 1 } ?? 0
        let bodyMarkdown = lines[bodyStart...].joined(separator: "\n")

        // The same anchors as the rendered view, so the outline, links to
        // headings and the reading position carry over between views.
        let html = sanitize(html: CommonMarkHTML.render(bodyMarkdown, sourcePositions: true))
        let anchored = addHeadingAnchors(html: html, collectTOC: options.tocExtractionEnabled)
        let anchors = LineClassifier.headingAnchorsByLine(in: anchored.html, lineOffset: bodyStart)
        let metadata = buildMetadata(
            fromBodyHTML: LineClassifier.removingSourcePositions(from: anchored.html),
            fallbackTitle: title,
            frontMatter: preprocessMarkdown(markdown).frontMatter
        )

        var classifier = LineClassifier(lines: lines, bodyStart: bodyStart, frontMatterEnd: frontMatterEnd)
        _ = CommonMarkHTML.withDocument(bodyMarkdown) { document, _ in
            classifier.walk(document)
        }

        let writer = LineViewWriter(
            lines: lines,
            classifier: classifier,
            anchors: anchors,
            mode: options.viewMode,
            decorates: !options.fastMode
        )
        let finalHTML = wrapInDocument(
            bodyHTML: writer.html(),
            metadata: metadata,
            options: options,
            includesMermaid: false,
            bodyClass: "mdv-lines mdv-\(options.viewMode.rawValue)"
        )
        return RenderedMarkdownDocument(
            html: finalHTML,
            metadata: metadata,
            headings: anchored.headings,
            requiresJavaScript: false
        )
    }
}

// MARK: - Line classification

enum LineKind: Equatable {
    /// Paragraph text, and any line whose inline markup is worth styling.
    case text
    case blank
    /// An ATX heading, or a line of a setext heading's text.
    case heading(Int)
    case setextUnderline
    case fence
    case code
    case html
    case thematicBreak
    case tableHeader
    case tableDelimiter
    case tableRow
    case frontMatterDelimiter
    case frontMatter
}

/// Lines highlighted together: a code block's content, an HTML block or the
/// front matter. `prefixWidth` is how far the block is indented by the
/// containers it sits in (quotes, list items).
struct LineBlock {
    let lines: ClosedRange<Int>
    let language: String?
    let prefixWidth: Int
}

struct LineClassifier {
    private(set) var kinds: [LineKind]
    private(set) var startsListItem: [Bool]
    /// Lines styled as one run, so emphasis and code spans may cross lines.
    private(set) var inlineGroups: [ClosedRange<Int>] = []
    private(set) var highlightedBlocks: [LineBlock] = []
    private(set) var blockStarts: Set<Int> = []
    private(set) var blockEnds: Set<Int> = []

    private let lines: [String]
    private let bodyStart: Int

    init(lines: [String], bodyStart: Int, frontMatterEnd: Int?) {
        self.lines = lines
        self.bodyStart = bodyStart
        kinds = lines.map { $0.allSatisfy(\.isWhitespace) ? .blank : .text }
        startsListItem = Array(repeating: false, count: lines.count)

        if let frontMatterEnd {
            kinds[0] = .frontMatterDelimiter
            kinds[frontMatterEnd] = .frontMatterDelimiter
            for index in 1..<max(1, frontMatterEnd) {
                kinds[index] = .frontMatter
            }
            if frontMatterEnd > 1 {
                highlightedBlocks.append(LineBlock(lines: 1...(frontMatterEnd - 1), language: "yaml", prefixWidth: 0))
            }
            blockStarts.insert(0)
            blockEnds.insert(frontMatterEnd)
        }
    }

    /// The closing `---` (or `...`) of a YAML front matter block, as the
    /// rendered view detects it.
    static func frontMatterEnd(in lines: [String]) -> Int? {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return nil
        }
        for index in lines.indices.dropFirst() {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line == "---" || line == "..." {
                return index
            }
        }
        return nil
    }

    /// Heading anchors by 0-based line, read from cmark's `data-sourcepos`
    /// once `addHeadingAnchors` has given each heading its `id`.
    static func headingAnchorsByLine(in html: String, lineOffset: Int) -> [Int: String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<h[1-6] data-sourcepos="(\d+):[^"]*"[^>]*? id="([^"]+)""#
        ) else {
            return [:]
        }
        let nsHTML = html as NSString
        var anchors: [Int: String] = [:]
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
            guard let line = Int(nsHTML.substring(with: match.range(at: 1))) else {
                continue
            }
            anchors[line - 1 + lineOffset] = nsHTML.substring(with: match.range(at: 2))
        }
        return anchors
    }

    static func removingSourcePositions(from html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #" data-sourcepos="[^"]*""#) else {
            return html
        }
        let range = NSRange(location: 0, length: (html as NSString).length)
        return regex.stringByReplacingMatches(in: html, range: range, withTemplate: "")
    }

    mutating func walk(_ document: UnsafeMutablePointer<cmark_node>) {
        guard let iterator = cmark_iter_new(document) else {
            return
        }
        defer { cmark_iter_free(iterator) }

        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE {
                break
            }
            guard event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator) else {
                continue
            }
            let type = cmark_node_get_type(node)
            guard type != CMARK_NODE_DOCUMENT else {
                continue
            }

            let start = Int(cmark_node_get_start_line(node)) - 1 + bodyStart
            let end = min(Int(cmark_node_get_end_line(node)) - 1 + bodyStart, lines.count - 1)
            guard start >= bodyStart, start <= end else {
                continue
            }
            let column = max(0, Int(cmark_node_get_start_column(node)) - 1)

            switch type {
            case CMARK_NODE_ITEM:
                startsListItem[start] = true
            case CMARK_NODE_PARAGRAPH:
                inlineGroups.append(start...end)
            case CMARK_NODE_HEADING:
                let level = Int(cmark_node_get_heading_level(node))
                if end > start {
                    for index in start..<end {
                        kinds[index] = .heading(level)
                    }
                    kinds[end] = .setextUnderline
                    inlineGroups.append(start...(end - 1))
                } else {
                    kinds[start] = .heading(level)
                    inlineGroups.append(start...start)
                }
            case CMARK_NODE_CODE_BLOCK:
                classifyCodeBlock(node, start: start, end: end, column: column)
            case CMARK_NODE_HTML_BLOCK:
                for index in start...end {
                    kinds[index] = .html
                }
                highlightedBlocks.append(LineBlock(lines: start...end, language: "html", prefixWidth: column))
                blockStarts.insert(start)
                blockEnds.insert(end)
            case CMARK_NODE_THEMATIC_BREAK:
                kinds[start] = .thematicBreak
            default:
                if let name = cmark_node_get_type_string(node), String(cString: name) == "table" {
                    kinds[start] = .tableHeader
                    if start + 1 <= end {
                        kinds[start + 1] = .tableDelimiter
                    }
                    if start + 2 <= end {
                        for index in (start + 2)...end {
                            kinds[index] = .tableRow
                        }
                    }
                    blockStarts.insert(start)
                    blockEnds.insert(end)
                }
            }
        }
    }

    private mutating func classifyCodeBlock(_ node: UnsafeMutablePointer<cmark_node>, start: Int, end: Int, column: Int) {
        var fenceLength: Int32 = 0
        var fenceOffset: Int32 = 0
        var fenceCharacter: CChar = 0
        let fenced = cmark_node_get_fenced(node, &fenceLength, &fenceOffset, &fenceCharacter) != 0
        blockStarts.insert(start)
        blockEnds.insert(end)

        guard fenced else {
            for index in start...end {
                kinds[index] = .code
            }
            highlightedBlocks.append(LineBlock(lines: start...end, language: nil, prefixWidth: column))
            return
        }

        kinds[start] = .fence
        var contentEnd = end
        if end > start, Self.isClosingFence(lines[end], character: fenceCharacter, length: Int(fenceLength)) {
            kinds[end] = .fence
            contentEnd = end - 1
        }
        guard contentEnd > start else {
            return
        }
        for index in (start + 1)...contentEnd {
            kinds[index] = .code
        }
        let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
        let language = info.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() }
        highlightedBlocks.append(LineBlock(lines: (start + 1)...contentEnd, language: language, prefixWidth: column))
    }

    private static func isClosingFence(_ line: String, character: CChar, length: Int) -> Bool {
        let fence = Character(Unicode.Scalar(UInt8(bitPattern: character)))
        let content = line.drop { $0 == " " || $0 == "\t" || $0 == ">" }
        let run = content.prefix { $0 == fence }
        return run.count >= max(3, length) && content.dropFirst(run.count).allSatisfy(\.isWhitespace)
    }
}

// MARK: - Writing

struct LineViewWriter {
    private static let groupSizeLimit = 50_000

    let lines: [String]
    let classifier: LineClassifier
    let anchors: [Int: String]
    let mode: MarkdownViewMode
    /// Off in fast mode: no syntax colours and no inline styling.
    let decorates: Bool

    func html() -> String {
        var inner = [String?](repeating: nil, count: lines.count)
        var quoted = [Bool](repeating: false, count: lines.count)

        for block in classifier.highlightedBlocks {
            writeHighlightedBlock(block, into: &inner)
        }

        for group in classifier.inlineGroups {
            writeInlineGroup(group, into: &inner, quoted: &quoted)
        }

        var output = ""
        output.reserveCapacity(lines.reduce(0) { $0 + $1.utf8.count } * 2)
        for index in lines.indices {
            let kind = classifier.kinds[index]
            let content = inner[index] ?? writeLine(index, kind: kind, quoted: &quoted)
            output += element(for: index, kind: kind, quoted: quoted[index], content: content)
            output += "\n"
        }
        return output
    }

    // MARK: Blocks

    private func writeHighlightedBlock(_ block: LineBlock, into inner: inout [String?]) {
        var prefixes: [Substring] = []
        var contents: [Substring] = []
        for index in block.lines {
            let (prefix, content) = Self.splitBlockPrefix(lines[index], width: block.prefixWidth)
            prefixes.append(prefix)
            contents.append(content)
        }

        let escaped = contents.map { Self.escape($0) }
        var rendered = escaped
        if decorates, block.language != nil {
            let highlighted = SyntaxHighlighter.highlight(escapedCode: escaped.joined(separator: "\n"), language: block.language)
            let split = HTMLLineSplitter.split(highlighted)
            if split.count == escaped.count {
                rendered = split
            }
        }

        for (offset, index) in block.lines.enumerated() {
            inner[index] = Self.blockPrefixHTML(prefixes[offset]) + rendered[offset]
        }
    }

    /// Indentation as is, quote markers dimmed.
    private static func blockPrefixHTML(_ prefix: Substring) -> String {
        prefix.map { $0 == ">" ? marker(">") : escape(String($0)) }.joined()
    }

    /// The container prefix of a line inside a block: at most `width`
    /// characters, and only quote markers and indentation.
    private static func splitBlockPrefix(_ line: String, width: Int) -> (Substring, Substring) {
        var end = line.startIndex
        var count = 0
        while count < width, end < line.endIndex, " \t>".contains(line[end]) {
            end = line.index(after: end)
            count += 1
        }
        return (line[..<end], line[end...])
    }

    // MARK: Inline text

    private func writeInlineGroup(_ group: ClosedRange<Int>, into inner: inout [String?], quoted: inout [Bool]) {
        var prefixes: [String] = []
        var leads: [String] = []
        var rests: [Substring] = []
        var trails: [String] = []

        for index in group {
            let prefix = ContainerPrefix(line: lines[index], startsListItem: classifier.startsListItem[index])
            quoted[index] = prefix.isQuoted
            var rest = prefix.rest
            var lead = ""
            var trail = ""
            if case .heading = classifier.kinds[index], let atx = ATXHeading(rest) {
                lead = Self.marker(atx.opening) + Self.escape(atx.space)
                trail = atx.closing.isEmpty ? "" : Self.marker(atx.closing)
                rest = atx.content
            }
            prefixes.append(prefix.html)
            leads.append(lead)
            rests.append(rest)
            trails.append(trail)
        }

        let joined = rests.joined(separator: "\n")
        var rendered: [String]
        if decorates, joined.unicodeScalars.count <= Self.groupSizeLimit {
            rendered = HTMLLineSplitter.split(InlineMarkup.render(joined, inTable: false, previewsImages: mode == .markup))
            if rendered.count != rests.count {
                rendered = rests.map { Self.escape($0) }
            }
        } else {
            rendered = rests.map { Self.escape($0) }
        }

        for (offset, index) in group.enumerated() {
            inner[index] = prefixes[offset] + leads[offset] + rendered[offset] + trails[offset]
        }
    }

    /// Lines outside paragraphs and blocks: table rows, breaks, setext
    /// underlines, link reference definitions and blank lines.
    private func writeLine(_ index: Int, kind: LineKind, quoted: inout [Bool]) -> String {
        let line = lines[index]
        switch kind {
        case .blank:
            return Self.escape(line)
        case .frontMatterDelimiter:
            return Self.marker(line)
        case .fence:
            let prefix = ContainerPrefix(line: line, startsListItem: classifier.startsListItem[index])
            let rest = prefix.rest
            let fence = rest.prefix { $0 == "`" || $0 == "~" }
            let info = rest.dropFirst(fence.count)
            let infoHTML = info.isEmpty ? "" : "<span class=\"inf\">\(Self.escape(info))</span>"
            return prefix.html + Self.marker(fence) + infoHTML
        case .setextUnderline, .thematicBreak, .tableDelimiter:
            let prefix = ContainerPrefix(line: line, startsListItem: classifier.startsListItem[index])
            quoted[index] = prefix.isQuoted
            return prefix.html + Self.marker(prefix.rest)
        case .tableHeader, .tableRow:
            let prefix = ContainerPrefix(line: line, startsListItem: classifier.startsListItem[index])
            quoted[index] = prefix.isQuoted
            let content = decorates
                ? InlineMarkup.render(prefix.rest, inTable: true, previewsImages: mode == .markup)
                : Self.escape(prefix.rest)
            return prefix.html + content
        case .text, .heading:
            let prefix = ContainerPrefix(line: line, startsListItem: classifier.startsListItem[index])
            quoted[index] = prefix.isQuoted
            if let definition = Self.referenceDefinition(prefix.rest) {
                return prefix.html + definition
            }
            let content = decorates
                ? InlineMarkup.render(prefix.rest, inTable: false, previewsImages: mode == .markup)
                : Self.escape(prefix.rest)
            return prefix.html + content
        case .code, .html, .frontMatter:
            return Self.escape(line)
        }
    }

    /// `[label]: destination "title"`
    private static func referenceDefinition(_ text: Substring) -> String? {
        guard text.first == "[", !text.hasPrefix("[^"),
              let close = text.range(of: "]:") else {
            return nil
        }
        let label = text[..<close.upperBound]
        let rest = text[close.upperBound...]
        let space = rest.prefix { $0 == " " || $0 == "\t" }
        let destination = rest.dropFirst(space.count).prefix { !$0.isWhitespace }
        guard !destination.isEmpty else {
            return nil
        }
        let tail = rest.dropFirst(space.count + destination.count)
        return marker(label) + escape(space) + "<span class=\"u\">\(escape(destination))</span>" + escape(tail)
    }

    // MARK: Elements

    private func element(for index: Int, kind: LineKind, quoted: Bool, content: String) -> String {
        // An empty element would vanish from copied text: a <br> keeps the blank line.
        let content = content.isEmpty ? "<br>" : content
        var classes = "l"
        switch kind {
        case .fence: classes += " c cf"
        case .code: classes += " c"
        case .html: classes += " x"
        case .thematicBreak: classes += " hr"
        case .setextUnderline: classes += " hu"
        case .tableHeader: classes += " t th"
        case .tableDelimiter: classes += " t td"
        case .tableRow: classes += " t"
        case .frontMatterDelimiter, .frontMatter: classes += " fm"
        case .text, .blank, .heading: break
        }
        if quoted { classes += " q" }
        if classifier.blockStarts.contains(index) { classes += " b0" }
        if classifier.blockEnds.contains(index) { classes += " b1" }

        if case let .heading(level) = kind {
            let tag = "h\(min(6, max(1, level)))"
            let id = anchors[index].map { " id=\"\(Self.escape($0))\"" } ?? ""
            return "<\(tag) class=\"\(classes)\"\(id)>\(content)</\(tag)>"
        }
        return "<div class=\"\(classes)\">\(content)</div>"
    }

    static func marker<S: StringProtocol>(_ text: S) -> String {
        text.isEmpty ? "" : "<span class=\"m\">\(escape(text))</span>"
    }

    static func escape<S: StringProtocol>(_ text: S) -> String {
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for character in text {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            default: output.append(character)
            }
        }
        return output
    }
}

/// Quote markers, list markers and task boxes at the start of a line.
struct ContainerPrefix {
    let html: String
    let rest: Substring
    let isQuoted: Bool

    init(line: String, startsListItem: Bool) {
        var html = ""
        var index = line.startIndex
        var isQuoted = false
        var sawListMarker = false

        func skipSpaces() {
            let start = index
            while index < line.endIndex, line[index] == " " || line[index] == "\t" {
                index = line.index(after: index)
            }
            html += String(line[start..<index])
        }

        while true {
            skipSpaces()
            guard index < line.endIndex else { break }
            if line[index] == ">" {
                isQuoted = true
                html += LineViewWriter.marker(">")
                index = line.index(after: index)
                continue
            }
            guard startsListItem, let markerEnd = Self.listMarkerEnd(in: line, from: index) else {
                break
            }
            html += LineViewWriter.marker(line[index..<markerEnd])
            index = markerEnd
            sawListMarker = true
        }

        if sawListMarker, let boxEnd = Self.taskBoxEnd(in: line, from: index) {
            let box = line[index..<boxEnd]
            let checked = box.contains("x") || box.contains("X")
            html += "<span class=\"m tk\(checked ? " done" : "")\">\(LineViewWriter.escape(box))</span>"
            index = boxEnd
        }

        self.html = html
        self.rest = line[index...]
        self.isQuoted = isQuoted
    }

    /// `-`, `+`, `*` or `1.` / `1)`, followed by a space or the end of the line.
    private static func listMarkerEnd(in line: String, from start: String.Index) -> String.Index? {
        var index = start
        if "-+*".contains(line[index]) {
            index = line.index(after: index)
        } else {
            var digits = 0
            while index < line.endIndex, line[index].isASCII, line[index].isNumber, digits < 9 {
                index = line.index(after: index)
                digits += 1
            }
            guard digits > 0, index < line.endIndex, line[index] == "." || line[index] == ")" else {
                return nil
            }
            index = line.index(after: index)
        }
        guard index == line.endIndex || line[index] == " " || line[index] == "\t" else {
            return nil
        }
        return index
    }

    private static func taskBoxEnd(in line: String, from start: String.Index) -> String.Index? {
        let rest = line[start...]
        guard rest.count >= 3, rest.hasPrefix("["),
              let close = rest.index(rest.startIndex, offsetBy: 2, limitedBy: rest.endIndex),
              close < rest.endIndex, rest[close] == "]",
              " xX".contains(rest[rest.index(after: rest.startIndex)]) else {
            return nil
        }
        let end = rest.index(after: close)
        guard end == rest.endIndex || rest[end] == " " || rest[end] == "\t" else {
            return nil
        }
        return end
    }
}

/// `## Title ##`: the opening hashes, the space after them, the text and an
/// optional closing sequence.
struct ATXHeading {
    let opening: Substring
    let space: Substring
    let content: Substring
    let closing: Substring

    init?(_ text: Substring) {
        let hashes = text.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else {
            return nil
        }
        let afterHashes = text.dropFirst(hashes.count)
        guard afterHashes.isEmpty || afterHashes.first == " " || afterHashes.first == "\t" else {
            return nil
        }
        let space = afterHashes.prefix { $0 == " " || $0 == "\t" }
        var content = afterHashes.dropFirst(space.count)
        var closing = content[content.endIndex...]

        let trimmed = content.reversed().drop { $0 == " " || $0 == "\t" }
        let closingHashes = trimmed.prefix { $0 == "#" }.count
        if closingHashes > 0 {
            let beforeHashes = trimmed.dropFirst(closingHashes)
            if beforeHashes.isEmpty || beforeHashes.first == " " || beforeHashes.first == "\t" {
                let keptLength = beforeHashes.count
                let splitIndex = content.index(content.startIndex, offsetBy: keptLength)
                closing = content[splitIndex...]
                content = content[..<splitIndex]
            }
        }

        opening = hashes
        self.space = space
        self.content = content
        self.closing = closing
    }
}

// MARK: - Inline markup

/// Styles emphasis, code spans, links, images, autolinks and inline HTML in
/// a run of text, keeping every marker in the output.
struct InlineMarkup {
    private static let alertKinds: Set<String> = ["note", "tip", "important", "warning", "caution"]
    private static let maximumDepth = 6

    /// Image previews wait for the end of their source line, so a linked
    /// image or a row of badges does not split the line's text.
    private final class PendingPreviews {
        var images: [String] = []

        func flush() -> String {
            guard !images.isEmpty else { return "" }
            defer { images.removeAll() }
            return "<span class=\"img\">\(images.joined())</span>"
        }
    }

    private let scalars: [Unicode.Scalar]
    private let inTable: Bool
    private let previewsImages: Bool
    private let pendingPreviews = PendingPreviews()

    static func render<S: StringProtocol>(_ text: S, inTable: Bool, previewsImages: Bool) -> String {
        let markup = InlineMarkup(scalars: Array(text.unicodeScalars), inTable: inTable, previewsImages: previewsImages)
        return markup.render(0..<markup.scalars.count, depth: 0) + markup.pendingPreviews.flush()
    }

    private init(scalars: [Unicode.Scalar], inTable: Bool, previewsImages: Bool) {
        self.scalars = scalars
        self.inTable = inTable
        self.previewsImages = previewsImages
    }

    private func render(_ range: Range<Int>, depth: Int) -> String {
        guard depth <= Self.maximumDepth else {
            return escape(range)
        }

        var output = ""
        var index = range.lowerBound
        let end = range.upperBound

        while index < end {
            let scalar = scalars[index]
            switch scalar {
            case "\\":
                if index + 1 < end, isASCIIPunctuation(scalars[index + 1]) {
                    output += marker(index..<(index + 1)) + escape(index + 1..<index + 2)
                    index += 2
                    continue
                }
            case "`":
                let run = runLength(of: "`", at: index, end: end)
                if let close = codeSpanClose(from: index + run, length: run, end: end) {
                    output += "<span class=\"cd\">" + marker(index..<(index + run))
                        + escape((index + run)..<close)
                        + marker(close..<(close + run)) + "</span>"
                    index = close + run
                } else {
                    output += escape(index..<(index + run))
                    index += run
                }
                continue
            case "<":
                if let (html, next) = angleBracket(at: index, end: end) {
                    output += html
                    index = next
                    continue
                }
            case "!":
                if index + 1 < end, scalars[index + 1] == "[", let (html, next) = link(at: index + 1, image: true, end: end, depth: depth) {
                    output += html
                    index = next
                    continue
                }
            case "[":
                if let (html, next) = link(at: index, image: false, end: end, depth: depth) {
                    output += html
                    index = next
                    continue
                }
            case "*", "_", "~":
                if let (html, next) = emphasis(at: index, end: end, depth: depth) {
                    output += html
                    index = next
                    continue
                }
                let run = runLength(of: scalar, at: index, end: end)
                output += escape(index..<(index + run))
                index += run
                continue
            case "|":
                if inTable {
                    output += marker(index..<(index + 1))
                    index += 1
                    continue
                }
            case "h", "w":
                if let next = bareURLEnd(at: index, start: range.lowerBound, end: end) {
                    output += "<span class=\"a\">\(escape(index..<next))</span>"
                    index = next
                    continue
                }
            case "\n":
                if depth == 0 {
                    output += pendingPreviews.flush()
                }
            default:
                break
            }
            output += escape(index..<(index + 1))
            index += 1
        }
        return output
    }

    // MARK: Code spans

    private func codeSpanClose(from start: Int, length: Int, end: Int) -> Int? {
        var index = start
        while index < end {
            if scalars[index] == "`" {
                let run = runLength(of: "`", at: index, end: end)
                if run == length {
                    return index
                }
                index += run
            } else {
                index += 1
            }
        }
        return nil
    }

    /// Skips an escaped character or a whole code span, so delimiters inside
    /// them are not taken for markup.
    private func skipLiteral(at index: Int, end: Int) -> Int? {
        if scalars[index] == "\\", index + 1 < end, isASCIIPunctuation(scalars[index + 1]) {
            return index + 2
        }
        if scalars[index] == "`" {
            let run = runLength(of: "`", at: index, end: end)
            if let close = codeSpanClose(from: index + run, length: run, end: end) {
                return close + run
            }
            return index + run
        }
        return nil
    }

    // MARK: Emphasis

    private func emphasis(at index: Int, end: Int, depth: Int) -> (String, Int)? {
        let delimiter = scalars[index]
        let run = runLength(of: delimiter, at: index, end: end)
        guard run <= (delimiter == "~" ? 2 : 3), index + run < end else {
            return nil
        }
        guard !isWhitespace(scalars[index + run]) else {
            return nil
        }
        if delimiter == "_", index > 0, isAlphanumeric(scalars[index - 1]) {
            return nil
        }

        var cursor = index + run
        while cursor < end {
            if let next = skipLiteral(at: cursor, end: end) {
                cursor = next
                continue
            }
            if scalars[cursor] == delimiter {
                let closeRun = runLength(of: delimiter, at: cursor, end: end)
                let closesHere = closeRun == run
                    && cursor > index + run
                    && !isWhitespace(scalars[cursor - 1])
                    && (delimiter != "_" || cursor + closeRun >= end || !isAlphanumeric(scalars[cursor + closeRun]))
                if closesHere {
                    let (open, close): (String, String)
                    switch (delimiter, run) {
                    case ("~", _): (open, close) = ("<del>", "</del>")
                    case (_, 1): (open, close) = ("<em>", "</em>")
                    case (_, 2): (open, close) = ("<strong>", "</strong>")
                    default: (open, close) = ("<strong><em>", "</em></strong>")
                    }
                    let html = marker(index..<(index + run)) + open
                        + render((index + run)..<cursor, depth: depth + 1)
                        + close + marker(cursor..<(cursor + run))
                    return (html, cursor + run)
                }
                cursor += closeRun
                continue
            }
            cursor += 1
        }
        return nil
    }

    // MARK: Links

    /// `[text](destination)`, `[text][label]`, footnote references `[^1]`
    /// and alert labels `[!NOTE]`. `index` is the opening bracket.
    private func link(at index: Int, image: Bool, end: Int, depth: Int) -> (String, Int)? {
        guard let close = matchingClose(from: index, open: "[", close: "]", end: end) else {
            return nil
        }
        let textRange = (index + 1)..<close
        let opening = image ? (index - 1)..<(index + 1) : index..<(index + 1)

        if !image, textRange.count > 1, scalars[index + 1] == "^" {
            return ("<span class=\"fn\">\(escape(index..<(close + 1)))</span>", close + 1)
        }
        if !image, scalars.indices.contains(index + 1), scalars[index + 1] == "!" {
            let word = String(String.UnicodeScalarView(scalars[(index + 2)..<close])).lowercased()
            if Self.alertKinds.contains(word) {
                return ("<span class=\"al al-\(word)\">\(escape(index..<(close + 1)))</span>", close + 1)
            }
        }

        let after = close + 1
        if after < end, scalars[after] == "(", let destinationClose = matchingClose(from: after, open: "(", close: ")", end: end) {
            let destination = (after + 1)..<destinationClose
            var html = marker(opening) + "<span class=\"a\">" + render(textRange, depth: depth + 1) + "</span>"
                + marker(close..<(after + 1)) + "<span class=\"u\">\(escape(destination))</span>"
                + marker(destinationClose..<(destinationClose + 1))
            if image, previewsImages, let source = imageSource(destination) {
                pendingPreviews.images.append("<img src=\"\(LineViewWriter.escape(source))\" alt=\"\">")
            }
            return (html, destinationClose + 1)
        }
        if after < end, scalars[after] == "[", let labelClose = matchingClose(from: after, open: "[", close: "]", end: end) {
            let html = marker(opening) + "<span class=\"a\">" + render(textRange, depth: depth + 1) + "</span>"
                + marker(close..<(after + 1)) + "<span class=\"u\">\(escape((after + 1)..<labelClose))</span>"
                + marker(labelClose..<(labelClose + 1))
            return (html, labelClose + 1)
        }
        return nil
    }

    /// The image URL of a link destination: `<url>` or the part before a title.
    private func imageSource(_ destination: Range<Int>) -> String? {
        let text = String(String.UnicodeScalarView(scalars[destination])).trimmingCharacters(in: .whitespaces)
        let source: String
        if text.hasPrefix("<"), let close = text.firstIndex(of: ">") {
            source = String(text[text.index(after: text.startIndex)..<close])
        } else {
            source = String(text.prefix { !$0.isWhitespace })
        }
        return source.isEmpty ? nil : source
    }

    private func matchingClose(from index: Int, open: Unicode.Scalar, close: Unicode.Scalar, end: Int) -> Int? {
        var depth = 0
        var cursor = index
        while cursor < end {
            if cursor > index, let next = skipLiteral(at: cursor, end: end) {
                cursor = next
                continue
            }
            let scalar = scalars[cursor]
            if scalar == open {
                depth += 1
            } else if scalar == close {
                depth -= 1
                if depth == 0 {
                    return cursor
                }
            }
            cursor += 1
        }
        return nil
    }

    // MARK: Autolinks and HTML

    /// `<https://…>`, `<me@example.com>` and inline HTML tags or comments.
    private func angleBracket(at index: Int, end: Int) -> (String, Int)? {
        guard index + 1 < end else {
            return nil
        }
        var cursor = index + 1
        while cursor < end, scalars[cursor] != ">", scalars[cursor] != "<", scalars[cursor] != "\n" {
            cursor += 1
        }
        if cursor < end, scalars[cursor] == ">", cursor > index + 1 {
            let inner = String(String.UnicodeScalarView(scalars[(index + 1)..<cursor]))
            if !inner.contains(" "), inner.contains(":") || inner.contains("@") {
                let html = marker(index..<(index + 1)) + "<span class=\"a\">\(escape((index + 1)..<cursor))</span>"
                    + marker(cursor..<(cursor + 1))
                return (html, cursor + 1)
            }
        }

        let next = scalars[index + 1]
        if next == "!", hasPrefix("<!--", at: index, end: end) {
            var close = index + 4
            while close + 2 < end, !hasPrefix("-->", at: close, end: end) {
                close += 1
            }
            guard close + 2 < end else {
                return nil
            }
            return ("<span class=\"ht\">\(escape(index..<(close + 3)))</span>", close + 3)
        }
        let nameStart = next == "/" ? index + 2 : index + 1
        guard nameStart < end, isASCIILetter(scalars[nameStart]) else {
            return nil
        }
        var close = nameStart
        while close < end, scalars[close] != ">", scalars[close] != "<" {
            close += 1
        }
        guard close < end, scalars[close] == ">" else {
            return nil
        }
        return ("<span class=\"ht\">\(escape(index..<(close + 1)))</span>", close + 1)
    }

    /// `https://…`, `http://…` and `www.…`, as GitHub links them.
    private func bareURLEnd(at index: Int, start: Int, end: Int) -> Int? {
        if index > start {
            let previous = scalars[index - 1]
            guard isWhitespace(previous) || "(*_~\"'".unicodeScalars.contains(previous) else {
                return nil
            }
        }
        guard hasPrefix("https://", at: index, end: end)
            || hasPrefix("http://", at: index, end: end)
            || hasPrefix("www.", at: index, end: end) else {
            return nil
        }
        var cursor = index
        while cursor < end, !isWhitespace(scalars[cursor]), scalars[cursor] != "<" {
            cursor += 1
        }
        while cursor > index, ".,:;!?\"')]*_~".unicodeScalars.contains(scalars[cursor - 1]) {
            cursor -= 1
        }
        return cursor > index + 4 ? cursor : nil
    }

    // MARK: Helpers

    private func runLength(of scalar: Unicode.Scalar, at index: Int, end: Int) -> Int {
        var cursor = index
        while cursor < end, scalars[cursor] == scalar {
            cursor += 1
        }
        return cursor - index
    }

    private func hasPrefix(_ prefix: String, at index: Int, end: Int) -> Bool {
        var cursor = index
        for scalar in prefix.unicodeScalars {
            guard cursor < end, scalars[cursor] == scalar else {
                return false
            }
            cursor += 1
        }
        return true
    }

    private func marker(_ range: Range<Int>) -> String {
        range.isEmpty ? "" : "<span class=\"m\">\(escape(range))</span>"
    }

    private func escape(_ range: Range<Int>) -> String {
        var output = ""
        for scalar in scalars[range] {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    private func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace
    }

    private func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    private func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
    }

    private func isASCIIPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".unicodeScalars.contains(scalar)
    }
}

// MARK: - Splitting highlighted HTML into lines

/// Splits HTML whose elements may span line breaks into one fragment per
/// line, closing the open elements at each break and opening them again on
/// the next line.
enum HTMLLineSplitter {
    private static let voidElements: Set<String> = ["img", "br", "input", "hr", "wbr"]

    static func split(_ html: String) -> [String] {
        var lines: [String] = []
        var current = ""
        var open: [(tag: Substring, name: Substring)] = []
        var index = html.startIndex

        while index < html.endIndex {
            let character = html[index]
            if character == "<", let close = html[index...].firstIndex(of: ">") {
                let tag = html[index...close]
                current.append(contentsOf: tag)
                if tag.hasPrefix("</") {
                    if !open.isEmpty {
                        open.removeLast()
                    }
                } else if !tag.hasSuffix("/>") {
                    let name = tag.dropFirst().prefix { $0.isLetter || $0.isNumber }
                    if !voidElements.contains(name.lowercased()) {
                        open.append((tag, name))
                    }
                }
                index = html.index(after: close)
            } else if character == "\n" {
                for element in open.reversed() {
                    current += "</\(element.name)>"
                }
                lines.append(current)
                current = open.map { String($0.tag) }.joined()
                index = html.index(after: index)
            } else {
                current.append(character)
                index = html.index(after: index)
            }
        }
        lines.append(current)
        return lines
    }
}
