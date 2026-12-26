#if DEBUG
import AppKit
import SwiftUI

extension UIGallery {
    /// The clipboard panel and its Settings section with made-up items, over a temporary database,
    /// defaults suite and private pasteboard.
    static func renderClipboard(to directory: URL) async throws -> Int {
        let suite = "UIGallery.clipboard.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.featureUnsupported) }
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pasteboard = NSPasteboard.withUniqueName()
        defer {
            pasteboard.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appending(path: ClipboardStore.fileName)
        let file = root.appending(path: "Launch checklist.pdf")
        try Data("made up".utf8).write(to: file)

        func item(_ kind: ClipboardKind, _ text: String, _ bundle: String, _ app: String, image: Data? = nil) -> ClipboardCapture {
            ClipboardCapture(kind: kind, text: text, image: image, appBundleID: bundle, appName: app)
        }
        let store = try ClipboardStore(url: url)
        let captures = [
            item(.file, file.path, "com.apple.finder", "Finder"),
            item(.color, "#2F6F8F", "com.apple.Preview", "Preview"),
            item(.image, "", "com.apple.Preview", "Preview", image: try madeUpImage()),
            item(.link, "https://example.com/releases/notes?version=2.1&channel=stable", "com.apple.Safari", "Safari"),
            item(.text, "ssh deploy@staging.example.com", "com.apple.Terminal", "Terminal"),
            item(.text, "Thanks for the notes. I'll send the revised draft on Thursday morning.\n\nIf the numbers change before then, tell me and I'll hold it.", "com.apple.mail", "Mail"),
        ]
        for (index, capture) in captures.enumerated() {
            try await store.add([capture], at: .now - Double((captures.count - index) * 900))
        }
        if let oldest = try await store.entries(limit: 10).last { try await store.setPinned(true, id: oldest.id) }
        try await store.close()

        defaults.set(true, forKey: ClipboardHistory.enabledKey)
        var count = 0
        func save<V: View>(_ name: String, _ size: CGSize, @ViewBuilder _ view: () -> V) async throws {
            for scheme in [ColorScheme.light, .dark] {
                let output = directory.appending(path: "clipboard-\(name)-\(scheme == .dark ? "dark" : "light").png")
                try await renderSettled(view(), size: size, scheme: scheme, after: .milliseconds(400), to: output)
                count += 1
            }
        }
        func panel(_ name: String, denied: Bool = false, database: URL? = nil, select: Int = 0, query: String = "") async throws {
            let history = ClipboardHistory(
                defaults: defaults, pasteboard: pasteboard, databaseURL: { database ?? url }, accessDenied: { denied }
            )
            history.refreshAccess()
            let model = ClipboardPanelModel(history: history)
            model.query = query
            await model.reload(selectingFirst: true)
            await model.select(select)
            try await save(name, ClipboardPanelController.size) {
                ClipboardView(model: model, history: history, perform: { _ in })
            }
        }
        // Newest first under the pinned file: text, Terminal, link, image, colour.
        try await panel("file")
        try await panel("text", select: 1)
        try await panel("link", select: 3)
        try await panel("image", select: 4)
        try await panel("color", select: 5)
        try await panel("no-match", query: "zebra")
        try await panel("empty", database: root.appending(path: "empty.sqlite"))
        try await panel("paused", denied: true, select: 1)
        let damaged = root.appending(path: "damaged.sqlite")
        try Data(repeating: 0x5A, count: 8_192).write(to: damaged)
        try await panel("damaged", database: damaged)

        let history = ClipboardHistory(defaults: defaults, pasteboard: pasteboard, databaseURL: { url }, accessDenied: { false })
        history.setIgnoredApps(["com.apple.TextEdit"])
        try await save("settings", CGSize(width: 550, height: 500)) {
            ClipboardSettingsSection(history: history).padding(20)
        }
        return count
    }

    private static func madeUpImage() throws -> Data {
        let renderer = ImageRenderer(content: ZStack {
            LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(verbatim: "Sample image").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
        }.frame(width: 640, height: 400))
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
#endif
