import Foundation

/// Bound the metadata that the native GGUF reader will allocate before it opens the file.
enum GGUFHeader {
    static func validate(_ file: URL) throws {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        try data.withUnsafeBytes { raw in
            var offset = 0
            let metadataLimit = min(raw.count, 96 << 20)
            let invalid = Failure("Damaged GGUF metadata.")
            func take(_ n: Int) throws -> Int {
                guard n >= 0, offset <= metadataLimit, n <= metadataLimit - offset else { throw invalid }
                let start = offset
                offset += n
                return start
            }
            func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
                let start = try take(MemoryLayout<T>.size)
                return T(littleEndian: raw.loadUnaligned(fromByteOffset: start, as: T.self))
            }
            func count(_ max: Int) throws -> Int {
                let n = try number(UInt64.self)
                guard n <= UInt64(max) else { throw invalid }
                return Int(n)
            }
            func stringRange(limit: Int) throws -> Range<Int> {
                let n = try count(limit)
                let start = try take(n)
                return start..<offset
            }
            guard try number(UInt32.self) == 0x46554747, try [2, 3].contains(number(UInt32.self)) else { throw invalid }
            let tensors = try count(16_384)
            let fields = try count(8192)
            guard tensors > 0, fields > 0 else { throw invalid }
            let widths: [UInt32: Int] = [0:1, 1:1, 2:2, 3:2, 4:4, 5:4, 6:4, 7:1, 10:8, 11:8, 12:8]
            for _ in 0..<fields {
                let name = try stringRange(limit: 1024)
                guard !name.isEmpty else { throw invalid }
                let key = String(decoding: raw[name], as: UTF8.self)
                var kind = try number(UInt32.self)
                if key == "general.alignment", kind != 4 { throw invalid }
                if key == "general.architecture", kind != 8 { throw invalid }
                var elements = 1
                if kind == 9 {
                    kind = try number(UInt32.self)
                    elements = try count(1_000_000)
                }
                if kind == 8 {
                    for _ in 0..<elements { _ = try stringRange(limit: 4 << 20) }
                } else if let width = widths[kind] {
                    _ = try take(width * elements)
                } else { throw invalid }
            }
            for _ in 0..<tensors {
                let name = try stringRange(limit: 63)
                let dimensions = try number(UInt32.self)
                guard !name.isEmpty, (1...4).contains(dimensions) else { throw invalid }
                var elements: UInt64 = 1
                for _ in 0..<dimensions {
                    let dimension = try number(UInt64.self)
                    guard dimension > 0, dimension <= UInt64(Int64.max) / elements else { throw invalid }
                    elements *= dimension
                }
                _ = try number(UInt32.self)
                guard try number(UInt64.self) < UInt64(raw.count) else { throw invalid }
            }
        }
    }
}
