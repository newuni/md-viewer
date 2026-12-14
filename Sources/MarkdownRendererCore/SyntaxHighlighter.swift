import Foundation

/// Colours fenced code by scanning it once, token by token, and escaping
/// everything it writes. Every character of the input comes out exactly once,
/// so highlighting can never drop or reorder code.
enum SyntaxHighlighter {
    /// `escapedCode` is the content of a `<pre><code>` element as cmark wrote
    /// it. Code that carries markup of its own (raw HTML written by the
    /// author) is returned untouched.
    static func highlight(escapedCode: String, language: String?) -> String {
        guard let language, !escapedCode.contains("<") else {
            return escapedCode
        }
        let code = decodeEntities(escapedCode)

        switch language {
        case "diff", "patch":
            return highlightDiff(code)
        case "html", "xml", "svg", "xhtml", "plist", "vue":
            return highlightMarkup(code)
        default:
            guard let rules = LanguageRules.rules(for: language) else {
                return escapedCode
            }
            var scanner = Scanner(code: code, rules: rules)
            return scanner.run()
        }
    }

    // MARK: - Generic scanner

    private struct Scanner {
        let scalars: [Unicode.Scalar]
        let rules: LanguageRules
        var output = ""
        var index = 0
        /// Index where the current line starts, for line-oriented rules.
        var lineStart = 0

        init(code: String, rules: LanguageRules) {
            self.scalars = Array(code.unicodeScalars)
            self.rules = rules
            output.reserveCapacity(code.utf8.count * 2)
        }

        mutating func run() -> String {
            while index < scalars.count {
                let scalar = scalars[index]

                if scalar == "\n" {
                    output.append("\n")
                    index += 1
                    lineStart = index
                    continue
                }

                if let end = matchComment() {
                    emit(from: index, to: end, as: "tok-comment")
                    continue
                }

                if let end = matchString() {
                    let tokenClass = rules.keysBeforeColon && isFollowedByColon(end) ? "tok-property" : "tok-string"
                    emit(from: index, to: end, as: tokenClass)
                    continue
                }

                if rules.variablePrefix.contains(scalar), let end = matchVariable() {
                    emit(from: index, to: end, as: "tok-meta")
                    continue
                }

                if rules.metaPrefix.contains(scalar), index + 1 < scalars.count, scalars[index + 1].isIdentifierStart {
                    let end = identifierEnd(from: index + 1)
                    emit(from: index, to: end, as: "tok-meta")
                    continue
                }

                if scalar.isDigit, !previousIsIdentifier() {
                    emit(from: index, to: numberEnd(from: index), as: "tok-number")
                    continue
                }

                if scalar.isIdentifierStart || (rules.allowsDollarInIdentifiers && scalar == "$") {
                    let end = identifierEnd(from: index)
                    let word = String(String.UnicodeScalarView(scalars[index..<end]))
                    emit(from: index, to: end, as: classify(word: word, end: end))
                    continue
                }

                append(scalar)
                index += 1
            }
            return output
        }

        private func classify(word: String, end: Int) -> String? {
            if rules.keysBeforeColon, isLineKey(end: end) {
                return "tok-property"
            }
            let key = rules.caseInsensitiveKeywords ? word.lowercased() : word
            if rules.keywords.contains(key) {
                return "tok-keyword"
            }
            if rules.literals.contains(key) {
                return "tok-literal"
            }
            if rules.capitalizedTypes, let first = word.unicodeScalars.first, first.properties.isUppercase {
                return "tok-type"
            }
            if rules.types.contains(key) {
                return "tok-type"
            }
            return nil
        }

        /// YAML and TOML keys: an identifier at the start of a line (after
        /// indentation or a list dash) followed by `:` or `=`.
        private func isLineKey(end: Int) -> Bool {
            var cursor = lineStart
            while cursor < index, scalars[cursor] == " " || scalars[cursor] == "\t" || scalars[cursor] == "-" {
                cursor += 1
            }
            guard cursor == index else {
                return false
            }
            var after = end
            while after < scalars.count, scalars[after] == " " || scalars[after] == "-" || scalars[after] == "_" || scalars[after] == "." || scalars[after].isIdentifierPart {
                if scalars[after] == " " {
                    break
                }
                after += 1
            }
            return isFollowedByColon(after)
        }

