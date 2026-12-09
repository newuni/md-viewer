import Foundation

/// Removes active content from the HTML produced for a Markdown document.
///
/// The scanner follows the HTML tokenizer's rules for tags, attributes and
/// comments, so what it treats as a tag is what a browser treats as a tag.
/// Tags that need no change are copied byte for byte.
enum HTMLSanitizer {
    /// Elements removed together with everything up to their closing tag.
    private static let elementsDroppedWithContent: Set<String> = [
        "script", "iframe", "noembed", "noframes"
    ]

    /// Elements whose tags are removed; their children, if any, are kept.
    private static let elementsDropped: Set<String> = [
        "meta", "base", "link", "form", "object", "embed", "applet",
        "frame", "frameset", "portal", "animate", "set",
        "animatemotion", "animatetransform", "handler"
    ]

    /// Attributes whose value is navigated to or loaded as a URL.
    private static let urlAttributes: Set<String> = [
        "href", "src", "xlink:href", "action", "formaction", "poster",
        "background", "data", "cite", "ping", "lowsrc", "dynsrc", "codebase"
    ]

    static func sanitize(_ html: String) -> String {
        let input = Array(html.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(input.count)

        var index = 0
        var textStart = 0

        while index < input.count {
            guard input[index] == .lessThan, index + 1 < input.count else {
                index += 1
                continue
            }

            let next = input[index + 1]
            if next == .exclamation || next == .question {
                output.append(contentsOf: input[textStart..<index])
                index = endOfMarkupDeclaration(in: input, from: index)
                textStart = index
            } else if next.isASCIILetter || (next == .slash && index + 2 < input.count && input[index + 2].isASCIILetter) {
                output.append(contentsOf: input[textStart..<index])
                guard let tag = Tag.parse(input, at: index) else {
                    // An unterminated tag is dropped by browsers as well.
                    return String(decoding: output, as: UTF8.self)
                }
                index = tag.end
                emit(tag, from: input, into: &output, index: &index)
                textStart = index
            } else {
                index += 1
            }
        }

        output.append(contentsOf: input[textStart..<input.count])
        return String(decoding: output, as: UTF8.self)
    }

    private static func emit(_ tag: Tag, from input: [UInt8], into output: inout [UInt8], index: inout Int) {
        if elementsDroppedWithContent.contains(tag.name) {
            if !tag.isEndTag {
                index = endOfClosingTag(named: tag.name, in: input, from: index)
            }
            return
        }

        if elementsDropped.contains(tag.name) {
            return
        }

        guard !tag.isEndTag else {
            output.append(contentsOf: input[tag.start..<tag.end])
            return
        }

        let needsRewrite = tag.attributes.contains { attribute in
            attribute.isEventHandler || isUnsafeURLAttribute(attribute)
        }
        guard needsRewrite else {
            output.append(contentsOf: input[tag.start..<tag.end])
            return
        }

        var rebuilt = "<" + tag.rawName
        for attribute in tag.attributes where !attribute.isEventHandler {
            rebuilt += " " + attribute.rawName
            guard let value = attribute.value else {
                continue
            }
            let safeValue = isUnsafeURLAttribute(attribute) ? "#" : value
            let quote = attribute.quote ?? "\""
            let escapedValue = attribute.quote == nil
                ? safeValue.replacingOccurrences(of: "\"", with: "&quot;")
                : safeValue
            rebuilt += "=" + quote + escapedValue + quote
        }
        rebuilt += tag.isSelfClosing ? " />" : ">"
        output.append(contentsOf: Array(rebuilt.utf8))
    }

    private static func isUnsafeURLAttribute(_ attribute: Tag.Attribute) -> Bool {
        guard urlAttributes.contains(attribute.name), let value = attribute.value else {
            return false
        }
        return isUnsafeURL(value)
    }

    static func isUnsafeURL(_ value: String) -> Bool {
        let normalized = decodeCharacterReferences(value)
            .unicodeScalars
            .filter { $0.value > 0x20 && $0.value != 0x7F }
            .map(String.init)
            .joined()
            .lowercased()

        if normalized.hasPrefix("javascript:") || normalized.hasPrefix("vbscript:") || normalized.hasPrefix("livescript:") {
            return true
        }
        if normalized.hasPrefix("data:") {
            return !normalized.hasPrefix("data:image/")
        }
        return false
    }

    /// Decodes the character references a browser would decode in an attribute
    /// value, enough to reveal a URL scheme hidden behind them.
    private static func decodeCharacterReferences(_ value: String) -> String {
        guard value.contains("&") else {
            return value
        }

        let namedReferences: [String: String] = [
            "colon": ":", "tab": "\t", "newline": "\n", "amp": "&",
            "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "sol": "/",
            "lpar": "(", "rpar": ")", "period": ".", "semi": ";"
        ]

        var result = ""
        var scalars = value.unicodeScalars[...]
        while let scalar = scalars.first {
            scalars = scalars.dropFirst()
            guard scalar == "&" else {
                result.unicodeScalars.append(scalar)
                continue
            }

            if scalars.first == "#" {
                var digits = scalars.dropFirst()
                let isHex = digits.first == "x" || digits.first == "X"
                if isHex {
                    digits = digits.dropFirst()
                }
                let numberScalars = digits.prefix { scalar in
                    isHex ? scalar.properties.isASCIIHexDigit : ("0"..."9").contains(scalar)
                }
                if !numberScalars.isEmpty,
                   let code = UInt32(String(String.UnicodeScalarView(numberScalars)), radix: isHex ? 16 : 10),
                   let decoded = Unicode.Scalar(code) {
                    result.unicodeScalars.append(decoded)
                    scalars = digits.dropFirst(numberScalars.count)
                    if scalars.first == ";" {
                        scalars = scalars.dropFirst()
                    }
                    continue
                }
            } else {
                let nameScalars = scalars.prefix { $0.properties.isAlphabetic }
                let name = String(String.UnicodeScalarView(nameScalars)).lowercased()
                if let decoded = namedReferences[name] {
                    result += decoded
                    scalars = scalars.dropFirst(nameScalars.count)
                    if scalars.first == ";" {
                        scalars = scalars.dropFirst()
                    }
                    continue
                }
            }

            result.unicodeScalars.append(scalar)
        }
        return result
    }

    /// Returns the index just past a comment, doctype, CDATA section or
    /// processing instruction that starts at `start`, following the browser's
    /// rules for where each one ends.
    private static func endOfMarkupDeclaration(in input: [UInt8], from start: Int) -> Int {
        let isComment = input.count >= start + 4
            && input[start + 1] == .exclamation
            && input[start + 2] == .hyphen
            && input[start + 3] == .hyphen

        guard isComment else {
            return index(after: .greaterThan, in: input, from: start + 2)
        }

        let bodyStart = start + 4
        if bodyStart < input.count, input[bodyStart] == .greaterThan {
            return bodyStart + 1
        }
        if bodyStart + 1 < input.count, input[bodyStart] == .hyphen, input[bodyStart + 1] == .greaterThan {
            return bodyStart + 2
        }

        var index = bodyStart
        while index + 2 < input.count {
            if input[index] == .hyphen, input[index + 1] == .hyphen {
                if input[index + 2] == .greaterThan {
                    return index + 3
                }
                if index + 3 < input.count, input[index + 2] == .exclamation, input[index + 3] == .greaterThan {
                    return index + 4
                }
            }
            index += 1
        }
        return input.count
    }

    /// Returns the index just past `</name ...>` (case-insensitive), or the end
    /// of input when the element is never closed.
    private static func endOfClosingTag(named name: String, in input: [UInt8], from start: Int) -> Int {
        let nameBytes = Array(name.utf8)
        var index = start
        while index + 1 + nameBytes.count < input.count {
            if input[index] == .lessThan, input[index + 1] == .slash {
                let candidate = input[(index + 2)..<(index + 2 + nameBytes.count)].map(\.asciiLowercased)
                let after = index + 2 + nameBytes.count
                if candidate == nameBytes, after >= input.count || input[after].endsTagName {
                    return self.index(after: .greaterThan, in: input, from: after)
                }
            }
            index += 1
        }
        return input.count
    }

    private static func index(after byte: UInt8, in input: [UInt8], from start: Int) -> Int {
        guard start < input.count, let found = input[start...].firstIndex(of: byte) else {
            return input.count
        }
        return found + 1
    }
}

private struct Tag {
    struct Attribute {
        let rawName: String
        let value: String?
        let quote: String?

