import Foundation
import llama
import Metal

struct Turn: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var role: String
    var text: String
    var sources: [Source] = []
    var reachedLimit: Bool?
}

struct Source: Codable, Equatable, Sendable, Identifiable {
    var title: String
    var url: URL
    var excerpt: String
    var date: String?
    var bodyRead = false
    var id: URL { url }
}

struct Sampling: Codable, Sendable {
    var context = 8192
    var maximum = 4096
    var topK = 40
    var topP = 0.9
    var temperature = 0.7
    var penalty = 1.1
}

struct Failure: LocalizedError {
    let message: String
    init(_ key: String) { message = NSLocalizedString(key, comment: "") }
    var errorDescription: String? { message }
}

struct Metrics: Sendable {
    var load = 0.0
    var first = 0.0
    var input = 0
    var output = 0
    var reachedLimit = false
    var speed = 0.0
    var gpu = false
}

private struct ModelLoadFailure: LocalizedError { let errorDescription: String? }

private final class ModelLoadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var capturing = false

    func begin() {
        lock.withLock {
            lines.removeAll()
            capturing = true
        }
    }

    func append(_ line: String) {
        lock.withLock {
            guard capturing else { return }
            lines.append(String(line.prefix(600)))
            if lines.count > 8 { lines.removeFirst() }
        }
    }

    func finish() -> [String] {
        lock.withLock {
            capturing = false
            return lines
        }
    }
}

