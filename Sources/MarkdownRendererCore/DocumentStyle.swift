import Foundation

/// The stylesheet of rendered documents: colour palettes per theme and the
/// typographic rules shared by the app, Quick Look and HTML export.
enum DocumentStyle {
    struct Palette {
        let background: String
        let text: String
        let muted: String
        let codeBackground: String
        let border: String
        let link: String
        let comment: String
        let string: String
        let number: String
        let keyword: String
        let literal: String
        let type: String
        let property: String
        let meta: String

        var cssVariables: String {
            [
                "--bg:\(background)", "--text:\(text)", "--muted:\(muted)", "--code-bg:\(codeBackground)",
                "--border:\(border)", "--link:\(link)", "--tok-comment:\(comment)", "--tok-string:\(string)",
                "--tok-number:\(number)", "--tok-keyword:\(keyword)", "--tok-literal:\(literal)",
                "--tok-type:\(type)", "--tok-property:\(property)", "--tok-meta:\(meta)"
            ].joined(separator: ";") + ";"
        }
    }

    /// Alert and diff colours follow light or dark, not the theme.
    private static let lightAccents = "--alert-note:#0969da;--alert-tip:#1a7f37;--alert-important:#8250df;--alert-warning:#9a6700;--alert-caution:#cf222e;"
    private static let darkAccents = "--alert-note:#4493f8;--alert-tip:#3fb950;--alert-important:#ab7df8;--alert-warning:#d29922;--alert-caution:#f85149;"

    static func palettes(for theme: MarkdownTheme) -> (light: Palette, dark: Palette) {
        switch theme {
        case .system:
            // Apple's text colours with Xcode's default syntax colours.
            return (
                Palette(
                    background: "#ffffff", text: "#1d1d1f", muted: "#6e6e73", codeBackground: "#f5f5f7",
                    border: "#d2d2d7", link: "#0066cc", comment: "#5d6c79", string: "#c41a16",
                    number: "#1c00cf", keyword: "#9b2393", literal: "#9b2393", type: "#6c36a9",
                    property: "#326d74", meta: "#643820"
                ),
                Palette(
                    background: "#1e1e1e", text: "#f5f5f7", muted: "#a1a1a6", codeBackground: "#2a2a2c",
                    border: "#424245", link: "#2997ff", comment: "#7f8c98", string: "#fc6a5d",
                    number: "#d0bf69", keyword: "#fc5fa3", literal: "#fc5fa3", type: "#d0a8ff",
                    property: "#67b7a4", meta: "#fd8f3f"
                )
            )
        case .github:
            return (
                Palette(
                    background: "#ffffff", text: "#1f2328", muted: "#59636e", codeBackground: "#f6f8fa",
                    border: "#d1d9e0", link: "#0969da", comment: "#59636e", string: "#0a3069",
                    number: "#0550ae", keyword: "#cf222e", literal: "#0550ae", type: "#8250df",
                    property: "#116329", meta: "#953800"
                ),
                Palette(
                    background: "#0d1117", text: "#f0f6fc", muted: "#9198a1", codeBackground: "#151b23",
                    border: "#3d444d", link: "#4493f8", comment: "#9198a1", string: "#a5d6ff",
                    number: "#79c0ff", keyword: "#ff7b72", literal: "#79c0ff", type: "#d2a8ff",
                    property: "#7ee787", meta: "#ffa657"
                )
            )
        case .solarized:
            return (
                Palette(
                    background: "#fdf6e3", text: "#586e75", muted: "#839496", codeBackground: "#eee8d5",
                    border: "#d9d2c2", link: "#268bd2", comment: "#93a1a1", string: "#2aa198",
                    number: "#d33682", keyword: "#859900", literal: "#6c71c4", type: "#b58900",
                    property: "#268bd2", meta: "#cb4b16"
                ),
                Palette(
                    background: "#002b36", text: "#93a1a1", muted: "#839496", codeBackground: "#073642",
                    border: "#22505b", link: "#268bd2", comment: "#586e75", string: "#2aa198",
                    number: "#d33682", keyword: "#859900", literal: "#6c71c4", type: "#b58900",
                    property: "#268bd2", meta: "#cb4b16"
                )
            )
        case .dracula:
            return (
                // Alucard, Dracula's official light variant.
                Palette(
                    background: "#fffbeb", text: "#1f1f1f", muted: "#6c664b", codeBackground: "#f5efd9",
                    border: "#dcd5bd", link: "#644ac9", comment: "#6c664b", string: "#846e15",
                    number: "#644ac9", keyword: "#a3144d", literal: "#644ac9", type: "#036a96",
                    property: "#14710a", meta: "#a34d14"
                ),
                Palette(
                    background: "#282a36", text: "#f8f8f2", muted: "#a4a8c4", codeBackground: "#21222c",
                    border: "#44475a", link: "#8be9fd", comment: "#6272a4", string: "#f1fa8c",
                    number: "#bd93f9", keyword: "#ff79c6", literal: "#bd93f9", type: "#8be9fd",
                    property: "#50fa7b", meta: "#ffb86c"
                )
            )
        }
    }

