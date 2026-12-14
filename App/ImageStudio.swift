import CoreML
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import Translation

private enum ImageStyle: String, CaseIterable, Identifiable, Sendable {
    case realistic, anime
    var id: Self { self }
    var label: LocalizedStringKey { self == .realistic ? "Realistic" : "Anime" }
}

private enum ImageModels {
    static func path(_ style: ImageStyle) throws -> URL {
        let parent = try Library.directory().appendingPathComponent("ImageModels", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent.appendingPathComponent(style.rawValue, isDirectory: true)
    }

    static func validate(_ folder: URL, checkSpace: Bool = false) throws {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let children = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        let names = Set(children.map(\.lastPathComponent))
        guard ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "vocab.json", "merges.txt"].allSatisfy(names.contains),
              names.contains("Unet.mlmodelc") || ["UnetChunk1.mlmodelc", "UnetChunk2.mlmodelc"].allSatisfy(names.contains) else {
            throw Failure("Select the compiled Core ML Resources folder.")
        }
        guard let files = manager.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
            throw Failure("Cannot read the image model folder.")
        }
        var size: Int64 = 0
        var count = 0
        for case let item as URL in files {
            try Task.checkCancellation()
            count += 1
            let info = try item.resourceValues(forKeys: keys)
            guard info.isSymbolicLink == false, info.isDirectory == true || info.isRegularFile == true, count <= 4000 else {
                throw Failure("Invalid image model folder.")
            }
            size += Int64(info.fileSize ?? 0)
            guard size <= 6_000_000_000 else { throw Failure("Invalid image model folder.") }
        }
        if checkSpace, try Library.free(Library.directory()) < size + 128_000_000 {
            throw Failure("Insufficient disk space.")
        }
    }

    static func install(_ source: URL, style: ImageStyle) throws {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        try validate(source, checkSpace: true)
        let dest = try path(style)
        let stage = dest.deletingLastPathComponent().appendingPathComponent(".\(UUID())")
        let manager = FileManager.default
        defer { try? manager.removeItem(at: stage) }
        try manager.copyItem(at: source, to: stage)
        try Task.checkCancellation()
        if manager.fileExists(atPath: dest.path) {
            _ = try manager.replaceItemAt(dest, withItemAt: stage)
        } else {
            try manager.moveItem(at: stage, to: dest)
        }
    }
}


private enum ImageStage: Sendable {
    case translating, preparing, encoding, firstStep, denoising(Int, Int), decoding, stopping

    var title: LocalizedStringKey {
        switch self {
        case .translating: "Translating prompts…"
        case .preparing: "Preparing image model…"
        case .encoding: "Loading model and encoding prompt…"
        case .firstStep: "Running the first step…"
        case .denoising(let step, let total): "Generating step \(step) of \(total)"
        case .decoding: "Decoding image…"
        case .stopping: "Stopping after the current operation…"
        }
    }
}

private struct ImageResult: Identifiable, Sendable {
    let id = UUID()
    let image: CGImage
    let png: Data
}

// Keep only the last completed image. Atomic replacement preserves it if a later run fails.
private actor LastImageStore {
    static let shared = LastImageStore(file: URL.applicationSupportDirectory
        .appending(path: "Private/LastGenerated.png"))
    private let file: URL
    init(file: URL) { self.file = file }

    func save(_ result: ImageResult) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try result.png.write(to: file, options: .atomic)
    }

    func restore() throws -> ImageResult? {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return ImageResult(image: image, png: data)
    }

    func remove() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
    }
}

// Accessed only from ImageEngine. Keep the two most recent text embeddings.
private final class PromptEncoder: TextEncoderModel {
    let base: TextEncoderModel
    private var entries: [(String, MLShapedArray<Float32>)] = []
    init(_ base: TextEncoderModel) { self.base = base }
    func loadResources() throws { try base.loadResources() }
    func unloadResources() { base.unloadResources() }
    func encode(_ text: String) throws -> MLShapedArray<Float32> {
        if let index = entries.firstIndex(where: { $0.0 == text }) {
            let hit = entries.remove(at: index)
            entries.append(hit)
            return hit.1
        }
        let result = try base.encode(text)
        if entries.count == 2 { entries.removeFirst() }
        entries.append((text, result))
        return result
    }
}

private enum OutputSize: Int, CaseIterable {
    case automatic = 0, medium = 768, large = 1024

