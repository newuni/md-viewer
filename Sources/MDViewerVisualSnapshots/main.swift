import AppKit
import Foundation
import MarkdownRendererCore
import WebKit

// Renders every Markdown fixture the way the app shows it and writes PNG
// snapshots plus an index.html gallery for side-by-side review.
//
//   swift run md-viewer-snapshots [--fixtures Fixtures/visual] [--out artifacts/visual]
//                                 [--width 1000] [--themes system,github]
//                                 [--appearances light,dark] [--only 03-code]
//
// Columns: "App" is what MDViewer displays (native text view, or the HTML
// fallback for Mermaid documents); "HTML" is the same document in WebKit with
// the renderer's CSS, as a reference of the intended styling.

struct SnapshotOptions {
    var fixturesDirectory = URL(filePath: "Fixtures/visual")
    var outputDirectory = URL(filePath: "artifacts/visual")
    var width: CGFloat = 1000
    var themes: [MarkdownTheme] = [.system]
    var appearances: [MarkdownAppearance] = [.light, .dark]
    var only: Set<String> = []

    static func parse(_ arguments: [String]) throws -> SnapshotOptions {
        var options = SnapshotOptions()
        var iterator = arguments.dropFirst().makeIterator()
        while let argument = iterator.next() {
            guard let value = iterator.next() else {
                throw SnapshotError.usage("Missing value for \(argument)")
            }
            switch argument {
            case "--fixtures": options.fixturesDirectory = URL(filePath: value)
            case "--out": options.outputDirectory = URL(filePath: value)
            case "--width":
                guard let width = Double(value) else { throw SnapshotError.usage("Invalid width \(value)") }
                options.width = CGFloat(width)
            case "--themes":
                options.themes = try value.split(separator: ",").map {
                    guard let theme = MarkdownTheme(rawValue: String($0)) else { throw SnapshotError.usage("Unknown theme \($0)") }
                    return theme
                }
            case "--appearances":
                options.appearances = try value.split(separator: ",").map {
                    guard let appearance = MarkdownAppearance(rawValue: String($0)), appearance != .system else {
                        throw SnapshotError.usage("Appearance must be light or dark, got \($0)")
                    }
                    return appearance
                }
            case "--only":
                options.only = Set(value.split(separator: ",").map(String.init))
            default:
                throw SnapshotError.usage("Unknown option \(argument)")
            }
        }
        return options
    }
}

enum SnapshotError: Error, CustomStringConvertible {
    case usage(String)
    case timeout(String)
    case snapshotFailed(String)

    var description: String {
        switch self {
        case let .usage(message): return "usage: \(message)"
        case let .timeout(step): return "timed out while \(step)"
        case let .snapshotFailed(reason): return "snapshot failed: \(reason)"
        }
    }
}

/// Runs the main run loop until `condition` holds; WebKit delivers its callbacks there.
@MainActor
func spinRunLoop(until condition: () -> Bool, timeout: TimeInterval, step: String) throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        guard Date() < deadline else { throw SnapshotError.timeout(step) }
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
}

/// Background colors the app paints behind the native text view
/// (mirrors MarkdownDocumentView.nativeBackgroundColor).
func nativeBackgroundColor(theme: MarkdownTheme, appearance: MarkdownAppearance) -> NSColor {
    let hex: Int
    switch (theme, appearance) {
    case (.system, .dark): hex = 0x111315
    case (.system, _): hex = 0xf8f8f8
    case (.github, .dark): hex = 0x0d1117
    case (.github, _): hex = 0xffffff
    case (.solarized, .dark): hex = 0x002b36
    case (.solarized, _): hex = 0xfdf6e3
    case (.dracula, .dark): hex = 0x282a36
    case (.dracula, _): hex = 0xf8f8f2
    }
    return NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: 1
    )
}

func nsAppearance(_ appearance: MarkdownAppearance) -> NSAppearance {
    NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
}

/// Lays out the attributed string in an NSTextView configured like
/// NativeMarkdownTextView and draws it at 2x.
@MainActor
func snapshotNative(
    _ document: NativeRenderedMarkdownDocument,
    width: CGFloat,
    theme: MarkdownTheme,
    appearance: MarkdownAppearance
) throws -> NSBitmapImageRep {
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
    textView.isEditable = false
    textView.isSelectable = true
    textView.drawsBackground = true
    textView.backgroundColor = nativeBackgroundColor(theme: theme, appearance: appearance)
    textView.importsGraphics = false
    textView.textContainerInset = NSSize(width: 20, height: 20)
    textView.usesAdaptiveColorMappingForDarkAppearance = true
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.textContainer?.widthTracksTextView = true
    textView.appearance = nsAppearance(appearance)
    textView.textStorage?.setAttributedString(document.attributedString)

    guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
        throw SnapshotError.snapshotFailed("text view without layout manager")
    }
    layoutManager.ensureLayout(for: container)
    let height = ceil(layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2)
    textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    layoutManager.ensureLayout(for: container)

    return try drawAt2x(size: textView.bounds.size) { rep in
        nsAppearance(appearance).performAsCurrentDrawingAppearance {
            textView.cacheDisplay(in: textView.bounds, to: rep)
        }
    }
}