    static func css(options: MarkdownRenderOptions, includesMermaid: Bool) -> String {
        let palettes = palettes(for: options.theme)
        let light = palettes.light.cssVariables + lightAccents
        let dark = palettes.dark.cssVariables + darkAccents
        let bodySize = max(12, options.bodyFontSize)
        let codeSize = max(11, options.codeFontSize)
        let codeScale = String(format: "%.3f", Double(codeSize) / Double(bodySize))

        let colorScheme: String
        switch options.appearance {
        case .light: colorScheme = "light"
        case .dark: colorScheme = "dark"
        case .system: colorScheme = "light dark"
        }

        return """
        :root {
            color-scheme: \(colorScheme);
            --body-font-size: \(bodySize)px;
            --code-font-size: \(codeSize)px;
            --code-scale: \(codeScale);
            \(light)
        }
        @media (prefers-color-scheme: dark) {
            :root { \(dark) }
        }
        :root.theme-light { \(light) }
        :root.theme-dark { \(dark) }
        :root {
            --border-muted: color-mix(in srgb, var(--border) 55%, var(--bg));
            --row-alt: color-mix(in srgb, var(--code-bg) 55%, var(--bg));
            --inline-code-bg: color-mix(in srgb, var(--muted) 14%, transparent);
            --font-body: -apple-system, BlinkMacSystemFont, "Segoe UI", "Noto Sans", Helvetica, Arial, sans-serif, "Apple Color Emoji", "Segoe UI Emoji";
            --font-mono: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace;
        }
        html {
            background: var(--bg);
            color: var(--text);
            font-family: var(--font-body);
            font-size: var(--body-font-size);
            line-height: 1.6;
            -webkit-text-size-adjust: 100%;
            text-size-adjust: 100%;
        }
        body {
            max-width: 48rem;
            margin: 0 auto;
            padding: 2rem 2.25rem 4rem;
            overflow-wrap: break-word;
        }
        body > :first-child { margin-top: 0 !important; }
        body > :last-child { margin-bottom: 0 !important; }
        ::selection { background: color-mix(in srgb, var(--link) 28%, transparent); }

        p, blockquote, ul, ol, dl, table, pre, details, .markdown-alert {
            margin-top: 0;
            margin-bottom: 1rem;
        }

        h1, h2, h3, h4, h5, h6 {
            margin: 1.6em 0 0.6em;
            font-weight: 600;
            line-height: 1.25;
            scroll-margin-top: 1rem;
        }
        h1 { font-size: 2em; letter-spacing: -0.01em; }
        h2 { font-size: 1.5em; }
        h1, h2 {
            padding-bottom: 0.3em;
            border-bottom: 1px solid var(--border-muted);
        }
        h3 { font-size: 1.25em; }
        h4 { font-size: 1em; }
        h5 { font-size: 0.875em; }
        h6 { font-size: 0.85em; color: var(--muted); }

        a { color: var(--link); text-decoration: none; }
        a:hover { text-decoration: underline; text-underline-offset: 0.2em; }
        strong, b { font-weight: 600; }
        del { color: var(--muted); }
        mark {
            background: color-mix(in srgb, #f5c518 38%, transparent);
            color: inherit;
            padding: 0 0.15em;
            border-radius: 3px;
        }
        sup, sub { line-height: 0; }
        abbr[title] { text-decoration: underline dotted; cursor: help; }

        hr {
            height: 0.25em;
            margin: 1.75rem 0;
            padding: 0;
            border: 0;
            background: var(--border-muted);
            border-radius: 1px;
        }

        ul, ol { padding-left: 2em; }
        ul ul, ul ol, ol ol, ol ul { margin-top: 0; margin-bottom: 0; }
        ol ol, ul ol { list-style-type: lower-roman; }
        ul ul ol, ul ol ol, ol ul ol, ol ol ol { list-style-type: lower-alpha; }
        li + li { margin-top: 0.25em; }
        li > p { margin-top: 1rem; }
        li > p:first-child { margin-top: 0; }
        li::marker { color: var(--muted); }
        dt { font-weight: 600; margin-top: 1rem; }
        dd { margin: 0 0 1rem; padding-left: 1rem; }

        li:has(> input[type="checkbox"]:first-child),
        li:has(> p:first-child > input[type="checkbox"]:first-child) {
            list-style-type: none;
        }
        li:has(> input[type="checkbox"]:first-child)::marker { content: ""; }
        input[type="checkbox"] {
            -webkit-appearance: none;
            appearance: none;
            width: 1em;
            height: 1em;
            margin: 0 0.45em 0.2em -1.45em;
            vertical-align: middle;
            border: 1.5px solid color-mix(in srgb, var(--muted) 75%, transparent);
            border-radius: 0.3em;
            background: var(--bg);
        }
        input[type="checkbox"]:checked {
            border-color: var(--link);
            background: var(--link) url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M3.5 8.5l3 3 6-7' fill='none' stroke='white' stroke-width='2.2' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E") center / 85% no-repeat;
        }

        code, kbd, samp, pre { font-family: var(--font-mono); }
        code {
            font-size: calc(var(--code-scale) * 1em);
            padding: 0.15em 0.4em;
            border-radius: 6px;
            background: var(--inline-code-bg);
            white-space: break-spaces;
        }
        pre {
            padding: 1rem 1.15rem;
            overflow: auto;
            font-size: var(--code-font-size);
            line-height: 1.5;
            background: var(--code-bg);
            border: 1px solid var(--border-muted);
            border-radius: 8px;
            tab-size: 4;
        }
        pre code {
            font-size: inherit;
            padding: 0;
            border-radius: 0;
            background: transparent;
            white-space: pre;
            word-break: normal;
            overflow-wrap: normal;
        }
        kbd {
            display: inline-block;
            padding: 0.2em 0.45em;
            font-size: 0.75em;
            line-height: 1;
            vertical-align: middle;
            color: var(--text);
            background: var(--code-bg);
            border: 1px solid var(--border);
            border-radius: 6px;
            box-shadow: inset 0 -1px 0 var(--border);
        }
        .tok-comment { color: var(--tok-comment); font-style: italic; }
        .tok-string { color: var(--tok-string); }
        .tok-number { color: var(--tok-number); }
        .tok-keyword { color: var(--tok-keyword); font-weight: 600; }
        .tok-literal { color: var(--tok-literal); font-weight: 600; }
        .tok-type { color: var(--tok-type); }
        .tok-property { color: var(--tok-property); }
        .tok-meta { color: var(--tok-meta); }
        .tok-inserted {
            color: var(--alert-tip);
            background: color-mix(in srgb, var(--alert-tip) 12%, transparent);
        }
        .tok-deleted {
            color: var(--alert-caution);
            background: color-mix(in srgb, var(--alert-caution) 12%, transparent);
        }

        blockquote {
            margin-left: 0;
            margin-right: 0;
            padding: 0 1em;
            color: var(--muted);
            border-left: 0.25em solid var(--border);
        }
        blockquote > :first-child, .markdown-alert > :first-child, details > :first-child { margin-top: 0; }
        blockquote > :last-child, .markdown-alert > :last-child, details > :last-child,
        li > :last-child, td > :last-child, th > :last-child { margin-bottom: 0; }

        table {
            display: block;
            width: max-content;
            max-width: 100%;
            overflow: auto;
            border-spacing: 0;
            border-collapse: collapse;
            font-variant-numeric: tabular-nums;
        }
        th, td {
            padding: 0.4em 0.85em;
            border: 1px solid var(--border);
        }
        th {
            font-weight: 600;
            text-align: start;
            background: var(--row-alt);
        }
        tbody tr:nth-child(2n) { background: var(--row-alt); }
        td code, th code, .mdv-nowrap { white-space: nowrap; }

        img, video, svg { max-width: 100%; }
        img { height: auto; border-style: none; vertical-align: middle; }
        p > img:only-child { display: block; margin: 0 auto; border-radius: 6px; }
        a > img { vertical-align: middle; }
        figure { margin: 0 0 1rem; }
        figcaption { color: var(--muted); font-size: 0.875em; text-align: center; }

        details {
            padding: 0.6em 1em;
            border: 1px solid var(--border-muted);
            border-radius: 8px;
        }
        summary {
            cursor: pointer;
            font-weight: 600;
            margin: -0.6em -1em;
            padding: 0.6em 1em;
        }
        details[open] > summary {
            margin-bottom: 0.6em;
            border-bottom: 1px solid var(--border-muted);
        }

        .markdown-alert {
            padding: 0.6em 1em;
            border-left: 0.25em solid var(--alert-color);
            border-radius: 0 6px 6px 0;
            background: color-mix(in srgb, var(--alert-color) 7%, transparent);
        }
        .markdown-alert-title {
            display: flex;
            align-items: center;
            gap: 0.5em;
            margin-bottom: 0.35em;
            font-weight: 600;
            line-height: 1.25;
            color: var(--alert-color);
        }
        .markdown-alert-title svg { width: 1.05em; height: 1.05em; flex: none; }
        .markdown-alert-note { --alert-color: var(--alert-note); }
        .markdown-alert-tip { --alert-color: var(--alert-tip); }
        .markdown-alert-important { --alert-color: var(--alert-important); }
        .markdown-alert-warning { --alert-color: var(--alert-warning); }
        .markdown-alert-caution { --alert-color: var(--alert-caution); }

        .footnotes {
            margin-top: 2.5rem;
            padding-top: 1rem;
            font-size: 0.875em;
            color: var(--muted);
            border-top: 1px solid var(--border-muted);
        }
        .footnotes ol { padding-left: 1.5em; }
        .footnotes li:target { color: var(--text); }
        [data-footnote-ref]::before { content: "["; }
        [data-footnote-ref]::after { content: "]"; }
        \(includesMermaid ? mermaidCSS : "")
        \(lineViewCSS(for: options.viewMode))
        @media print {
            body { max-width: none; padding: 0; }
            pre, table, img, .markdown-alert { break-inside: avoid; }
        }
        """
    }

