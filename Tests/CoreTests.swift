import XCTest
import SwiftData

final class CoreTests: XCTestCase {
    func testRecallAndConsentCandidate() {
        XCTAssertEqual(Recall.matches("我的咖啡口味", memories: ["我喜欢黑咖啡","I play piano"]), ["我喜欢黑咖啡"])
        XCTAssertEqual(Recall.matches("astronomy", memories: ["I play piano"]), [])
        XCTAssertEqual(Recall.candidate("I prefer espresso. Today is Monday."), "I prefer espresso")
        XCTAssertNil(Recall.candidate("What is espresso?"))
    }

    func testSearchPlanningAndLimits() {
        XCTAssertTrue(Search.recent("今天的天气")); XCTAssertTrue(Search.recent("latest price"))
        XCTAssertFalse(Search.recent("Explain recursion"))
        XCTAssertEqual(Search.query("请帮我查一下今天的天气"), "今天的天气")
        XCTAssertEqual(Search.query("Please look up lunar eclipses"), "lunar eclipses")
        XCTAssertLessThanOrEqual(Search.query(String(repeating: "天气", count: 300)).count, 180)
        XCTAssertNil(Search.safeURL("file:///private/tmp/test"))
        XCTAssertNil(Search.safeURL("https://key@example.com"))
        XCTAssertEqual(Search.clean("<script>skip()</script><p>A &amp; B</p>"), "A & B")
    }

    func testSourcesAndFailureRecovery() async throws {
        struct Fixture: SearchProvider {
            var results: [Source]
            func search(_ query: String) async throws -> [Source] { results }
        }
        do {
            _ = try await Search.retrieve("fixture", provider: Fixture(results: []))
            XCTFail("Empty results should fail")
        } catch { XCTAssertTrue(error is Failure) }
        let url = try XCTUnwrap(URL(string: "https://example.org/article"))
        let hit = Source(title: "Fixture", url: url, excerpt: "Test snippet")
        let links = try await Search.retrieve("fixture", provider: Fixture(results: [hit, hit]))
        XCTAssertEqual(links, [hit])
        XCTAssertFalse(try XCTUnwrap(links.first).bodyRead)
    }

    @MainActor func testPersistentStoreReopens() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let schema = Schema([Conversation.self, Preferences.self, MemoryItem.self])
        let config = ModelConfiguration(schema: schema, url: dir.appendingPathComponent("test.store"), cloudKitDatabase: .none)
        let turns = [Turn(role: "user", text: "Local test"), Turn(role: "assistant", text: "Saved")]
        do {
            let container = try ModelContainer(for: schema, configurations: config)
            let chat = Conversation(title: "Fixture")
            try chat.write(turns)
            container.mainContext.insert(chat)
            container.mainContext.insert(MemoryItem("Test preference", enabled: false))
            container.mainContext.insert(Preferences())
            try container.mainContext.save()
        }
        let reopened = try ModelContainer(for: schema, configurations: config)
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<Conversation>()).first?.read(), turns)
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<Preferences>()).first?.mode, "off")
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<MemoryItem>()).first?.enabled, false)
    }

    func testInvalidImportLeavesNoModel() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.bin")
        try Data(repeating: 7, count: 100).write(to: source)
        XCTAssertThrowsError(try Library.install(source, name: "broken.gguf", into: dir))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["source.bin"])
    }

    func testModelIntegrityAndAtomicInstall() throws {
        guard let file = ProcessInfo.processInfo.environment["TEST_GGUF"] else { throw XCTSkip("Supply a GGUF file to test model import.") }
        let source = URL(fileURLWithPath: file)
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try Library.install(source, name: "test.gguf", digest: String(repeating: "0", count: 64), into: dir))
        let url = try Library.install(source, name: "test.gguf", into: dir)
        XCTAssertThrowsError(try Library.install(source, name: "test.gguf", into: dir))
        XCTAssertEqual(try Library.size(url), try Library.size(source))
        let handle = try FileHandle(forUpdating: url)
        try handle.truncate(atOffset: UInt64(try Library.size(source) - 8192))
        try handle.close()
        XCTAssertThrowsError(try Library.install(url, name: "truncated.gguf", into: dir))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["test.gguf"])
    }

    func testCancellationDuringInference() async throws {
        guard let file = ProcessInfo.processInfo.environment["TEST_GGUF"] else { throw XCTSkip("Supply a GGUF file to test generation cancellation.") }
        let url = URL(fileURLWithPath: file)
        let engine = Engine.shared
        let work = Task {
            try await engine.generate(url: url, turns: [Turn(role: "user", text: "Tell a long story.")], settings: Sampling()) { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { _ = try await work.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        await engine.unload()
    }

    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