@MainActor
func drawAt2x(size: NSSize, _ draw: (NSBitmapImageRep) -> Void) throws -> NSBitmapImageRep {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width * 2),
        pixelsHigh: Int(size.height * 2),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw SnapshotError.snapshotFailed("could not allocate bitmap")
    }
    rep.size = size
    draw(rep)
    return rep
}

/// Loads HTML in an offscreen WKWebView, waits for Mermaid when present and
/// captures the full page.
@MainActor
final class HTMLSnapshotter: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private var didFinishLoading = false
    private var loadError: Error?

    init(width: CGFloat) {
        let frame = NSRect(x: 0, y: 0, width: width, height: 800)
        webView = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        webView.navigationDelegate = self
        window.contentView = webView
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
    }

    func snapshot(html: String, appearance: MarkdownAppearance, waitsForMermaid: Bool) throws -> NSBitmapImageRep {
        window.appearance = nsAppearance(appearance)
        // Start short: scrollHeight never reports less than the viewport height.
        window.setContentSize(NSSize(width: webView.frame.width, height: 100))
        webView.frame = NSRect(x: 0, y: 0, width: webView.frame.width, height: 100)
        didFinishLoading = false
        loadError = nil
        webView.loadHTMLString(html, baseURL: nil)
        try spinRunLoop(until: { didFinishLoading || loadError != nil }, timeout: 30, step: "loading HTML")
        if let loadError { throw loadError }

        if waitsForMermaid {
            let script = "document.querySelectorAll('pre.mermaid').length === document.querySelectorAll('pre.mermaid svg').length"
            try? spinRunLoop(until: { (try? evaluate(script)) as? Bool == true }, timeout: 30, step: "rendering Mermaid")
        }

        // Mermaid keeps resizing the page after inserting its SVGs: wait for a stable height.
        let heightScript = "Math.ceil(Math.max(document.documentElement.scrollHeight, document.body.scrollHeight))"
        var height = 0.0
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            let measured = (try evaluate(heightScript) as? NSNumber)?.doubleValue ?? 800
            if measured == height { break }
            height = measured
        }
        let size = NSSize(width: webView.frame.width, height: CGFloat(height))
        window.setContentSize(size)
        webView.frame = NSRect(origin: .zero, size: size)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        var image: NSImage?
        var snapshotError: Error?
        let configuration = WKSnapshotConfiguration()
        configuration.rect = NSRect(origin: .zero, size: size)
        webView.takeSnapshot(with: configuration) { result, error in
            image = result
            snapshotError = error ?? (result == nil ? SnapshotError.snapshotFailed("empty WebKit snapshot") : nil)
        }
        try spinRunLoop(until: { image != nil || snapshotError != nil }, timeout: 30, step: "taking WebKit snapshot")
        if let snapshotError { throw snapshotError }

        return try drawAt2x(size: size) { rep in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image?.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func evaluate(_ script: String) throws -> Any? {
        var value: Any?
        var failure: Error?
        var done = false
        webView.evaluateJavaScript(script) { result, error in
            value = result
            failure = error
            done = true
        }
        try spinRunLoop(until: { done }, timeout: 10, step: "evaluating JavaScript")
        if let failure { throw failure }
        return value
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didFinishLoading = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadError = error
    }
}

struct SnapshotEntry {
    let fixture: String
    let theme: MarkdownTheme
    let appearance: MarkdownAppearance
    let appFile: String
    let appEngine: String
    let htmlFile: String
    let renderMilliseconds: Int
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw SnapshotError.snapshotFailed("PNG encoding failed for \(url.lastPathComponent)")
    }
    try data.write(to: url, options: .atomic)
}

func escapeHTML(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
}