    func render(_ image: CGImage) throws -> CGImage {
        guard self != .automatic else { return image }
        let scale = CGFloat(rawValue) / CGFloat(max(image.width, image.height))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure("Image resizing failed.")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resized = context.makeImage() else { throw Failure("Image resizing failed.") }
        return resized
    }
}

private actor ImageEngine {
    static let shared = ImageEngine()
    private var cached: (style: ImageStyle, gpu: Bool, pipeline: StableDiffusionPipeline)?

    func clearCache() { cached = nil }

    private func pipeline(for style: ImageStyle, gpu: Bool) throws -> StableDiffusionPipeline {
        if let cached, cached.style == style, cached.gpu == gpu { return cached.pipeline }
        cached = nil
        let folder = try ImageModels.path(style)
        try ImageModels.validate(folder)
        let configuration = MLModelConfiguration()
        configuration.computeUnits = gpu ? .cpuAndGPU : .cpuAndNeuralEngine
        var pipeline = try StableDiffusionPipeline(resourcesAt: folder, controlNet: [], configuration: configuration, disableSafety: true, reduceMemory: true)
        pipeline.textEncoder = PromptEncoder(pipeline.textEncoder)
        cached = (style, gpu, pipeline)
        return pipeline
    }

    func generate(style: ImageStyle, prompt: String, negative: String, steps: Int, size: OutputSize, guidance: Float, seed: UInt32, gpu: Bool,
                  progress: @Sendable (ImageStage) -> Void) throws -> ImageResult {
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else {
            throw Failure("Device is hot. Try again after cooling.")
        }
        let pipeline = try pipeline(for: style, gpu: gpu)
        defer { pipeline.unloadResources() }
        try Task.checkCancellation()
        var options = StableDiffusionPipeline.Configuration(prompt: prompt)
        options.negativePrompt = negative
        options.seed = seed
        options.schedulerType = .dpmSolverMultistepScheduler
        options.guidanceScale = guidance
        options.stepCount = steps
        options.imageCount = 1
        func shouldContinue() -> Bool {
            !Task.isCancelled && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
        }
        try Task.checkCancellation()
        guard shouldContinue() else { throw Failure("Device is hot. Try again after cooling.") }
        progress(.encoding)
        let results = try pipeline.generateImages(configuration: options, willDenoise: {
            guard shouldContinue() else { return false }
            progress(.firstStep)
            return true
        }) { state in
            guard shouldContinue() else { return false }
            let completed = state.step + 1
            progress(completed >= state.stepCount ? .decoding : .denoising(completed + 1, state.stepCount))
            return true
        }
        guard let nativeImage = results.compactMap({ $0 }).first else {
            try Task.checkCancellation()
            guard shouldContinue() else { throw Failure("Device is hot. Try again after cooling.") }
            throw Failure("No image generated.")
        }
        let image = try size.render(nativeImage)
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure("PNG export failed.")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw Failure("PNG export failed.") }
        return ImageResult(image: image, png: data as Data)
    }
}

private struct GeneratedPNG: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { .init(regularFileWithContents: data) }
}

struct ImageStudio: View {
    @Environment(\.scenePhase) private var phase
    @State private var style: ImageStyle = .realistic
    @State private var installed = Set<ImageStyle>()
    private enum InputField: Hashable { case prompt, negative, seed }
    @FocusState private var input: InputField?
    @State private var ready = false
    @State private var removingResult = false
    @State private var revealID: UUID?
    @State private var prompt = ""
    @State private var negative = ""
    @AppStorage("imageOutputSize") private var outputSize = OutputSize.automatic
    @AppStorage("imageSteps") private var stepCount = 20
    @AppStorage("imageGuidance") private var guidance = 7.5
    @State private var previousIdleSetting: Bool?
    @State private var seed = ""
    @State private var importing = false
    @State private var copying = false
    @State private var exporting = false
    @State private var deleting = false
    @State private var result: ImageResult?
    @State private var deleteTarget: UUID?
    @AppStorage("translateImagePrompts") private var autoTranslate = true
    @State private var translationConfig: TranslationSession.Configuration?
    @State private var translationID: UUID?
    private var busy: Bool { job != nil || translationID != nil }
    @State private var showingPreview = false
    @State private var stage = ImageStage.preparing
    @State private var started = Date()
    @State private var stopping = false
    @AppStorage("imageGPUCompatibility") private var gpuCompatibility = false
    @State private var error = ""
    @State private var job: Task<Void, Never>?

