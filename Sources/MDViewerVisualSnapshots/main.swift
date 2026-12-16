import AppKit
import Foundation
import MarkdownRendererCore
import WebKit

// Renders every Markdown fixture the way the app shows it (a WKWebView that
// loads the page with the document's own URL as base) and writes PNG
// snapshots plus an index.html gallery with light and dark side by side.
//
//   swift run md-viewer-snapshots [--fixtures Fixtures/visual] [--out artifacts/visual]
//                                 [--width 1000] [--themes system,github]
//                                 [--appearances light,dark] [--only 03-code]
//                                 [--modes rendered,markup,source]
//
// Pages are rendered with the "system" appearance, as the app does by
// default: light or dark comes from the window, through prefers-color-scheme.

struct SnapshotOptions {
    var fixturesDirectory = URL(filePath: "Fixtures/visual")
    var outputDirectory = URL(filePath: "artifacts/visual")
    var width: CGFloat = 1000
    var themes: [MarkdownTheme] = [.system]
    var appearances: [MarkdownAppearance] = [.light, .dark]
    var modes: [MarkdownViewMode] = [.rendered]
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
            case "--modes":
                options.modes = try value.split(separator: ",").map {
                    guard let mode = MarkdownViewMode(rawValue: String($0)) else { throw SnapshotError.usage("Unknown mode \($0)") }
                    return mode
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

func nsAppearance(_ appearance: MarkdownAppearance) -> NSAppearance {
    NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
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

    func snapshot(html: String, baseURL: URL?, appearance: MarkdownAppearance, waitsForMermaid: Bool) throws -> NSBitmapImageRep {
        window.appearance = nsAppearance(appearance)
        // Start short: scrollHeight never reports less than the viewport height.
        window.setContentSize(NSSize(width: webView.frame.width, height: 100))
        webView.frame = NSRect(x: 0, y: 0, width: webView.frame.width, height: 100)
        didFinishLoading = false
        loadError = nil
        webView.loadHTMLString(html, baseURL: baseURL)
        try spinRunLoop(until: { didFinishLoading || loadError != nil }, timeout: 30, step: "loading HTML")
        if let loadError { throw loadError }

        if waitsForMermaid {
            let script = "document.querySelectorAll('pre.mdv-mermaid').length === document.querySelectorAll('pre.mdv-mermaid svg').length"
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
    let mode: MarkdownViewMode
    let appearance: MarkdownAppearance
    let file: String

    var rowTitle: String {
        mode == .rendered ? theme.rawValue : "\(theme.rawValue) · \(mode.rawValue)"
    }
    let milliseconds: Int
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
    let fixtures = Array(Set(entries.map(\.fixture))).sorted()
    let sections = fixtures.map { fixture -> String in
        let items = entries.filter { $0.fixture == fixture }
        let rowTitles = items.map(\.rowTitle).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let rows = rowTitles.map { theme -> String in
            let figures = items.filter { $0.rowTitle == theme }.map { entry in
                """
                <figure><figcaption>\(entry.appearance.rawValue) <small>\(entry.milliseconds) ms</small></figcaption><a href="\(entry.file)"><img src="\(entry.file)" loading="lazy"></a></figure>
                """
            }.joined(separator: "\n")
            return "<h3>\(theme)</h3>\n<div class=\"row\">\(figures)</div>"
        }.joined(separator: "\n")
        return "<section id=\"\(fixture)\"><h2>\(escapeHTML(fixture))</h2>\n\(rows)\n</section>"
    }
    let toc = fixtures.map { "<a href=\"#\($0)\">\(escapeHTML($0))</a>" }.joined(separator: " · ")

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
      small { font-weight: normal; color: #6e6e73; }
      .row { display: grid; grid-template-columns: repeat(2, minmax(0, \(Int(width))px)); gap: 16px; align-items: start; }
      figure { margin: 0; }
      figcaption { font-weight: 600; margin-bottom: 4px; }
      img { width: 100%; border: 1px solid #c7c7cc; box-shadow: 0 1px 3px rgba(0,0,0,.12); }
    </style>
    </head>
    <body>
    <h1>MDViewer · capturas visuales</h1>
    <p>Generado el \(ISO8601DateFormatter().string(from: Date())) a \(Int(width)) pt de ancho, como lo muestra la app (WebKit).</p>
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
            for mode in options.modes {
            for appearance in options.appearances {
                // As the app does by default: the page follows the window's appearance.
                let renderOptions = MarkdownRenderOptions(theme: theme, appearance: .system, viewMode: mode)
                let modeSuffix = mode == .rendered ? "" : "-\(mode.rawValue)"
                let file = "\(name)\(modeSuffix)-\(theme.rawValue)-\(appearance.rawValue).png"
                let start = Date()
                // As the app does: local images are inlined, links resolve against the file.
                let document = renderer.embeddingLocalImages(
                    in: try renderer.renderDocument(markdown: markdown, title: fixtureURL.lastPathComponent, options: renderOptions),
                    relativeTo: fixtureURL.absoluteURL
                )
                let image = try htmlSnapshotter.snapshot(
                    html: document.html,
                    baseURL: fixtureURL.absoluteURL,
                    appearance: appearance,
                    waitsForMermaid: document.requiresJavaScript
                )
                let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
                try writePNG(image, to: options.outputDirectory.appending(path: file))
                entries.append(SnapshotEntry(fixture: name, theme: theme, mode: mode, appearance: appearance, file: file, milliseconds: milliseconds))
                print("✓ \(file) (\(milliseconds) ms)")
            }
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
