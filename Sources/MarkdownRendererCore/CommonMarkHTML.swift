import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Converts Markdown to HTML with cmark-gfm, the parser and renderer behind
/// GitHub's own Markdown: text is escaped, tight lists stay tight, task list
/// items carry their checkbox and table cells keep their column alignment.
enum CommonMarkHTML {
    private static let extensionNames = ["table", "strikethrough", "tasklist", "autolink"]

    /// Raw HTML is passed through (`HTMLSanitizer` cleans it afterwards),
    /// footnotes are enabled and cell alignment is written as inline style so
    /// the stylesheet cannot override it.
    private static let options = CMARK_OPT_UNSAFE
        | CMARK_OPT_FOOTNOTES
        | CMARK_OPT_TABLE_PREFER_STYLE_ATTRIBUTES
        | CMARK_OPT_VALIDATE_UTF8

    static func render(_ markdown: String) -> String {
        cmark_gfm_core_extensions_ensure_registered()

        guard let parser = cmark_parser_new(options) else {
            return ""
        }
        defer { cmark_parser_free(parser) }

        for name in extensionNames {
            if let syntaxExtension = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, syntaxExtension)
            }
        }

        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        guard let document = cmark_parser_finish(parser) else {
            return ""
        }
        defer { cmark_node_free(document) }

        guard let html = cmark_render_html(document, options, cmark_parser_get_syntax_extensions(parser)) else {
            return ""
        }
        defer { free(html) }
        return String(cString: html)
    }
}
