import SwiftUI
import SwiftData

@main struct LocalAIApp: App {
    @State private var container: ModelContainer?
    @State private var problem = ""
    @MainActor private func open() async {
        do {
            container = try await Task.detached(priority: .userInitiated) {
                let schema = Schema([Conversation.self, Preferences.self, MemoryItem.self])
                var store = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Private", isDirectory: true)
                try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try store.setResourceValues(flags)
                let config = ModelConfiguration(schema: schema, url: store.appendingPathComponent("LocalAI.store"), cloudKitDatabase: .none)
                let db = try ModelContainer(for: schema, configurations: config)
                let context = ModelContext(db)
                if try context.fetchCount(FetchDescriptor<Preferences>()) == 0 {
                    context.insert(Preferences())
                    try context.save()
                }
                if !UserDefaults.standard.bool(forKey: "longReplyDefaultsApplied") {
                    for preferences in try context.fetch(FetchDescriptor<Preferences>()) {
                        if preferences.context == 4096 { preferences.context = 8192 }
                        if preferences.maximum == 512 { preferences.maximum = 4096 }
                    }
                    try context.save()
                    UserDefaults.standard.set(true, forKey: "longReplyDefaultsApplied")
                }
                return db
            }.value
        } catch { problem = error.localizedDescription }
    }
    var body: some Scene {
        WindowGroup {
            if let container { RootView().modelContainer(container) }
            else if problem.isEmpty { ProgressView("Opening local data…").task { await open() } }
            else { ContentUnavailableView { Label("Local storage unavailable", systemImage: "externaldrive.badge.exclamationmark") } description: { Text(problem) } actions: { Button("Retry") { problem = "" } } }
        }
    }
}

struct RootView: View {
    @Query private var preferences: [Preferences]
    var body: some View {
        if let prefs = preferences.first { ChatView(prefs: prefs) } else { ProgressView() }
    }
}

struct TextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .json] }
    var text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let value = String(data: data, encoding: .utf8) else { throw Failure("Expected UTF-8 text.") }
        text = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

import UniformTypeIdentifiers