        private func isFollowedByColon(_ end: Int) -> Bool {
            var cursor = end
            while cursor < scalars.count, scalars[cursor] == " " || scalars[cursor] == "\t" {
                cursor += 1
            }
            guard cursor < scalars.count else {
                return false
            }
            return scalars[cursor] == ":" || (rules.keyAssignment && scalars[cursor] == "=")
        }

        private func matchComment() -> Int? {
            for marker in rules.lineComments where matches(marker, at: index) {
                if marker == "#", rules.hashCommentNeedsBoundary, index > lineStart {
                    let previous = scalars[index - 1]
                    guard previous == " " || previous == "\t" else {
                        continue
                    }
                }
                var end = index
                while end < scalars.count, scalars[end] != "\n" {
                    end += 1
                }
                return end
            }
            for (open, close) in rules.blockComments where matches(open, at: index) {
                var end = index + open.unicodeScalars.count
                while end < scalars.count, !matches(close, at: end) {
                    end += 1
                }
                return min(scalars.count, end + close.unicodeScalars.count)
            }
            return nil
        }

        private func matchString() -> Int? {
            for delimiter in rules.multilineStrings where matches(delimiter, at: index) {
                let length = delimiter.unicodeScalars.count
                var end = index + length
                while end < scalars.count, !matches(delimiter, at: end) {
                    end += scalars[end] == "\\" ? 2 : 1
                }
                return min(scalars.count, end + length)
            }
            let scalar = scalars[index]
            guard rules.stringDelimiters.contains(scalar) else {
                return nil
            }
            // A quote inside a word (it's, don't) is not a string in prose-like languages.
            if scalar == "'", rules.apostropheNeedsBoundary, previousIsIdentifier() {
                return nil
            }
            var end = index + 1
            while end < scalars.count {
                let current = scalars[end]
                if current == "\\", rules.backslashEscapes {
                    end += 2
                    continue
                }
                if current == scalar {
                    return end + 1
                }
                if current == "\n", scalar != "`" {
                    return end
                }
                end += 1
            }
            return scalars.count
        }

        /// Shell variables: `$name`, `${...}`, `$1`, `$@`.
        private func matchVariable() -> Int? {
            let next = index + 1
            guard next < scalars.count else {
                return nil
            }
            if scalars[next] == "{" {
                var end = next
                while end < scalars.count, scalars[end] != "}", scalars[end] != "\n" {
                    end += 1
                }
                return min(scalars.count, end + 1)
            }
            if scalars[next].isIdentifierStart {
                return identifierEnd(from: next)
            }
            if scalars[next].isDigit || "@#?*!$-".unicodeScalars.contains(scalars[next]) {
                return next + 1
            }
            return nil
        }

        private func numberEnd(from start: Int) -> Int {
            var end = start
            while end < scalars.count {
                let current = scalars[end]
                if current.isIdentifierPart {
                    end += 1
                } else if current == ".", end + 1 < scalars.count, scalars[end + 1].isDigit {
                    end += 1
                } else {
                    break
                }
            }
            return end
        }

        private func identifierEnd(from start: Int) -> Int {
            var end = start + 1
            while end < scalars.count {
                let current = scalars[end]
                if current.isIdentifierPart || (rules.allowsDollarInIdentifiers && current == "$") || (rules.allowsDashInIdentifiers && current == "-" && end + 1 < scalars.count && scalars[end + 1].isIdentifierPart) {
                    end += 1
                } else {
                    break
                }
            }
            return end
        }

        private func previousIsIdentifier() -> Bool {
            guard index > 0 else {
                return false
            }
            return scalars[index - 1].isIdentifierPart
        }

        private func matches(_ marker: String, at position: Int) -> Bool {
            var cursor = position
            for markerScalar in marker.unicodeScalars {
                guard cursor < scalars.count, scalars[cursor] == markerScalar else {
                    return false
                }
                cursor += 1
            }
            return true
        }

