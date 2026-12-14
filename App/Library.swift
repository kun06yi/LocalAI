import Foundation
import CryptoKit
import Observation
import llama

enum Library {
    static let maximum: Int64 = 3_500_000_000
    static let fm = FileManager.default
    static func directory() throws -> URL {
        let root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var dir = root.appendingPathComponent("Models", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir
    }
    static func size(_ url: URL) throws -> Int64 {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard let length = attrs[.size] as? NSNumber else { throw Failure("Unsupported size or insufficient disk space.") }
        return length.int64Value
    }
    static func free(_ url: URL) throws -> Int64 {
        if let bytes = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, bytes > 0 { return bytes }
        let attributes = try fm.attributesOfFileSystem(forPath: url.path)
        guard let free = attributes[.systemFreeSize] as? NSNumber else { throw Failure("Insufficient disk space.") }
        return free.int64Value
    }
    static func files() throws -> [URL] {
        try fm.contentsOfDirectory(at: directory(), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "gguf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    static func install(_ source: URL, name: String, digest: String? = nil, into target: URL? = nil) throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let dir = try target ?? directory()
        let count = try size(source)
        guard count > 24, count <= maximum, try free(dir) > count + 64_000_000 else { throw Failure("Unsupported size or insufficient disk space.") }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: 24) ?? Data()
        guard header.count == 24, header.prefix(4) == Data([71,71,85,70]), [2,3].contains(header[4]), header[5..<8] == Data(repeating: 0, count: 3) else { throw Failure("Expected a GGUF v2 or v3 file.") }
        try input.seek(toOffset: 0)
        let temp = dir.appendingPathComponent(".\(UUID()).partial")
        defer { try? fm.removeItem(at: temp) }
        guard fm.createFile(atPath: temp.path, contents: nil) else { throw Failure("Cannot create temporary file.") }
        let out = try FileHandle(forWritingTo: temp)
        var hash = SHA256()
        var copied: Int64 = 0
        do {
            while let data = try input.read(upToCount: 2 << 20), !data.isEmpty {
                try Task.checkCancellation()
                copied += Int64(data.count)
                guard copied <= count else { throw Failure("Truncated tensor data.") }
                if digest != nil { hash.update(data: data) }
                try out.write(contentsOf: data)
            }
            guard copied == count else { throw Failure("Truncated tensor data.") }
            try out.close()
        } catch { try? out.close(); throw error }
        if let digest, hash.finalize().map({ String(format: "%02x", $0) }).joined() != digest.lowercased() {
            throw Failure("SHA-256 mismatch.")
        }
        try GGUFHeader.validate(temp)
        var params = gguf_init_params()
        params.no_alloc = true
        guard let gguf = gguf_init_from_file(temp.path, params) else { throw Failure("Damaged GGUF metadata.") }
        defer { gguf_free(gguf) }
        guard gguf_get_n_tensors(gguf) > 0, gguf_find_key(gguf, "general.architecture") >= 0 else { throw Failure("Missing model architecture or tensors.") }
        let dataOffset = gguf_get_data_offset(gguf)
        guard dataOffset >= 0, dataOffset <= count else { throw Failure("Truncated tensor data.") }
        for i in 0..<gguf_get_n_tensors(gguf) {
            let offset = gguf_get_tensor_offset(gguf, i)
            let length = gguf_get_tensor_size(gguf, i)
            guard offset >= 0, length > 0, offset <= count - Int64(dataOffset),
                  length <= count - Int64(dataOffset) - Int64(offset) else { throw Failure("Truncated tensor data.") }
        }
        let filename = (name as NSString).lastPathComponent
        guard !filename.hasPrefix("."), filename.lowercased().hasSuffix(".gguf"), filename.utf8.count <= 240 else { throw Failure("Choose a GGUF filename.") }
        let dest = dir.appendingPathComponent(filename)
        try fm.moveItem(at: temp, to: dest)
        return dest
    }
}

struct TransferSpec: Codable, Equatable {
    var url: URL
    var hash: String
}

@MainActor @Observable final class Transfer: NSObject, URLSessionDownloadDelegate {
    var fraction = 0.0
    var rate = 0.0
    var active = false
    var verifying = false
    var note = ""
    var revision = 0
    private var started = Date()
    private var initialBytes: Int64?
    private var budget: Int64 = 0
    private var task: URLSessionDownloadTask?
    private var spec: TransferSpec?
    private var resume: Data?
    @ObservationIgnored private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()
    func start(_ raw: String, hash: String) {
        guard !active else { return }
        do {
            guard let url = URL(string: raw), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
                  url.pathExtension.lowercased() == "gguf", hash.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else {
                throw Failure("Enter a direct HTTPS GGUF URL and its published SHA-256.")
            }
            let next = TransferSpec(url: url, hash: hash.lowercased())
            budget = min(Library.maximum, (try Library.free(Library.directory()) - 64_000_000) / 2)
            guard budget > 0 else { throw Failure("Insufficient disk space.") }
            let job: URLSessionDownloadTask
            if spec == next, let resume { job = session.downloadTask(withResumeData: resume) }
            else { job = session.downloadTask(with: url) }
            resume = nil
            spec = next
            task = job
            started = Date()
            initialBytes = nil
            active = true
            fraction = 0
            rate = 0
            note = ""
            job.resume()
        } catch { note = error.localizedDescription }
    }
    func cancel() {
        let paused = spec
        task?.cancel(byProducingResumeData: { data in
            Task { @MainActor in if self.spec == paused, let data { self.resume = data } }
        })
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        MainActor.assumeIsolated {
            guard task == downloadTask else { return }
            guard total <= budget, expected <= budget else {
                note = Failure("Download exceeds disk or size limit.").localizedDescription
                downloadTask.cancel()
                return
            }
            if initialBytes == nil { initialBytes = total - bytesWritten }
            fraction = expected > 0 ? Double(total) / Double(expected) : 0
            rate = Double(total - (initialBytes ?? 0)) / max(0.01, Date().timeIntervalSince(started))
        }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let spec, task == downloadTask else { return }
            task = nil
            verifying = true
            do {
                guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw Failure("Download HTTP error.") }
                let held = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: location, to: held)
                Task {
                    defer { active = false; verifying = false }
                    do {
                        _ = try await Task.detached {
                            defer { try? FileManager.default.removeItem(at: held) }
                            return try Library.install(held, name: spec.url.lastPathComponent, digest: spec.hash)
                        }.value
                        revision += 1
                    } catch { note = error.localizedDescription }
                }
            } catch { active = false; verifying = false; note = error.localizedDescription }
        }
    }
    nonisolated func urlSession(_ session: URLSession, task job: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard job == task, let error else { return }
            resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            active = false
            task = nil
            if note.isEmpty { note = error.localizedDescription }
        }
    }
}