    /// The Markup and Source views: one element per line of the file.
    private static func lineViewCSS(for mode: MarkdownViewMode) -> String {
        switch mode {
        case .rendered: return ""
        case .markup: return lineCSS + markupCSS
        case .source: return lineCSS + sourceCSS
        }
    }

    private static let lineCSS = """
        body.mdv-lines > .l {
            margin: 0;
            padding: 0;
            border: 0;
            min-height: 1lh;
            white-space: pre-wrap;
            overflow-wrap: anywhere;
            tab-size: 4;
        }
        body.mdv-lines .m { color: var(--muted); font-weight: 400; font-style: normal; }
        body.mdv-lines .m.tk.done { color: var(--link); }
        body.mdv-lines .cd { font-family: var(--font-mono); }
        body.mdv-lines .cd .m { color: inherit; opacity: 0.6; }
        body.mdv-lines .a, body.mdv-lines .fn { color: var(--link); }
        body.mdv-lines .u { color: var(--muted); }
        body.mdv-lines .ht { color: var(--tok-meta); }
        body.mdv-lines strong { font-weight: 650; }
        body.mdv-lines .al { font-weight: 600; }
        body.mdv-lines .al-note { color: var(--alert-note); }
        body.mdv-lines .al-tip { color: var(--alert-tip); }
        body.mdv-lines .al-important { color: var(--alert-important); }
        body.mdv-lines .al-warning { color: var(--alert-warning); }
        body.mdv-lines .al-caution { color: var(--alert-caution); }
    """

