import AppKit
import Foundation
import QuickLookUI
import UniformTypeIdentifiers
import MarkdownRendererCore

@MainActor
final class PreviewProvider: QLPreviewProvider {
    private static let preferredContentSize = CGSize(width: 900, height: 1100)
    private let renderer = MarkdownRenderer()

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        // The same HTML page as the app. Replies carry the data in memory, with
        // the images the extension can read inlined: no temporary files.
        let rendered = renderer.embeddingLocalImages(
            in: try renderer.renderDocument(fileURL: request.fileURL),
            relativeTo: request.fileURL
        )
        return makeReply(data: Data(rendered.html.utf8), contentType: .html, metadata: rendered.metadata)
    }

    private func makeReply(data: Data, contentType: UTType, metadata: MarkdownRenderMetadata) -> QLPreviewReply {
        let reply = QLPreviewReply(
            dataOfContentType: contentType,
            contentSize: Self.preferredContentSize
        ) { _ in
            data
        }
        reply.title = metadata.title
        reply.stringEncoding = .utf8
        let metadataText = """
        \(metadata.title)
        \(metadata.description)
        \(metadata.keywords.joined(separator: ", "))
        """
        reply.attachments = [
            "metadata.txt": QLPreviewReplyAttachment(
                data: Data(metadataText.utf8),
                contentType: .plainText
            )
        ]
        return reply
    }
}
