import Foundation
import RascCore
import SwiftUI
import UniformTypeIdentifiers

enum MobileMarkdownExport {
    static let contentType = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText

    static func text(id: UUID, repository: NoteRepository) async throws -> String {
        let snapshots = try await repository.exportSnapshot(for: .selected([id]))
        guard let snapshot = snapshots.first else { throw NoteExportError.empty }
        let document = try await repository.documentForExport(snapshot)
        guard !document.hasImages else { throw NoteExportError.invalidOutput }
        return document.text
    }

    static func filename(for text: String) -> String {
        let title = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var name = ""
        for character in title {
            if character.isLetter || character.isNumber || character == " " || character == "-" {
                name.append(character)
            } else if !name.hasSuffix(" ") {
                name.append(" ")
            }
            if name.count >= 60 { break }
        }
        let collapsed = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "Thought" : collapsed
    }
}

struct ThoughtMarkdown: FileDocument {
    static var readableContentTypes: [UTType] { [MobileMarkdownExport.contentType] }

    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        let data = configuration.file.regularFileContents ?? Data()
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
