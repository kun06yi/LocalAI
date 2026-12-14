import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct HistoryView: View {
    @Environment(\.modelContext) private var db
    @Query(sort: \Conversation.modified, order: .reverse) private var chats: [Conversation]
    var current: Conversation?
    var select: (Conversation?) -> Void
    @State private var query = ""
    @State private var renamed: Conversation?
    @State private var removed: Conversation?
    @State private var name = ""
    @State private var error = ""
    var body: some View {
        List {
            ForEach(chats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ((try? $0.read().contains { $0.text.localizedCaseInsensitiveContains(query) }) == true) }) { chat in
                Button { select(chat) } label: {
                    VStack(alignment: .leading) { Text(chat.title); Text(chat.modified, style: .date).foregroundStyle(.secondary).font(.caption) }
                }.swipeActions {
                    Button("Delete", role: .destructive) { removed = chat }
                    Button("Rename") { renamed = chat; name = chat.title }.tint(.indigo)
                }
            }
        }.navigationTitle("History").searchable(text: $query)
        .alert("Rename chat", isPresented: present($renamed)) {
            TextField("Title", text: $name)
            Button("Save") { if !name.isEmpty { renamed?.title = name; commit() }; renamed = nil }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete conversation?", isPresented: present($removed), presenting: removed) { item in
            Button("Delete", role: .destructive) {
                let selected = current == item
                db.delete(item); commit()
                if selected { select(nil) }
            }
        }.problem($error)
    }
    func commit() { do { try db.save() } catch { self.error = error.localizedDescription } }
}

func present<T>(_ item: Binding<T?>) -> Binding<Bool> {
    Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
}
extension View {
    func problem(_ text: Binding<String>) -> some View {
        alert("Local AI", isPresented: Binding(get: { !text.wrappedValue.isEmpty }, set: { if !$0 { text.wrappedValue = "" } })) {
            Button("OK") { text.wrappedValue = "" }
        } message: { Text(text.wrappedValue) }
    }
}

struct ModelsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var prefs: Preferences
    @Bindable var transfer: Transfer
    @State private var urls: [URL] = []
    @State private var importing = false
    @State private var busy = false
    @State private var remote = ""
    @State private var digest = ""
    @State private var removed: URL?
    @State private var error = ""
    @State private var available: Int64 = 0
    func refresh() {
        do { urls = try Library.files(); available = try Library.free(Library.directory()) } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        List {
            Section("Installed models") {
                if !prefs.selected.isEmpty {
                    LabeledContent("Current model", value: prefs.selected)
                }
                ForEach(urls, id: \.self) { url in
                    Button {
                        prefs.selected = url.lastPathComponent
                        Task { await Engine.shared.unload() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) { Text(url.lastPathComponent); if let size = try? Library.size(url) { Text(size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary) } }
                            Spacer()
                            if prefs.selected == url.lastPathComponent { Image(systemName: "checkmark").accessibilityLabel(Text("Selected")) }
                        }
                    }.swipeActions { Button("Delete", role: .destructive) { removed = url } }
                }
                Button("Import GGUF from Files", systemImage: "folder") { importing = true }.disabled(busy)
                if busy { ProgressView("Checking model") }
                LabeledContent("Available storage", value: available.formatted(.byteCount(style: .file)))
            }
            Section("Download model") {
                TextField("HTTPS GGUF URL", text: $remote).textInputAutocapitalization(.never).keyboardType(.URL)
                TextField("Published SHA-256", text: $digest).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Use Qwen2.5 1.5B Instruct · Q4_K_M") {
                    remote = "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf"
                    digest = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
                }
                if let card = URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF") { Link("Model card and license", destination: card) }
                if transfer.verifying { ProgressView("Checking model") }
                else if transfer.active {
                    ProgressView(value: transfer.fraction)
                    Text("\(Int64(transfer.rate).formatted(.byteCount(style: .file)))/s")
                    Button("Cancel download") { transfer.cancel() }
                } else { Button("Download or resume") { transfer.start(remote, hash: digest) } }
                if !transfer.note.isEmpty { Text(transfer.note).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Models")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear { refresh() }
        .onChange(of: transfer.revision) { refresh(); if prefs.selected.isEmpty { prefs.selected = urls.first?.lastPathComponent ?? "" } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, UTType(filenameExtension: "gguf") ?? .data]) { result in
            Task {
                busy = true; defer { busy = false }
                do {
                    let url = try result.get()
                    let saved = try await Task.detached { try Library.install(url, name: url.lastPathComponent) }.value
                    if prefs.selected.isEmpty { prefs.selected = saved.lastPathComponent }
                    refresh()
                } catch { self.error = error.localizedDescription }
            }
        }
        .confirmationDialog("Delete model file?", isPresented: present($removed), presenting: removed) { url in
            Button("Delete", role: .destructive) {
                Task {
                    await Engine.shared.unload()
                    do { try FileManager.default.removeItem(at: url); if prefs.selected == url.lastPathComponent { prefs.selected = "" }; refresh() }
                    catch { self.error = error.localizedDescription }
                }
            }
        }.problem($error)
    }
}