actor Engine {
    static let shared = Engine()
    private static let loadLog = ModelLoadLog()
    private static let backend: Void = {
        llama_log_set({ level, message, _ in
            if level == GGML_LOG_LEVEL_ERROR, let message {
                Engine.loadLog.append(String(cString: message))
            }
        }, nil)
        llama_backend_init()
    }()
    private var model: OpaquePointer?
    private var path: String?
    private var loadTime = 0.0
    private var gpu = false
    private func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    func unload() {
        if let model { llama_model_free(model) }
        model = nil
        path = nil
    }

    private func load(_ url: URL, metal: Bool) throws -> OpaquePointer {
        if path == url.path, let model, metal || !gpu { return model }
        unload()
        _ = Self.backend
        let start = clock()
        var p = llama_model_default_params()
        p.n_gpu_layers = metal ? 99 : 0
        // An explicitly empty device list also keeps context creation off Metal.
        var endOfDevices: ggml_backend_dev_t? = nil
        Self.loadLog.begin()
        let loaded = withUnsafeMutablePointer(to: &endOfDevices) { devices in
            if !metal { p.devices = devices }
            return llama_model_load_from_file(url.path, p)
        }
        let errors = Self.loadLog.finish()
        guard let m = loaded else {
            if metal { return try load(url, metal: false) }
            let summary = NSLocalizedString("Cannot load this GGUF model.", comment: "")
            let details = errors.map { $0.replacingOccurrences(of: url.path, with: url.lastPathComponent)
                .trimmingCharacters(in: .whitespacesAndNewlines) }
            throw ModelLoadFailure(errorDescription: ([summary, url.lastPathComponent] + details).joined(separator: "\n"))
        }
        model = m
        path = url.path
        gpu = metal && llama_supports_gpu_offload()
        loadTime = clock() - start
        return m
    }

    private func prompt(_ turns: [Turn], template: UnsafePointer<CChar>) throws -> [CChar] {
        var storage = [UnsafeMutablePointer<CChar>]()
        defer { storage.forEach { free($0) } }
        func duplicate(_ text: String) throws -> UnsafePointer<CChar> {
            guard let ptr = strdup(text) else { throw Failure("Insufficient memory.") }
            storage.append(ptr)
            return UnsafePointer(ptr)
        }
        let messages = try turns.map {
            try llama_chat_message(role: duplicate($0.role), content: duplicate($0.text))
        }
        let n = llama_chat_apply_template(template, messages, messages.count, true, nil, 0)
        guard n > 0, n < 4_000_000 else { throw Failure("Unsupported chat template or oversized conversation.") }
        var chars = [CChar](repeating: 0, count: Int(n) + 1)
        guard llama_chat_apply_template(template, messages, messages.count, true, &chars, n + 1) == n else {
            throw Failure("Unable to format conversation.")
        }
        return chars
    }

    func generate(url: URL, turns: [Turn], settings: Sampling,
                  update: @Sendable (String, Metrics) -> Void) throws -> Metrics {
        try Task.checkCancellation()
        let start = clock()
        var m = try load(url, metal: MTLCreateSystemDefaultDevice() != nil)
        var p = llama_context_default_params()
        let limit = min(max(256, settings.context), 32768, Int(llama_model_n_ctx_train(m)))
        guard limit >= 128 else { throw Failure("Model context is too small.") }
        p.n_ctx = UInt32(limit)
        p.n_batch = 128
        p.n_ubatch = 128
        p.n_threads = 4
        p.n_threads_batch = 4
        var context = llama_init_from_model(m, p)
        if context == nil && gpu {
            m = try load(url, metal: false)
            context = llama_init_from_model(m, p)
        }
        guard let ctx = context else { throw Failure("Unable to allocate context. Reduce context length.") }
        defer { llama_free(ctx) }
        guard let vocab = llama_model_get_vocab(m) else {
            throw Failure("This model needs a supported embedded chat template.")
        }
        var maximum = min(max(1, settings.maximum), 8192)
        var history = turns
        var tokens = [llama_token]()
        while true {
            try Task.checkCancellation()
            let chars: [CChar]
            if let template = llama_model_chat_template(m, nil) {
                chars = try prompt(history, template: template)
            } else {
                let transcript = history.map { $0.role + ": " + $0.text }.joined(separator: "\n")
                chars = Array((transcript + "\nassistant: ").utf8CString)
            }
            let bytes = Int32(chars.count - 1)
            let needed = -llama_tokenize(vocab, chars, bytes, nil, 0, true, true)
            guard needed > 0 else { throw Failure("Tokenizer failed.") }
            if needed <= limit - maximum || (history.count < 4 && needed < limit) {
                maximum = min(maximum, limit - Int(needed))
                tokens = .init(repeating: 0, count: Int(needed))
                guard llama_tokenize(vocab, chars, bytes, &tokens, needed, true, true) == needed else {
                    throw Failure("Tokenizer failed.")
                }
                break
            }
            guard history.count >= 4 else { throw Failure("Message exceeds context. Shorten it or increase context length.") }
            history.removeSubrange(1...2)
        }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw Failure("Sampler unavailable.") }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(64, Float(settings.penalty), 0, 0))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(Int32(settings.topK)))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(Float(settings.topP), 1))
        if settings.temperature <= 0 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(Float(settings.temperature)))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0..<UInt32.max)))
        }
        try tokens.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { throw Failure("Empty prompt.") }
            for i in stride(from: 0, to: buf.count, by: 128) {
                try Task.checkCancellation()
                guard llama_decode(ctx, llama_batch_get_one(base + i, Int32(min(128, buf.count - i)))) == 0 else { throw Failure("Prompt evaluation failed.") }
            }
        }
        var stats = Metrics(load: loadTime, input: tokens.count, gpu: gpu)
        var pending = [UInt8]()
        var accumulated = ""
        var sent = start
        for _ in 0..<maximum {
            try Task.checkCancellation()
            var token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var bytes = [CChar](repeating: 0, count: 128)
            var n = llama_token_to_piece(vocab, token, &bytes, 128, 0, false)
            if n < 0 {
                bytes = .init(repeating: 0, count: Int(-n))
                n = llama_token_to_piece(vocab, token, &bytes, -n, 0, false)
            }
            guard n >= 0 else { throw Failure("Token decoding failed.") }
            pending.append(contentsOf: bytes.prefix(Int(n)).map(UInt8.init(bitPattern:)))
            if let piece = String(bytes: pending, encoding: .utf8) {
                accumulated += piece
                pending.removeAll(keepingCapacity: true)
            }
            stats.output += 1
            if stats.output == 1 { stats.first = clock() - start }
            let elapsed = clock() - start - stats.first
            if elapsed > 0 { stats.speed = Double(stats.output - 1) / elapsed }
            if stats.output == 1 || clock() - sent >= 0.09 {
                update(accumulated, stats)
                sent = clock()
            }
            guard llama_decode(ctx, llama_batch_get_one(&token, 1)) == 0 else { throw Failure("Generation failed.") }
        }
        stats.reachedLimit = stats.output == maximum
        accumulated += String(decoding: pending, as: UTF8.self)
        update(accumulated, stats)
        return stats
    }
}