    var body: some View {
        ScrollViewReader { proxy in
            form.onChange(of: revealID) { _, id in
                if let id { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var form: some View {
        Form {
            Section("Image model") {
                Picker("Style", selection: $style) {
                    ForEach(ImageStyle.allCases) { Text($0.label).tag($0) }
                }
                Text(installed.contains(style) ? "Model installed" : "Import a converted SD 1.5 Core ML Resources folder.")
                Button("Import Core ML folder") { importing = true }
                if installed.contains(style) {
                    Button("Remove image model", role: .destructive) { deleting = true }
                }
                if copying { ProgressView("Importing model") }
            }.disabled(busy || copying)
            Section {
                TextField("Image prompt", text: $prompt, axis: .vertical).lineLimit(2...6).focused($input, equals: .prompt)
                TextField("Negative prompt", text: $negative, axis: .vertical).lineLimit(1...4).focused($input, equals: .negative)
                TextField("Seed (optional)", text: $seed).keyboardType(.numberPad).focused($input, equals: .seed)
                Toggle("Translate Chinese prompts to English", isOn: $autoTranslate)
                Toggle("GPU compatibility mode", isOn: $gpuCompatibility)
                Stepper("Prompt guidance: \(guidance, specifier: "%.1f")", value: $guidance, in: 4...10, step: 0.5)
                Picker("Output resolution", selection: $outputSize) {
                    Text("Automatic (model resolution)").tag(OutputSize.automatic)
                    Text("768 px (long edge)").tag(OutputSize.medium)
                    Text("1024 px (long edge)").tag(OutputSize.large)
                }
                Stepper("Steps: \(stepCount)", value: $stepCount, in: 8...40)
            }.disabled(busy)
            Section {
                if busy {
                    VStack(alignment: .leading, spacing: 8) {
                        if case let .denoising(step, total) = stage, !stopping {
                            ProgressView(value: Double(step - 1), total: Double(total))
                        } else {
                            ProgressView()
                        }
                        Text(stopping ? ImageStage.stopping.title : stage.title)
                        Text(started, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Button("Stop", role: .cancel) { cancelGeneration() }
                        .disabled(stopping)
                } else {
                    Button("Generate image") { generate() }
                        .disabled(!ready || removingResult || !installed.contains(style) || copying || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let result {
                Section {
                    Button { showingPreview = true } label: {
                        Image(decorative: result.image, scale: 1).resizable().scaledToFit()
                    }.buttonStyle(.plain).accessibilityLabel(Text("Open full-size image")).id(result.id)
                    Button("Save PNG") { exporting = true }
                    Button("Delete image", role: .destructive) { deleteTarget = result.id }
                        .disabled(busy)
                }.disabled(removingResult)
            }
        }
        .navigationTitle("Image generation")
        .alert("Delete this image?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { target in
            Button("Delete image", role: .destructive) {
                if result?.id == target {
                    removingResult = true
                    Task {
                        defer { removingResult = false }
                        do {
                            try await LastImageStore.shared.remove()
                            showingPreview = false
                            result = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showingPreview) {
            if let result {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    ZoomableImage(image: UIImage(cgImage: result.image))
                    Button { showingPreview = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).padding()
                    }.foregroundStyle(.white).accessibilityLabel(Text("Close preview"))
                }
            }
        }
        .translationTask(translationConfig) { session in
            guard let id = translationID else { return }
            do {
                let positive = try await translated(prompt, with: session)
                let exclusions = try await translated(negative, with: session)
                try Task.checkCancellation()
                guard translationID == id else { return }
                translationID = nil
                translationConfig = nil
                startGeneration(text: positive, exclusions: exclusions)
            } catch {
                guard translationID == id else { return }
                translationID = nil
                translationConfig = nil
                if !(error is CancellationError) { self.error = String(localized: "Prompt translation failed.") + " " + error.localizedDescription }
            }
        }
        .onChange(of: busy && phase == .active, initial: true) { _, active in keepAwake(active) }
        .onDisappear { keepAwake(false) }
        .interactiveDismissDisabled(busy || copying || removingResult)
        .task {
            guard !ready else { return }
            refresh()
            do {
                let saved = try await LastImageStore.shared.restore()
                try Task.checkCancellation()
                result = saved
            } catch is CancellationError { return }
            catch { self.error = error.localizedDescription }
            ready = true
        }
        .onChange(of: phase) { if phase == .background, busy { cancelGeneration() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            if busy {
                cancelGeneration()
                error = String(localized: "Memory is low. Generation was interrupted.")
            }
            Task { await ImageEngine.shared.clearCache() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get()
                let selected = style
                copying = true
                Task {
                    defer { copying = false }
                    do {
                        try await Task.detached(priority: .utility) { try ImageModels.install(folder, style: selected) }.value
                        await ImageEngine.shared.clearCache()
                        refresh()
                    } catch { self.error = error.localizedDescription }
                }
            } catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: result.map { GeneratedPNG(data: $0.png) }, contentType: .png, defaultFilename: "LocalAI.png") {
            if case .failure(let failure) = $0 { error = failure.localizedDescription }
        }
        .confirmationDialog("Remove image model?", isPresented: $deleting) {
            Button("Remove image model", role: .destructive) {
                let selected = style
                copying = true
                Task {
                    defer { copying = false }
                    do {
                        try await Task.detached(priority: .utility) {
                            try FileManager.default.removeItem(at: ImageModels.path(selected))
                        }.value
                        await ImageEngine.shared.clearCache()
                        refresh()
                    } catch { self.error = error.localizedDescription }
                }
            }
        }.problem($error)
    }

    private func keepAwake(_ active: Bool) {
        if active, previousIdleSetting == nil {
            previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else if !active, let previousIdleSetting {
            UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
            self.previousIdleSetting = nil
        }
    }

    private func refresh() {
        installed = Set(ImageStyle.allCases.filter { choice in
            guard let url = try? ImageModels.path(choice) else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        })
    }

    private func cancelGeneration() {
        stopping = true
        translationID = nil
        translationConfig = nil
        job?.cancel()
    }

    private func containsHan(_ text: String) -> Bool {
        text.range(of: #"\p{Han}"#, options: .regularExpression) != nil
    }

    private func translated(_ text: String, with session: TranslationSession) async throws -> String {
        let input = String(text.prefix(2000))
        guard containsHan(input) else { return input }
        return try await session.translate(input).targetText
    }

    private func generate() {
        guard ready, !busy, !removingResult else { return }
        input = nil
        guard seed.isEmpty || UInt32(seed) != nil else {
            error = Failure("Enter a valid unsigned 32-bit seed.").localizedDescription
            return
        }
        started = Date()
        stopping = false
        if autoTranslate && (containsHan(prompt) || containsHan(negative)) {
            stage = .translating
            translationID = UUID()
            translationConfig = .init(source: Locale.Language(identifier: "zh-Hans"), target: Locale.Language(identifier: "en"))
            return
        }
        startGeneration(text: String(prompt.prefix(2000)), exclusions: String(negative.prefix(2000)))
    }

    private func startGeneration(text: String, exclusions: String) {
        let selected = style
        let size = outputSize
        let steps = stepCount
        let scale = Float(guidance)
        let randomSeed = UInt32(seed) ?? .random(in: .min ... .max)
        let useGPU = gpuCompatibility
        stage = .preparing
        job = Task {
            defer { input = nil; job = nil }
            await Engine.shared.unload()
            do {
                try Task.checkCancellation()
                let result = try await ImageEngine.shared.generate(style: selected, prompt: text, negative: exclusions, steps: steps, size: size, guidance: scale, seed: randomSeed, gpu: useGPU) { update in
                    Task { @MainActor in if job != nil { stage = update } }
                }
                do { try await LastImageStore.shared.save(result) }
                catch { self.error = String(localized: "Could not keep this image for next time.") + " " + error.localizedDescription }
                self.result = result
                revealID = result.id
            } catch is CancellationError {
                return
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> ImageScrollView { ImageScrollView(image: image) }
    func updateUIView(_ view: ImageScrollView, context: Context) {}
}

private final class ImageScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView
    private var previousSize = CGSize.zero

    init(image: UIImage) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        addSubview(picture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        if size != previousSize, size.width > 0, size.height > 0, let original = picture.image?.size {
            previousSize = size
            let fit = min(size.width / original.width, size.height / original.height)
            maximumZoomScale = 4
            setZoomScale(1, animated: false)
            picture.frame = CGRect(origin: .zero, size: CGSize(width: original.width * fit, height: original.height * fit))
            contentSize = picture.bounds.size
        }
        let x = max(0, (size.width - contentSize.width) / 2)
        let y = max(0, (size.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1 { setZoomScale(1, animated: true); return }
        let point = tap.location(in: picture)
        let size = CGSize(width: bounds.width / 2, height: bounds.height / 2)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
