import Foundation
import SwiftData

@Model final class Conversation {
    var title: String
    var modified = Date()
    var transcript = Data("[]".utf8)
    init(title: String) { self.title = title }
    func read() throws -> [Turn] { try JSONDecoder().decode([Turn].self, from: transcript) }
    func write(_ turns: [Turn]) throws { transcript = try JSONEncoder().encode(turns); modified = Date() }
}

@Model final class Preferences {
    var selected = ""
    var system = "Use evidence, distinguish facts from interpretations, explain credible differing views and uncertainty. Answer in the user's language."
    var context = 8192
    var maximum = 4096
    var topK = 40
    var temperature = 0.7
    var topP = 0.9
    var penalty = 1.1
    var idleMinutes = 3
    var mode = "off"
    var provider = "public"
    var endpoint = ""
    var useMemory = true
    init() {}
    var sampling: Sampling {
        Sampling(context: context, maximum: maximum, topK: topK, topP: topP, temperature: temperature, penalty: penalty)
    }
}

@Model final class MemoryItem {
    var text: String
    var enabled: Bool
    init(_ text: String, enabled: Bool = true) { self.text = text; self.enabled = enabled }
}
struct MemoryBackup: Codable {
    var text: String
    var enabled: Bool
}
enum Recall {
    static func terms(_ text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        var result = Set<String>()
        for word in words {
            if word.allSatisfy(\.isASCII) {
                if word.count > 2 && !["the","and","for","what","with","my"].contains(String(word)) { result.insert(String(word)) }
            } else {
                for (a,b) in zip(word, word.dropFirst()) { result.insert(String(a) + String(b)) }
            }
        }
        return result
    }
    static func matches(_ query: String, memories: [String]) -> [String] {
        let keys = terms(query)
        return memories.map { ($0, terms($0).intersection(keys).count) }.filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }.prefix(3).map { String(decoding: $0.0.utf8.prefix(160), as: UTF8.self) }
    }
    static func candidate(_ text: String) -> String? {
        text.components(separatedBy: CharacterSet(charactersIn: ".!?\n。！？")).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { s in s.count <= 200 && ["i prefer ","my name is ","remember that ","我喜欢","我偏好","请记住","我叫"].contains { s.lowercased().hasPrefix($0) } }
    }
}
