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
        // Replies carry the rendered data in memory: no temporary files are left behind.
        do {
            let rendered = try renderer.renderNativeDocument(fileURL: request.fileURL)
            let rtfData = try rendered.attributedString.data(
                from: NSRange(location: 0, length: rendered.attributedString.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            return makeReply(data: rtfData, contentType: .rtf, metadata: rendered.metadata)
        } catch {
            let rendered = try renderer.renderDocument(fileURL: request.fileURL)
            return makeReply(data: Data(rendered.html.utf8), contentType: .html, metadata: rendered.metadata)
        }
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
