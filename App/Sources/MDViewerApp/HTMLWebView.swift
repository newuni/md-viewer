import AppKit
import Foundation
import SwiftUI
import WebKit

/// Shows a rendered document. Page scripts run only when the document needs
/// them (Mermaid); the viewer's own scripts (outline tracking, scrolling) run
/// in a separate content world, so they work either way and pages cannot
/// reach them.
struct HTMLWebView: NSViewRepresentable {
    struct SearchRequest: Equatable {
        let id: UUID
        let query: String
        let caseSensitive: Bool
        let backwards: Bool
        let resetSelection: Bool

        init(
            query: String,
            caseSensitive: Bool,
            backwards: Bool,
            resetSelection: Bool
        ) {
            self.id = UUID()
            self.query = query
            self.caseSensitive = caseSensitive
            self.backwards = backwards
            self.resetSelection = resetSelection
        }
    }

    struct ScrollRequest: Equatable {
        let id: UUID
        let anchor: String

        init(anchor: String) {
            self.id = UUID()
            self.anchor = anchor
        }
    }

    let html: String
    /// The Markdown file the page was rendered from: relative links resolve
    /// against it. `nil` for clipboard previews.
    var documentURL: URL?
    var allowsJavaScript = false
    /// Painted beyond the page edges when scrolling past them.
    var pageBackgroundColor: NSColor = .textBackgroundColor
    var searchRequest: SearchRequest?
    var scrollRequest: ScrollRequest?
    var onSearchResult: (Bool) -> Void = { _ in }
    var onActiveHeadingChange: (String?) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSearchResult: onSearchResult, onActiveHeadingChange: onActiveHeadingChange)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "activeHeading")
        let webView = DocumentWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSearchResult = onSearchResult
        coordinator.onActiveHeadingChange = onActiveHeadingChange
        webView.underPageBackgroundColor = pageBackgroundColor

        if coordinator.lastHTML != html
            || coordinator.allowsJavaScript != allowsJavaScript
            || coordinator.documentURL != documentURL {
            coordinator.load(html: html, documentURL: documentURL, allowsJavaScript: allowsJavaScript)
        }

        coordinator.handle(searchRequest: searchRequest, scrollRequest: scrollRequest)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtext", "mdx"]

        weak var webView: WKWebView?
        var lastHTML = ""
        var documentURL: URL?
        var allowsJavaScript = false
        var onSearchResult: (Bool) -> Void
        var onActiveHeadingChange: (String?) -> Void

        private var isPageLoaded = false
        private var lastSearchRequestID: UUID?
        private var lastScrollRequestID: UUID?
        private var pendingSearchRequest: SearchRequest?
        private var pendingScrollRequest: ScrollRequest?
        /// Where the reader was before a re-render (file saved, theme or size changed).
        private var restoreScrollY: Double?
        private var loadGeneration = 0

        init(onSearchResult: @escaping (Bool) -> Void, onActiveHeadingChange: @escaping (String?) -> Void) {
            self.onSearchResult = onSearchResult
            self.onActiveHeadingChange = onActiveHeadingChange
        }

        func load(html: String, documentURL: URL?, allowsJavaScript: Bool) {
            let sameDocument = documentURL == self.documentURL && isPageLoaded
            lastHTML = html
            self.documentURL = documentURL
            self.allowsJavaScript = allowsJavaScript
            loadGeneration += 1
            let generation = loadGeneration

            guard let webView else { return }
            guard sameDocument else {
                restoreScrollY = nil
                isPageLoaded = false
                webView.loadHTMLString(html, baseURL: documentURL)
                return
            }

            // Keep the reading position when the same document is rendered again.
            webView.evaluateJavaScript("window.scrollY", in: nil, in: .defaultClient) { [weak self] result in
                guard let self, generation == self.loadGeneration, let webView = self.webView else { return }
                if case let .success(value) = result, let scrollY = (value as? NSNumber)?.doubleValue {
                    self.restoreScrollY = scrollY
                }
                self.isPageLoaded = false
                webView.loadHTMLString(self.lastHTML, baseURL: self.documentURL)
            }
        }

        // MARK: Navigation

        /// Keeps the viewer on the rendered document: in-page anchors scroll,
        /// web and mail links open in the default app, links to other Markdown
        /// files open in MDViewer and other local files are shown in Finder.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            preferences.allowsContentJavaScript = allowsJavaScript

            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel, preferences)
                return
            }

            let isLinkClick = navigationAction.navigationType == .linkActivated

            if isCurrentDocument(url) {
                // The initial load and in-page anchors; a plain link to the file
                // itself would load the raw Markdown instead of the rendered page.
                let allowed = !isLinkClick || url.fragment != nil
                decisionHandler(allowed ? .allow : .cancel, preferences)
                return
            }

            decisionHandler(.cancel, preferences)
            guard isLinkClick || navigationAction.targetFrame == nil else {
                return
            }
            openExternally(url)
        }

        private func isCurrentDocument(_ url: URL) -> Bool {
            guard let documentURL else {
                return url.scheme == "about"
            }
            return withoutFragment(url) == withoutFragment(documentURL)
        }

        private func withoutFragment(_ url: URL) -> String {
            var components = URLComponents(url: url.standardized, resolvingAgainstBaseURL: true)
            components?.fragment = nil
            return components?.string ?? url.absoluteString
        }

        private func openExternally(_ url: URL) {
            switch url.scheme?.lowercased() {
            case "http", "https", "mailto":
                NSWorkspace.shared.open(url)
            case "mdviewer":
                HeadingLinkRouter.shared.open(url)
            case "file":
                let fileURL = URL(filePath: url.path(percentEncoded: false)).standardizedFileURL
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    NSSound.beep()
                    return
                }
                if Self.markdownExtensions.contains(fileURL.pathExtension.lowercased()) {
                    if let fragment = url.fragment, let link = HeadingLinkRouter.makeURL(fileURL: fileURL, anchor: fragment) {
                        HeadingLinkRouter.shared.open(link)
                    } else {
                        NSDocumentController.shared.openDocument(withContentsOf: fileURL, display: true) { _, _, _ in }
                    }
                } else {
                    // Never launch local files from a document: show them instead.
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                }
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isPageLoaded = true
            if let restoreScrollY {
                self.restoreScrollY = nil
                webView.evaluateJavaScript("window.scrollTo(0, \(restoreScrollY));", in: nil, in: .defaultClient) { _ in }
            }
            installScrollSync(on: webView)
            applyPendingCommands()
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "activeHeading" else { return }
            if let anchor = message.body as? String, !anchor.isEmpty {
                onActiveHeadingChange(anchor)
            } else {
                onActiveHeadingChange(nil)
            }
        }

        // MARK: Commands

        func handle(searchRequest: SearchRequest?, scrollRequest: ScrollRequest?) {
            if let searchRequest, searchRequest.id != lastSearchRequestID {
                lastSearchRequestID = searchRequest.id
                pendingSearchRequest = searchRequest
            }

            if let scrollRequest, scrollRequest.id != lastScrollRequestID {
                lastScrollRequestID = scrollRequest.id
                pendingScrollRequest = scrollRequest
            }

            applyPendingCommands()
        }

        private func installScrollSync(on webView: WKWebView) {
            let script = """
            (() => {
                const headings = Array.from(document.querySelectorAll('h1[id],h2[id],h3[id],h4[id]'));
                // A heading picked in the outline stays active until the reader scrolls,
                // even when it sits too close to the end to reach the top.
                const unpin = () => { window.__mdvPinned = null; };
                for (const type of ['wheel', 'keydown', 'mousedown', 'touchstart']) {
                    window.addEventListener(type, unpin, { passive: true });
                }
                const notify = () => {
                    if (window.__mdvPinned) {
                        window.webkit.messageHandlers.activeHeading.postMessage(window.__mdvPinned);
                        return;
                    }
                    if (!headings.length) {
                        window.webkit.messageHandlers.activeHeading.postMessage('');
                        return;
                    }
                    const threshold = 120;
                    let active = headings[0].id;
                    for (const h of headings) {
                        if (h.getBoundingClientRect().top <= threshold) active = h.id;
                        else break;
                    }
                    window.webkit.messageHandlers.activeHeading.postMessage(active || '');
                };
                if (window.__mdvNotify) window.removeEventListener('scroll', window.__mdvNotify);
                window.__mdvNotify = notify;
                window.addEventListener('scroll', notify, { passive: true });
                notify();
            })();
            """
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in }
        }

        private func applyPendingCommands() {
            guard isPageLoaded, let webView else {
                return
            }

            if let pendingSearchRequest {
                executeSearch(request: pendingSearchRequest, on: webView)
                self.pendingSearchRequest = nil
            }

            if let pendingScrollRequest {
                executeScroll(request: pendingScrollRequest, on: webView)
                self.pendingScrollRequest = nil
            }
        }

        /// WebKit's own find: it scrolls to the match and shows the find indicator.
        private func executeSearch(request: SearchRequest, on webView: WKWebView) {
            if request.resetSelection {
                let start = request.backwards ? "document.body.scrollHeight" : "0"
                webView.evaluateJavaScript(
                    "window.getSelection()?.removeAllRanges(); window.scrollTo(0, \(start));",
                    in: nil,
                    in: .defaultClient
                ) { _ in }
            }

            let configuration = WKFindConfiguration()
            configuration.caseSensitive = request.caseSensitive
            configuration.backwards = request.backwards
            configuration.wraps = true
            webView.find(request.query, configuration: configuration) { [weak self] result in
                self?.onSearchResult(result.matchFound)
            }
        }

        private func executeScroll(request: ScrollRequest, on webView: WKWebView) {
            let script = """
            (() => {
                const element = document.getElementById(\(javascriptQuotedString(request.anchor)));
                if (!element) {
                    return false;
                }
                window.__mdvPinned = element.id;
                element.scrollIntoView({ behavior: "auto", block: "start" });
                if (window.__mdvNotify) window.__mdvNotify();
                return true;
            })();
            """
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in }
        }

        private func javascriptQuotedString(_ value: String) -> String {
            guard
                let data = try? JSONSerialization.data(withJSONObject: [value]),
                let encoded = String(data: data, encoding: .utf8)
            else {
                return "\"\""
            }
            return String(encoded.dropFirst().dropLast())
        }
    }
}

/// Drops the browser items (Reload, Back, Open in New Window, Download…)
/// from the context menu: a document viewer has no use for them.
final class DocumentWebView: WKWebView {
    private static let hiddenMenuItems: Set<String> = [
        "WKMenuItemIdentifierReload",
        "WKMenuItemIdentifierGoBack",
        "WKMenuItemIdentifierGoForward",
        "WKMenuItemIdentifierOpenLinkInNewWindow",
        "WKMenuItemIdentifierDownloadLinkedFile",
        "WKMenuItemIdentifierOpenImageInNewWindow",
        "WKMenuItemIdentifierDownloadImage",
        "WKMenuItemIdentifierOpenFrameInNewWindow",
        "WKMenuItemIdentifierOpenMediaInNewWindow",
        "WKMenuItemIdentifierDownloadMedia"
    ]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.items.removeAll { Self.hiddenMenuItems.contains($0.identifier?.rawValue ?? "") }
        // Tidy separators left at the edges or doubled by the removals.
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        var index = menu.items.count - 1
        while index > 0 {
            if menu.items[index].isSeparatorItem, menu.items[index - 1].isSeparatorItem {
                menu.removeItem(at: index)
            }
            index -= 1
        }
        super.willOpenMenu(menu, with: event)
    }
}