    /// Reads like the rendered page: proportional text and heading sizes,
    /// code and tables in a fixed font, markers dimmed.
    private static let markupCSS = """
        body.mdv-markup > h1.l, body.mdv-markup > h2.l, body.mdv-markup > h3.l,
        body.mdv-markup > h4.l, body.mdv-markup > h5.l, body.mdv-markup > h6.l {
            font-weight: 600;
            line-height: 1.3;
            scroll-margin-top: 1rem;
        }
        body.mdv-markup > h1.l { font-size: 2em; letter-spacing: -0.01em; }
        body.mdv-markup > h2.l { font-size: 1.5em; }
        body.mdv-markup > h3.l { font-size: 1.25em; }
        body.mdv-markup > h4.l { font-size: 1em; }
        body.mdv-markup > h5.l { font-size: 0.875em; }
        body.mdv-markup > h6.l { font-size: 0.85em; color: var(--muted); }
        body.mdv-markup > .l.q { color: var(--muted); }
        body.mdv-markup .cd {
            font-size: calc(var(--code-scale) * 1em);
            padding: 0.1em 0.3em;
            border-radius: 5px;
            background: var(--inline-code-bg);
        }
        body.mdv-markup > .l.c, body.mdv-markup > .l.fm,
        body.mdv-markup > .l.t, body.mdv-markup > .l.x {
            font-family: var(--font-mono);
            font-size: var(--code-font-size);
            line-height: 1.5;
        }
        body.mdv-markup > .l.c, body.mdv-markup > .l.fm {
            padding: 0 1rem;
            background: var(--code-bg);
        }
        body.mdv-markup > .l.c.b0, body.mdv-markup > .l.fm.b0 {
            padding-top: 0.6rem;
            border-radius: 8px 8px 0 0;
        }
        body.mdv-markup > .l.c.b1, body.mdv-markup > .l.fm.b1 {
            padding-bottom: 0.6rem;
            border-radius: 0 0 8px 8px;
        }
        body.mdv-markup > .l.c.b0.b1, body.mdv-markup > .l.fm.b0.b1 { border-radius: 8px; }
        body.mdv-markup > .l.cf .inf { color: var(--muted); }
        body.mdv-markup > .l.t.th { font-weight: 600; }
        body.mdv-markup .img { display: block; margin: 0.35rem 0 0.6rem; line-height: 0; }
        body.mdv-markup .img img {
            display: inline-block;
            vertical-align: middle;
            max-width: 100%;
            max-height: 22rem;
            margin: 0 0.5rem 0.25rem 0;
            border-radius: 6px;
        }
    """