struct MemoryView: View {
    @Environment(\.modelContext) private var db
    @Query private var items: [MemoryItem]
    @State private var draft = ""
    @State private var editing: MemoryItem?
    @State private var showEditor = false
    @State private var importing = false
    @State private var exporting = false
    @State private var clearing = false
    @State private var backup = ""
    @State private var error = ""
    var body: some View {
        List {
            ForEach(items) { item in
                Toggle(isOn: Binding(get: { item.enabled }, set: { item.enabled = $0; save() })) { Text(item.text) }
                    .swipeActions {
                        Button("Delete", role: .destructive) { db.delete(item); save() }
                        Button("Edit") { editing = item; draft = item.text; showEditor = true }
                    }
            }
            Button("Add memory", systemImage: "plus") { editing = nil; draft = ""; showEditor = true }
            Section {
                Button("Import memories") { importing = true }
                Button("Export memories") {
                    do { backup = String(decoding: try JSONEncoder().encode(items.map { MemoryBackup(text: $0.text, enabled: $0.enabled) }), as: UTF8.self); exporting = true }
                    catch { self.error = error.localizedDescription }
                }
                Button("Clear all memories", role: .destructive) { clearing = true }
            }
        }.navigationTitle("Memory")
        .alert("Memory", isPresented: $showEditor) {
            TextField("Memory text", text: $draft)
            Button("Save") {
                let value = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
                if !value.isEmpty { if let editing { editing.text = value } else { db.insert(MemoryItem(value)) }; save() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Clear all memories?", isPresented: $clearing) { Button("Clear all memories", role: .destructive) { for item in items { db.delete(item) }; save() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let content = try readText(result.get(), limit: 1_000_000)
                let records = try JSONDecoder().decode([MemoryBackup].self, from: Data(content.utf8))
                guard records.count <= 2000, records.allSatisfy({ !$0.text.isEmpty && $0.text.count <= 500 }) else { throw Failure("Invalid memory backup.") }
                var known = Set(items.map(\.text))
                for row in records where known.insert(row.text).inserted { db.insert(MemoryItem(row.text, enabled: row.enabled)) }
                try db.save()
            } catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: TextDocument(backup), contentType: .json, defaultFilename: "Memories") { if case .failure(let e) = $0 { error = e.localizedDescription } }
        .problem($error)
    }
    func save() { do { try db.save() } catch { self.error = error.localizedDescription } }
}

struct SettingsView: View {
    @Bindable var prefs: Preferences
    var metrics: Metrics
    @State private var key = ""
    @State private var error = ""
    var body: some View {
        Form {
            Section("Generation") {
                TextField("System prompt", text: $prefs.system, axis: .vertical).lineLimit(2...8)
                Stepper("Context: \(prefs.context)", value: $prefs.context, in: 512...32768, step: 512)
                Stepper("Max tokens: \(prefs.maximum)", value: $prefs.maximum, in: 64...8192, step: 64)
                Stepper("Top-K: \(prefs.topK)", value: $prefs.topK, in: 1...100)
                LabeledContent("Temperature", value: prefs.temperature.formatted()); Slider(value: $prefs.temperature, in: 0...2, step: 0.05)
                LabeledContent("Top-P", value: prefs.topP.formatted()); Slider(value: $prefs.topP, in: 0.05...1, step: 0.05)
                LabeledContent("Repeat penalty", value: prefs.penalty.formatted()); Slider(value: $prefs.penalty, in: 1...1.5, step: 0.05)
                Stepper("Unload after minutes (0 = never): \(prefs.idleMinutes)", value: $prefs.idleMinutes, in: 0...30)
            }
            Section("Web search") {
                Picker("Service", selection: $prefs.provider) { Text("Public search (no API key)").tag("public"); Text(verbatim: "SearXNG").tag("SearXNG"); Text(verbatim: "Brave Search").tag("Brave") }
                if prefs.provider == "SearXNG" { TextField("HTTPS search endpoint", text: $prefs.endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                else if prefs.provider == "Brave" { SecureField("Brave API key", text: $key); Button("Save key") { do { try KeyStore.save(key) } catch { self.error = error.localizedDescription } } }
            }
            Section { Toggle("Use relevant memories", isOn: $prefs.useMemory) }
            Section("Diagnostics") {
                if metrics.input > 0 {
                    LabeledContent("Model load (s)", value: metrics.load.formatted())
                    LabeledContent("First token (s)", value: metrics.first.formatted())
                    LabeledContent("Tokens/s", value: metrics.speed.formatted())
                    LabeledContent("Input / output tokens", value: "\(metrics.input) / \(metrics.output)")
                    LabeledContent("Backend", value: metrics.gpu ? "Metal" : "CPU")
                }
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    LabeledContent("Thermal state", value: NSLocalizedString(["Nominal","Fair","Serious","Critical"][min(3,max(0,ProcessInfo.processInfo.thermalState.rawValue))], comment: ""))
                    if let bytes = footprint() { LabeledContent("Estimated process memory", value: Int64(bytes).formatted(.byteCount(style: .memory))) }
                }
            }
        }.navigationTitle("Settings").onAppear { if prefs.provider == "SearXNG" && prefs.endpoint.isEmpty { prefs.provider = "public" }; do { key = try KeyStore.read() } catch { self.error = error.localizedDescription } }.problem($error)
    }
    func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : nil
    }
}
