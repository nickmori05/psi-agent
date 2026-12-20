import Foundation
import UniformTypeIdentifiers
import Vision
import PDFKit
import PsiCore

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Imports picked files/images into the app's attachment directory and extracts
/// searchable text so the chat harness can reason about them.
public enum PsiAttachmentProcessor {
    public static func importFile(at url: URL) async throws -> MessageAttachment {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        return try await importData(data, filename: url.lastPathComponent)
    }

    public static func importData(_ data: Data, filename: String) async throws -> MessageAttachment {
        let stored = try store(data, filename: filename)
        let preview = await extractText(from: data, filename: filename)
        return MessageAttachment(
            filename: filename,
            path: stored.path,
            sizeBytes: data.count,
            textPreview: preview
        )
    }

    private static func store(_ data: Data, filename: String) throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base
            .appendingPathComponent("BotMobile", isDirectory: true)
            .appendingPathComponent("Attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let originalExtension = (filename as NSString).pathExtension
        let extensionPart = originalExtension.isEmpty ? "" : ".\(originalExtension.lowercased())"
        let destination = directory.appendingPathComponent(UUID().uuidString + extensionPart)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private static func extractText(from data: Data, filename: String) async -> String? {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext) else {
            if let string = String(data: data, encoding: .utf8), !string.contains("\u{0000}") {
                return String(string.prefix(8_000))
            }
            return nil
        }
        if type.conforms(to: .image) {
            return await analyzeImage(data, filename: filename)
        }
        if type.conforms(to: .pdf) {
            return pdfText(data)
        }
        if type.conforms(to: .text) || type.conforms(to: .sourceCode) || type.conforms(to: .json) {
            if let string = String(data: data, encoding: .utf8), !string.contains("\u{0000}") {
                return String(string.prefix(8_000))
            }
        }
        return nil
    }

    private static func analyzeImage(_ data: Data, filename: String) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            #if os(iOS)
            guard let cgImage = UIImage(data: data)?.cgImage else { return nil }
            #else
            guard let image = NSImage(data: data), let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            #endif

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            var pieces: [String] = ["Image attachment: \(filename)"]

            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            if (try? handler.perform([textRequest])) != nil {
                let lines = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                if !lines.isEmpty {
                    pieces.append("Visible text:\n" + lines.joined(separator: "\n"))
                }
            }

            let classifyRequest = VNClassifyImageRequest()
            if (try? handler.perform([classifyRequest])) != nil {
                let labels = (classifyRequest.results ?? [])
                    .prefix(6)
                    .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
                if !labels.isEmpty {
                    pieces.append("Detected content: " + labels.joined(separator: ", "))
                }
            }

            return String(pieces.joined(separator: "\n").prefix(8_000))
        }.value
    }

    private static func pdfText(_ data: Data) -> String? {
        guard let document = PDFDocument(data: data) else { return nil }
        var pages: [String] = []
        for index in 0..<min(document.pageCount, 20) {
            if let text = document.page(at: index)?.string, !text.isEmpty {
                pages.append(text)
            }
        }
        guard !pages.isEmpty else { return nil }
        return String(pages.joined(separator: "\n\n").prefix(8_000))
    }
}