    /// The file as text: fixed font, line numbers, syntax colours.
    private static let sourceCSS = """
        body.mdv-source {
            max-width: none;
            padding: 1.25rem 1.5rem 3rem 0;
            font-family: var(--font-mono);
            font-size: var(--code-font-size);
            line-height: 1.55;
            counter-reset: mdv-line;
        }
        body.mdv-source > .l {
            position: relative;
            padding-left: 5em;
            font: inherit;
            color: inherit;
            scroll-margin-top: 1rem;
        }
        body.mdv-source > .l::before {
            counter-increment: mdv-line;
            content: counter(mdv-line);
            position: absolute;
            left: 0;
            width: 3.75em;
            text-align: right;
            color: var(--muted);
            opacity: 0.55;
            font-weight: 400;
            font-style: normal;
            font-variant-numeric: tabular-nums;
        }
        body.mdv-source > h1.l, body.mdv-source > h2.l, body.mdv-source > h3.l,
        body.mdv-source > h4.l, body.mdv-source > h5.l, body.mdv-source > h6.l {
            color: var(--tok-keyword);
            font-weight: 600;
        }
        body.mdv-source .cd { color: var(--tok-string); }
        body.mdv-source > .l.q { color: var(--tok-comment); }
        body.mdv-source > .l.cf .inf { color: var(--tok-type); }
        body.mdv-source > .l.t.th { font-weight: 600; }
    """

