import AppKit
import Foundation

/// Builds and opens `mdviewer://heading?file=<path>#<anchor>` links, the ones
/// "Copy Link" puts on the clipboard from the outline.
@MainActor
final class HeadingLinkRouter {
    struct Link: Equatable {
        let fileURL: URL
        let anchor: String?
    }

    static let shared = HeadingLinkRouter()
    static let didRequestHeading = Notification.Name("MDViewerDidRequestHeading")

    private var pendingAnchors: [URL: String] = [:]

    nonisolated static func makeURL(fileURL: URL, anchor: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mdviewer"
        components.host = "heading"
        components.queryItems = [URLQueryItem(name: "file", value: fileURL.path(percentEncoded: false))]
        components.fragment = anchor
        return components.url
    }

    nonisolated static func parse(_ url: URL) -> Link? {
        guard
            url.scheme?.lowercased() == "mdviewer",
            url.host()?.lowercased() == "heading",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let path = components.queryItems?.first(where: { $0.name == "file" })?.value,
            !path.isEmpty
        else {
            return nil
        }

        let anchor = components.fragment.flatMap { $0.isEmpty ? nil : $0 }
        return Link(fileURL: URL(filePath: path).standardizedFileURL, anchor: anchor)
    }

    /// Opens the linked document (or brings its window forward) and asks its
    /// view to scroll to the heading once it has rendered.
    func open(_ url: URL) {
        guard let link = Self.parse(url) else {
            return
        }

        if let anchor = link.anchor {
            pendingAnchors[link.fileURL] = anchor
        }

        NSDocumentController.shared.openDocument(withContentsOf: link.fileURL, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
                return
            }
            NotificationCenter.default.post(name: Self.didRequestHeading, object: link.fileURL)
        }
    }

    func takePendingAnchor(for fileURL: URL) -> String? {
        pendingAnchors.removeValue(forKey: fileURL.standardizedFileURL)
    }
}

/// Receives `mdviewer://` links. Only the "get URL" Apple Event is handled here,
/// so opening Markdown files keeps going through SwiftUI's document handling.
@MainActor
final class MDViewerAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard
            let string = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
            let url = URL(string: string)
        else {
            return
        }
        HeadingLinkRouter.shared.open(url)
    }
}