        var name: String { rawName.lowercased() }
        var isEventHandler: Bool { name.hasPrefix("on") }
    }

    let start: Int
    let end: Int
    let rawName: String
    let isEndTag: Bool
    let isSelfClosing: Bool
    let attributes: [Attribute]

    var name: String { rawName.lowercased() }

    /// Parses the tag starting at `start` (which holds `<`). Returns nil when
    /// the input ends before the tag does.
    static func parse(_ input: [UInt8], at start: Int) -> Tag? {
        var index = start + 1
        let isEndTag = input[index] == .slash
        if isEndTag {
            index += 1
        }

        let nameStart = index
        while index < input.count, !input[index].endsTagName {
            index += 1
        }
        let rawName = String(decoding: input[nameStart..<index], as: UTF8.self)

        var attributes: [Attribute] = []
        var isSelfClosing = false

        while index < input.count {
            let byte = input[index]
            if byte.isHTMLWhitespace {
                index += 1
                continue
            }
            if byte == .greaterThan {
                return Tag(
                    start: start,
                    end: index + 1,
                    rawName: rawName,
                    isEndTag: isEndTag,
                    isSelfClosing: isSelfClosing,
                    attributes: attributes
                )
            }
            if byte == .slash {
                isSelfClosing = index + 1 < input.count && input[index + 1] == .greaterThan
                index += 1
                continue
            }
            isSelfClosing = false

            // Attribute name: the first character may be "=", later ones end at it.
            let attributeNameStart = index
            index += 1
            while index < input.count,
                  !input[index].isHTMLWhitespace,
                  input[index] != .slash,
                  input[index] != .greaterThan,
                  input[index] != .equals {
                index += 1
            }
            let attributeName = String(decoding: input[attributeNameStart..<index], as: UTF8.self)

            var lookahead = index
            while lookahead < input.count, input[lookahead].isHTMLWhitespace {
                lookahead += 1
            }
            guard lookahead < input.count, input[lookahead] == .equals else {
                attributes.append(Attribute(rawName: attributeName, value: nil, quote: nil))
                continue
            }

            index = lookahead + 1
            while index < input.count, input[index].isHTMLWhitespace {
                index += 1
            }
            guard index < input.count else {
                return nil
            }

            let quoteByte = input[index]
            if quoteByte == .doubleQuote || quoteByte == .singleQuote {
                let valueStart = index + 1
                guard let valueEnd = input[valueStart...].firstIndex(of: quoteByte) else {
                    return nil
                }
                attributes.append(Attribute(
                    rawName: attributeName,
                    value: String(decoding: input[valueStart..<valueEnd], as: UTF8.self),
                    quote: quoteByte == .doubleQuote ? "\"" : "'"
                ))
                index = valueEnd + 1
            } else {
                let valueStart = index
                while index < input.count, !input[index].isHTMLWhitespace, input[index] != .greaterThan {
                    index += 1
                }
                attributes.append(Attribute(
                    rawName: attributeName,
                    value: String(decoding: input[valueStart..<index], as: UTF8.self),
                    quote: nil
                ))
            }
        }

        return nil
    }
}

private extension UInt8 {
    static let lessThan = UInt8(ascii: "<")
    static let greaterThan = UInt8(ascii: ">")
    static let slash = UInt8(ascii: "/")
    static let exclamation = UInt8(ascii: "!")
    static let question = UInt8(ascii: "?")
    static let hyphen = UInt8(ascii: "-")
    static let equals = UInt8(ascii: "=")
    static let doubleQuote = UInt8(ascii: "\"")
    static let singleQuote = UInt8(ascii: "'")

    var isASCIILetter: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
    }

    /// Whitespace as the HTML tokenizer defines it (tab, LF, FF, CR, space).
    var isHTMLWhitespace: Bool {
        self == 0x09 || self == 0x0A || self == 0x0C || self == 0x0D || self == 0x20
    }

    var endsTagName: Bool {
        isHTMLWhitespace || self == .slash || self == .greaterThan
    }

    var asciiLowercased: UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self) ? self + 32 : self
    }
}