    private static let mermaidCSS = """
        pre.mdv-mermaid { white-space: pre-wrap; }
        pre.mdv-mermaid[data-processed] {
            padding: 0;
            border: 0;
            background: transparent;
            font-family: var(--font-body);
            text-align: center;
        }
        .mdv-mermaid svg {
            display: block;
            max-width: 100%;
            height: auto;
            margin: 0 auto;
        }
    """

    /// Reads the page's own colours so diagrams follow the theme and appearance.
    static func mermaidInitializer(moduleURL: String) -> String {
        """
        import mermaid from "\(moduleURL)";

        const root = document.documentElement;
        const prefersDark = window.matchMedia('(prefers-color-scheme: dark)').matches;
        const isDark = root.classList.contains('theme-dark')
            || (!root.classList.contains('theme-light') && prefersDark);
        const css = getComputedStyle(root);
        const color = (name) => css.getPropertyValue(name).trim();

        mermaid.initialize({
            startOnLoad: false,
            securityLevel: 'strict',
            theme: 'base',
            darkMode: isDark,
            fontFamily: getComputedStyle(document.body).fontFamily,
            themeVariables: {
                darkMode: isDark,
                background: color('--bg'),
                fontSize: '15px',
                primaryColor: color('--code-bg'),
                primaryTextColor: color('--text'),
                primaryBorderColor: color('--link'),
                secondaryColor: color('--bg'),
                tertiaryColor: color('--code-bg'),
                lineColor: color('--muted'),
                textColor: color('--text'),
                mainBkg: color('--code-bg'),
                nodeBorder: color('--link'),
                clusterBkg: color('--bg'),
                clusterBorder: color('--border'),
                edgeLabelBackground: color('--bg'),
                titleColor: color('--text'),
                actorBkg: color('--code-bg'),
                actorBorder: color('--link'),
                actorTextColor: color('--text'),
                actorLineColor: color('--muted'),
                signalColor: color('--text'),
                signalTextColor: color('--text'),
                labelBoxBkgColor: color('--code-bg'),
                labelBoxBorderColor: color('--border'),
                labelTextColor: color('--text'),
                loopTextColor: color('--text'),
                noteBkgColor: color('--bg'),
                noteBorderColor: color('--border'),
                noteTextColor: color('--text'),
                activationBkgColor: color('--code-bg'),
                activationBorderColor: color('--muted'),
                sequenceNumberColor: color('--bg')
            }
        });

        try {
            await mermaid.run({ querySelector: '.mdv-mermaid' });
        } catch (error) {
            console.error('MDViewer Mermaid render failed', error);
        }

        if (window.__mdvNotifyActiveHeading) {
            window.__mdvNotifyActiveHeading();
        }
        """
    }
}

public extension MarkdownTheme {
    /// The page background colour (`#rrggbb`), for painting around the page.
    func pageBackgroundHex(dark: Bool) -> String {
        let palettes = DocumentStyle.palettes(for: self)
        return dark ? palettes.dark.background : palettes.light.background
    }
}
