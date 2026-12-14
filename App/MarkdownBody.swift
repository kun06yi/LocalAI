import SwiftUI

/// Keep prose native so selection, Dynamic Type and system link handling work.
struct MarkdownBody: View {
    let content: String
    private struct Block {
        var content: String
        var heading = 0
        var quoted = false
    }
    private var blocks: [Block] {
        var result = [Block]()
        var paragraph = [String]()
        func flush() {
            guard !paragraph.isEmpty else { return }
            result.append(Block(content: paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let hashes = line.prefix(while: { $0 == "#" }).count
            if line.isEmpty { flush() }
            else if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                flush()
                result.append(Block(content: String(line.dropFirst(hashes + 1)), heading: hashes))
            } else if line.hasPrefix("> ") {
                flush()
                result.append(Block(content: String(line.dropFirst(2)), quoted: true))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                paragraph.append("• " + line.dropFirst(2))
            } else { paragraph.append(raw) }
        }
        flush()
        return result
    }

    var body: some View {
        let items = blocks
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                let block = items[index]
                let value = (try? AttributedString(markdown: block.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(block.content)
                HStack(alignment: .top, spacing: 8) {
                    if block.quoted { Rectangle().fill(.tertiary).frame(width: 2) }
                    Text(value)
                        .font(block.heading == 0 ? .body : block.heading == 1 ? .title2.bold() : .headline)
                        .foregroundStyle(block.quoted ? .secondary : .primary)
                        .accessibilityAddTraits(block.heading > 0 ? .isHeader : [])
                }
            }
        }
    }
}