func galleryHTML(entries: [SnapshotEntry], width: CGFloat) -> String {
    let sections = Dictionary(grouping: entries, by: \.fixture)
        .sorted { $0.key < $1.key }
        .map { fixture, items -> String in
            let rows = items.map { entry in
                """
                <h3>\(entry.theme.rawValue) · \(entry.appearance.rawValue) <small>(\(entry.appEngine), \(entry.renderMilliseconds) ms)</small></h3>
                <div class="pair">
                  <figure><figcaption>App</figcaption><a href="\(entry.appFile)"><img src="\(entry.appFile)" loading="lazy"></a></figure>
                  <figure><figcaption>HTML (referencia)</figcaption><a href="\(entry.htmlFile)"><img src="\(entry.htmlFile)" loading="lazy"></a></figure>
                </div>
                """
            }.joined(separator: "\n")
            return "<section id=\"\(fixture)\"><h2>\(escapeHTML(fixture))</h2>\n\(rows)\n</section>"
        }
    let toc = sections.isEmpty ? "" : Dictionary(grouping: entries, by: \.fixture).keys.sorted()
        .map { "<a href=\"#\($0)\">\(escapeHTML($0))</a>" }
        .joined(separator: " · ")

    return """
    <!doctype html>
    <html lang="es">
    <head>
    <meta charset="utf-8">
    <title>MDViewer · capturas visuales</title>
    <style>
      body { font: 14px -apple-system, system-ui, sans-serif; margin: 24px; background: #e9e9ed; color: #1d1d1f; }
      nav { margin-bottom: 16px; }
      section { margin-bottom: 48px; }
      h2 { border-bottom: 1px solid #c7c7cc; padding-bottom: 4px; }
      h3 small { font-weight: normal; color: #6e6e73; }
      .pair { display: grid; grid-template-columns: repeat(2, minmax(0, \(Int(width))px)); gap: 16px; align-items: start; }
      figure { margin: 0; }
      figcaption { font-weight: 600; margin-bottom: 4px; }
      img { width: 100%; border: 1px solid #c7c7cc; box-shadow: 0 1px 3px rgba(0,0,0,.12); }
    </style>
    </head>
    <body>
    <h1>MDViewer · capturas visuales</h1>
    <p>Generado el \(ISO8601DateFormatter().string(from: Date())) a \(Int(width)) pt de ancho.</p>
    <nav>\(toc)</nav>
    \(sections.joined(separator: "\n"))
    </body>
    </html>
    """
}

@MainActor
func runSnapshots() throws {
    let options = try SnapshotOptions.parse(CommandLine.arguments)
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)

    let fixtures = try FileManager.default
        .contentsOfDirectory(at: options.fixturesDirectory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "md" }
        .filter { options.only.isEmpty || options.only.contains($0.deletingPathExtension().lastPathComponent) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !fixtures.isEmpty else {
        throw SnapshotError.usage("No .md fixtures in \(options.fixturesDirectory.path)")
    }

    try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)
    let renderer = MarkdownRenderer()
    let htmlSnapshotter = HTMLSnapshotter(width: options.width)
    var entries: [SnapshotEntry] = []

    for fixtureURL in fixtures {
        let name = fixtureURL.deletingPathExtension().lastPathComponent
        let markdown = try String(contentsOf: fixtureURL, encoding: .utf8)

        for theme in options.themes {
            for appearance in options.appearances {
                let renderOptions = MarkdownRenderOptions(theme: theme, appearance: appearance)
                let prefix = "\(name)-\(theme.rawValue)-\(appearance.rawValue)"
                let html = try renderer.renderDocument(markdown: markdown, title: fixtureURL.lastPathComponent, options: renderOptions)

                // Same order as MarkdownDocumentView: native first, HTML when native throws.
                let start = Date()
                let appImage: NSBitmapImageRep
                var appEngine: String
                do {
                    let native = try renderer.renderNativeDocument(markdown: markdown, title: fixtureURL.lastPathComponent, options: renderOptions)
                    appEngine = "nativo"
                    appImage = try snapshotNative(native, width: options.width, theme: theme, appearance: appearance)
                } catch {
                    appEngine = html.requiresJavaScript
                        ? "fallback HTML: Mermaid"
                        : "fallback HTML: \(error.localizedDescription)"
                    appImage = try htmlSnapshotter.snapshot(html: html.html, appearance: appearance, waitsForMermaid: html.requiresJavaScript)
                }
                let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
                let referenceImage = try htmlSnapshotter.snapshot(html: html.html, appearance: appearance, waitsForMermaid: html.requiresJavaScript)

                let appFile = "\(prefix)-app.png"
                let htmlFile = "\(prefix)-html.png"
                try writePNG(appImage, to: options.outputDirectory.appending(path: appFile))
                try writePNG(referenceImage, to: options.outputDirectory.appending(path: htmlFile))
                entries.append(SnapshotEntry(
                    fixture: name,
                    theme: theme,
                    appearance: appearance,
                    appFile: appFile,
                    appEngine: appEngine,
                    htmlFile: htmlFile,
                    renderMilliseconds: milliseconds
                ))
                print("✓ \(prefix) (\(appEngine), \(milliseconds) ms)")
            }
        }
    }

    let galleryURL = options.outputDirectory.appending(path: "index.html")
    try galleryHTML(entries: entries, width: options.width).write(to: galleryURL, atomically: true, encoding: .utf8)
    print("Gallery: \(galleryURL.path)")
}

do {
    try MainActor.assumeIsolated { try runSnapshots() }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
