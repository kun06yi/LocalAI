import Foundation

private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func receive(_ text: String, _: Metrics) { lock.withLock { value = text } }
    func text() -> String { lock.withLock { value } }
}

@main struct EngineSmoke {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { throw Failure("Pass a GGUF file.") }
        var settings = Sampling()
        settings.maximum = 32
        settings.temperature = 0
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        var turns = [Turn(role: "system", text: "Answer briefly."), Turn(role: "user", text: "What is two plus two?")]
        for round in 1...2 {
            let output = Output()
            let metrics = try await Engine.shared.generate(url: url, turns: turns, settings: settings) { text, stats in
                output.receive(text, stats)
            }
            let answer = output.text()
            guard !answer.isEmpty, metrics.output > 0, metrics.input > 0 else { throw Failure("Expected generated text.") }
            print("Round", round, "input", metrics.input, "output", metrics.output, metrics.gpu ? "Metal" : "CPU", answer)
            turns.append(Turn(role: "assistant", text: answer))
            turns.append(Turn(role: "user", text: "Now double the result."))
        }
        await Engine.shared.unload()
        print("PASS two real generations")
    }
}