        private mutating func emit(from start: Int, to end: Int, as tokenClass: String?) {
            let end = min(end, scalars.count)
            guard let tokenClass else {
                for position in start..<end {
                    append(scalars[position])
                }
                index = end
                return
            }
            output += "<span class=\"\(tokenClass)\">"
            for position in start..<end {
                if scalars[position] == "\n" {
                    // Close and reopen around line breaks so each line stays balanced.
                    output += "</span>\n<span class=\"\(tokenClass)\">"
                    lineStart = position + 1
                } else {
                    append(scalars[position])
                }
            }
            output += "</span>"
            index = end
        }

        private mutating func append(_ scalar: Unicode.Scalar) {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            default: output.unicodeScalars.append(scalar)
            }
        }
    }

    // MARK: - Line and markup languages

    private static func highlightDiff(_ code: String) -> String {
        code.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let escaped = escape(String(line))
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") || line.hasPrefix("diff ") || line.hasPrefix("index ") {
                return "<span class=\"tok-meta\">\(escaped)</span>"
            }
            if line.hasPrefix("+") {
                return "<span class=\"tok-inserted\">\(escaped)</span>"
            }
            if line.hasPrefix("-") {
                return "<span class=\"tok-deleted\">\(escaped)</span>"
            }
            return escaped
        }.joined(separator: "\n")
    }

    /// HTML and XML: comments, tag names, attribute names and values.
    private static func highlightMarkup(_ code: String) -> String {
        let scalars = Array(code.unicodeScalars)
        var output = ""
        var index = 0

        func text(_ range: Range<Int>) -> String {
            escape(String(String.UnicodeScalarView(scalars[range])))
        }

        func span(_ tokenClass: String, _ range: Range<Int>) -> String {
            "<span class=\"\(tokenClass)\">\(text(range))</span>"
        }

        while index < scalars.count {
            if scalars[index] == "<", index + 3 < scalars.count,
               scalars[index + 1] == "!", scalars[index + 2] == "-", scalars[index + 3] == "-" {
                var end = index + 4
                while end + 2 < scalars.count, !(scalars[end] == "-" && scalars[end + 1] == "-" && scalars[end + 2] == ">") {
                    end += 1
                }
                end = min(scalars.count, end + 3)
                output += span("tok-comment", index..<end)
                index = end
                continue
            }

            guard scalars[index] == "<", index + 1 < scalars.count,
                  scalars[index + 1] == "/" || scalars[index + 1] == "?" || scalars[index + 1] == "!" || scalars[index + 1].isIdentifierStart else {
                output += text(index..<(index + 1))
                index += 1
                continue
            }

            var cursor = index + 1
            if scalars[cursor] == "/" || scalars[cursor] == "?" || scalars[cursor] == "!" {
                cursor += 1
            }
            output += text(index..<cursor)
            let nameStart = cursor
            while cursor < scalars.count, scalars[cursor].isIdentifierPart || scalars[cursor] == "-" || scalars[cursor] == ":" || scalars[cursor] == "." {
                cursor += 1
            }
            output += span("tok-keyword", nameStart..<cursor)

            while cursor < scalars.count, scalars[cursor] != ">" {
                let current = scalars[cursor]
                if current == "\"" || current == "'" {
                    var end = cursor + 1
                    while end < scalars.count, scalars[end] != current {
                        end += 1
                    }
                    end = min(scalars.count, end + 1)
                    output += span("tok-string", cursor..<end)
                    cursor = end
                } else if current.isIdentifierStart {
                    var end = cursor + 1
                    while end < scalars.count, scalars[end].isIdentifierPart || scalars[end] == "-" || scalars[end] == ":" {
                        end += 1
                    }
                    output += span("tok-property", cursor..<end)
                    cursor = end
                } else {
                    output += text(cursor..<(cursor + 1))
                    cursor += 1
                }
            }
            if cursor < scalars.count {
                output += "&gt;"
                cursor += 1
            }
            index = cursor
        }
        return output
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// cmark escapes only these four characters inside code.
    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else {
            return text
        }
        return text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Language rules

private struct LanguageRules {
    var keywords: Set<String> = []
    var literals: Set<String> = ["true", "false", "null"]
    var types: Set<String> = []
    var lineComments: [String] = []
    var blockComments: [(String, String)] = []
    var stringDelimiters: Set<Unicode.Scalar> = ["\"", "'"]
    var multilineStrings: [String] = []
    var backslashEscapes = true
    var apostropheNeedsBoundary = false
    var hashCommentNeedsBoundary = false
    var caseInsensitiveKeywords = false
    var capitalizedTypes = false
    var keysBeforeColon = false
    var keyAssignment = false
    var metaPrefix: Set<Unicode.Scalar> = []
    var variablePrefix: Set<Unicode.Scalar> = []
    var allowsDollarInIdentifiers = false
    var allowsDashInIdentifiers = false

    static func rules(for language: String) -> LanguageRules? {
        switch language {
        case "swift":
            return .swift
        case "javascript", "js", "jsx", "mjs", "cjs", "typescript", "ts", "tsx":
            return .javascript
        case "python", "py", "python3":
            return .python
        case "shell", "bash", "zsh", "sh", "console", "shell-session", "fish":
            return .shell
        case "sql", "postgresql", "postgres", "mysql", "sqlite":
            return .sql
        case "json", "jsonc", "json5", "geojson":
            return .json
        case "yaml", "yml":
            return .yaml
        case "toml", "ini", "cfg", "conf", "properties":
            return .toml
        case "rust", "rs":
            return .rust
        case "go", "golang":
            return .go
        case "kotlin", "kt", "kts", "java", "scala", "groovy", "gradle", "dart":
            return .jvm
        case "c", "h", "cpp", "c++", "cc", "hpp", "cxx", "objc", "objective-c", "objectivec", "m", "mm", "cs", "csharp", "c#":
            return .cFamily
        case "ruby", "rb":
            return .ruby
        case "php":
            return .php
        case "css", "scss", "less", "sass":
            return .css
        case "dockerfile", "docker", "makefile", "make":
            return .dockerfile
        default:
            return nil
        }
    }

    static let swift = LanguageRules(
        keywords: [
            "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class",
            "continue", "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
            "fileprivate", "final", "for", "func", "get", "guard", "if", "import", "in", "indirect", "init",
            "inout", "internal", "is", "isolated", "lazy", "let", "macro", "mutating", "nonisolated", "open",
            "operator", "override", "package", "private", "protocol", "public", "repeat", "required",
            "rethrows", "return", "self", "Self", "set", "some", "static", "struct", "subscript", "super",
            "switch", "throw", "throws", "try", "typealias", "var", "weak", "where", "while", "willSet",
            "didSet", "consuming", "borrowing", "sending"
        ],
        literals: ["true", "false", "nil"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\""],
        multilineStrings: ["\"\"\""],
        capitalizedTypes: true,
        metaPrefix: ["@", "#"]
    )

    static let javascript = LanguageRules(
        keywords: [
            "abstract", "as", "async", "await", "break", "case", "catch", "class", "const", "constructor",
            "continue", "debugger", "declare", "default", "delete", "do", "else", "enum", "export", "extends",
            "finally", "for", "from", "function", "get", "if", "implements", "import", "in", "instanceof",
            "interface", "keyof", "let", "namespace", "new", "of", "private", "protected", "public",
            "readonly", "return", "satisfies", "set", "static", "super", "switch", "this", "throw", "try",
            "type", "typeof", "var", "void", "while", "with", "yield"
        ],
        literals: ["true", "false", "null", "undefined", "NaN", "Infinity"],
        types: ["string", "number", "boolean", "any", "unknown", "never", "object", "symbol", "bigint"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\"", "'", "`"],
        capitalizedTypes: true,
        metaPrefix: ["@"],
        allowsDollarInIdentifiers: true
    )

    static let python = LanguageRules(
        keywords: [
            "and", "as", "assert", "async", "await", "break", "case", "class", "continue", "def", "del",
            "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in", "is",
            "lambda", "match", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with",
            "yield", "self"
        ],
        literals: ["True", "False", "None"],
        types: ["int", "float", "str", "bool", "bytes", "list", "dict", "set", "tuple", "object"],
        lineComments: ["#"],
        multilineStrings: ["\"\"\"", "'''"],
        capitalizedTypes: true,
        metaPrefix: ["@"]
    )

    static let shell = LanguageRules(
        keywords: [
            "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac",
            "function", "in", "select", "return", "exit", "export", "local", "readonly", "set", "unset",
            "source", "alias", "echo", "cd", "eval", "exec", "shift", "trap"
        ],
        literals: ["true", "false"],
        lineComments: ["#"],
        apostropheNeedsBoundary: true,
        hashCommentNeedsBoundary: true,
        variablePrefix: ["$"],
        allowsDashInIdentifiers: true
    )

    static let sql = LanguageRules(
        keywords: [
            "add", "all", "alter", "and", "as", "asc", "begin", "between", "by", "case", "check", "column",
            "commit", "constraint", "create", "cross", "database", "default", "delete", "desc", "distinct",
            "drop", "else", "end", "exists", "foreign", "from", "full", "group", "having", "if", "in",
            "index", "inner", "insert", "into", "is", "join", "key", "left", "like", "limit", "not", "offset",
            "on", "or", "order", "outer", "primary", "references", "returning", "right", "rollback", "select",
            "set", "table", "then", "transaction", "union", "unique", "update", "using", "values", "view",
            "when", "where", "with", "count", "sum", "avg", "min", "max", "coalesce"
        ],
        literals: ["true", "false", "null"],
        types: ["int", "integer", "bigint", "smallint", "text", "varchar", "char", "boolean", "date", "timestamp", "numeric", "decimal", "real", "serial", "uuid", "json", "jsonb"],
        lineComments: ["--"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["'", "\""],
        backslashEscapes: false,
        caseInsensitiveKeywords: true
    )

    static let json = LanguageRules(
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\""],
        keysBeforeColon: true
    )

    static let yaml = LanguageRules(
        literals: ["true", "false", "null", "yes", "no", "on", "off", "True", "False", "Null", "~"],
        lineComments: ["#"],
        apostropheNeedsBoundary: true,
        hashCommentNeedsBoundary: true,
        keysBeforeColon: true,
        metaPrefix: ["&", "*", "!"],
        allowsDashInIdentifiers: true
    )

    static let toml = LanguageRules(
        literals: ["true", "false"],
        lineComments: ["#", ";"],
        multilineStrings: ["\"\"\"", "'''"],
        keysBeforeColon: true,
        keyAssignment: true,
        allowsDashInIdentifiers: true
    )

    static let rust = LanguageRules(
        keywords: [
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
            "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref",
            "return", "self", "Self", "static", "struct", "super", "trait", "type", "unsafe", "use", "where",
            "while"
        ],
        literals: ["true", "false", "None", "Some", "Ok", "Err"],
        types: ["i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32", "u64", "u128", "usize", "f32", "f64", "bool", "char", "str"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\""],
        capitalizedTypes: true,
        metaPrefix: ["#"]
    )

    static let go = LanguageRules(
        keywords: [
            "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for",
            "func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select",
            "struct", "switch", "type", "var"
        ],
        literals: ["true", "false", "nil", "iota"],
        types: ["bool", "byte", "error", "float32", "float64", "int", "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr", "any"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\"", "'", "`"]
    )

    static let jvm = LanguageRules(
        keywords: [
            "abstract", "as", "break", "case", "catch", "class", "companion", "const", "continue", "data",
            "def", "default", "do", "else", "enum", "extends", "final", "finally", "for", "fun", "if",
            "implements", "import", "in", "instanceof", "interface", "internal", "is", "lateinit", "new",
            "object", "open", "override", "package", "private", "protected", "public", "return", "sealed",
            "static", "super", "suspend", "switch", "this", "throw", "throws", "try", "val", "var", "void",
            "when", "while", "late", "required", "extension", "mixin", "with", "async", "await"
        ],
        literals: ["true", "false", "null"],
        types: ["int", "long", "short", "byte", "float", "double", "boolean", "char", "String"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        stringDelimiters: ["\"", "'"],
        multilineStrings: ["\"\"\""],
        capitalizedTypes: true,
        metaPrefix: ["@"]
    )

    static let cFamily = LanguageRules(
        keywords: [
            "auto", "break", "case", "catch", "class", "const", "constexpr", "continue", "default", "delete",
            "do", "else", "enum", "explicit", "extern", "for", "friend", "goto", "if", "inline", "namespace",
            "new", "noexcept", "operator", "override", "private", "protected", "public", "return", "sizeof",
            "static", "struct", "switch", "template", "this", "throw", "try", "typedef", "typename", "union",
            "using", "virtual", "volatile", "while", "async", "await", "base", "foreach", "get", "in", "is",
            "out", "readonly", "ref", "sealed", "set", "var", "self", "super", "nonatomic", "strong",
            "weak", "interface", "implementation", "end", "property", "import", "include", "define"
        ],
        literals: ["true", "false", "null", "nullptr", "NULL", "nil", "YES", "NO"],
        types: ["void", "int", "long", "short", "char", "float", "double", "bool", "unsigned", "signed", "size_t", "string", "object", "decimal", "id"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        capitalizedTypes: true,
        metaPrefix: ["#", "@"]
    )

    static let ruby = LanguageRules(
        keywords: [
            "alias", "and", "begin", "break", "case", "class", "def", "defined?", "do", "else", "elsif",
            "end", "ensure", "for", "if", "in", "module", "next", "not", "or", "redo", "rescue", "retry",
            "return", "self", "super", "then", "undef", "unless", "until", "when", "while", "yield",
            "require", "attr_reader", "attr_accessor", "puts"
        ],
        literals: ["true", "false", "nil"],
        lineComments: ["#"],
        capitalizedTypes: true,
        metaPrefix: [":", "@"]
    )

    static let php = LanguageRules(
        keywords: [
            "abstract", "array", "as", "break", "case", "catch", "class", "const", "continue", "declare",
            "default", "do", "echo", "else", "elseif", "enum", "extends", "final", "finally", "fn", "for",
            "foreach", "function", "global", "if", "implements", "include", "interface", "match", "namespace",
            "new", "private", "protected", "public", "readonly", "require", "return", "static", "switch",
            "throw", "trait", "try", "use", "while", "yield"
        ],
        literals: ["true", "false", "null", "TRUE", "FALSE", "NULL"],
        lineComments: ["//", "#"],
        blockComments: [("/*", "*/")],
        capitalizedTypes: true,
        variablePrefix: ["$"]
    )

    static let css = LanguageRules(
        literals: ["important", "inherit", "initial", "unset", "none", "auto"],
        lineComments: ["//"],
        blockComments: [("/*", "*/")],
        keysBeforeColon: true,
        metaPrefix: ["@", "#", "$", "-"],
        allowsDashInIdentifiers: true
    )

    static let dockerfile = LanguageRules(
        keywords: [
            "FROM", "RUN", "CMD", "LABEL", "EXPOSE", "ENV", "ADD", "COPY", "ENTRYPOINT", "VOLUME", "USER",
            "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "AS", "ifeq", "ifneq",
            "else", "endif", "include", "define", "endef", "export"
        ],
        literals: [],
        lineComments: ["#"],
        apostropheNeedsBoundary: true,
        hashCommentNeedsBoundary: true,
        variablePrefix: ["$"],
        allowsDashInIdentifiers: true
    )
}

private extension Unicode.Scalar {
    var isDigit: Bool {
        ("0"..."9").contains(self)
    }

    var isIdentifierStart: Bool {
        self == "_" || properties.isAlphabetic
    }

    var isIdentifierPart: Bool {
        isIdentifierStart || isDigit
    }
}
