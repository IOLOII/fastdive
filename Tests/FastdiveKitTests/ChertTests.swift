import Darwin
import Foundation
@testable import FastdiveKit
import Testing

@MainActor
struct ChertTests {
    let project = "11111111-1111-4111-8111-111111111111"

    @Test func readsWhatCameIn() async throws {
        let mock = try await Mock()
        mock.page("/api/v1/shared-messages", """
        {"items":[
          {"id":"c","line_id":"L","direction":"inbound","state":"received","masked_recipient":"+1••••••0132","text":"send it","created_at":"2026-12-23T09:30:00.250Z"},
          {"id":"b","line_id":"L","direction":"outbound","state":"sent","masked_recipient":"+1••••••0132","text":"On it.","created_at":"2026-12-23T09:29:59Z"},
          {"id":"a","line_id":"L","direction":"inbound","state":"received","masked_recipient":"0132","text":"hello","created_at":"2026-12-23T09:29:58+00:00"}
        ]}
        """)
        let chert = Chert(project: project, key: "ftk_x", base: mock.url)
        let texts = try await chert.texts().get()
        #expect(texts.map(\.id) == ["a", "c"])
        #expect(texts.allSatisfy { $0.from == "0132" && $0.line == "L" })
        #expect(abs(texts[1].at.timeIntervalSince(texts[0].at) - 2.25) < 0.01)
        let request = try #require(mock.all.first)
        #expect(request.headers["authorization"] == "Bearer ftk_x")
        #expect(request.headers["x-chert-project-id"] == project)
    }

    @Test func aSecondTryIsTheSameText() async throws {
        let mock = try await Mock([.head(503), .send("{}")], [.head(202), .send("{}")])
        let chert = Chert(project: project, key: "ftk_x", base: mock.url)
        #expect(await chert.send("Done.", to: "+14155550132", on: "L", id: "fastdive-a-1") == nil)
        #expect(mock.requests.count == 2)
        #expect(Set(mock.requests.map { $0.headers["idempotency-key"] }) == ["fastdive-a-1"])
        #expect(mock.requests[1].body["recipient"].string == "+14155550132")
    }

    @Test func aRefusalIsNotRepeated() async throws {
        let mock = try await Mock([.head(402), .send(#"{"error":{"code":"credit_exhausted","message":"No credit.","details":{"next_step":"Open billing."}}}"#)])
        let chert = Chert(project: project, key: "ftk_x", base: mock.url)
        let trouble = await chert.send("Done.", to: "+14155550132", on: "L", id: "fastdive-a-1")
        #expect(trouble?.words == "Open billing." && trouble?.lasts == true)
        #expect(mock.requests.count == 1)
        mock.page("/api/v1/lines", "{}", status: 401)
        guard case .failure(let refused) = await chert.line() else { return #expect(Bool(false)) }
        #expect(refused.lasts)
    }

    @Test func theKeyGoesToChertOnly() async throws {
        let elsewhere = Chert(project: project, key: "ftk_x", base: URL(string: "https://example.com")!)
        #expect(elsewhere.host == "app.chert.dev")
        #expect(!Chert.fits(project: "my project", key: "ftk_x"))
        #expect(!Chert.fits(project: project, key: "sk-x"))
        #expect(Chert.fits(project: project, key: "ftk_x"))
    }

    /// Turning the line off in the middle of a request must not leave anybody waiting.
    @Test(.timeLimit(.minutes(1))) func closingAnswersEverybody() async throws {
        let mock = try await Mock([.head(200), .wait(30), .send("{}")])
        let chert = Chert(project: project, key: "ftk_x", base: mock.url)
        async let trouble = chert.send("Done.", to: "+14155550132", on: "L", id: "fastdive-a-1")
        try await Task.sleep(for: .milliseconds(200))
        chert.close()
        #expect(await trouble != nil)
        guard case .failure = await chert.texts() else { return #expect(Bool(false)) }
        chert.close()
    }

    @Test func numbersNeedACountry() {
        #expect(Chert.number(" +1 (415) 555-0132") == "+14155550132")
        #expect(Chert.number("415 555 0132") == nil)
        #expect(Chert.number("+12") == nil)
    }

    @Test(arguments: ["yes", "Yes please.", "yep", "ok", "Go ahead", "haan", "send it"])
    func isYes(_ text: String) { #expect(Talk.answer(in: text) == true) }

    @Test(arguments: ["no", "No, don’t", "don't send it", "wait", "ok but not now", "nahi"])
    func isNo(_ text: String) { #expect(Talk.answer(in: text) == false) }

    @Test(arguments: ["", "what does it say", "yes and then also open the second one", "open Safari"])
    func isNeither(_ text: String) { #expect(Talk.answer(in: text) == nil) }

    @Test func aWireKeepsMessagesWhole() async throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        let (one, two) = (Wire(ends[0]), Wire(ends[1]))
        var sound = Data(), words: [String] = [], closed = false
        two.onSound = { sound += $0 }
        two.onWord = { words.append($0) }
        two.onClose = { closed = true }
        let sent = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        one.send(word: "ready")
        for start in stride(from: 0, to: sent.count, by: 960) { one.send(sound: sent[start..<min(start + 960, sent.count)]) }
        one.send(word: "rate 16000")
        for _ in 0..<200 where words.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(sound == sent)
        #expect(words == ["ready", "rate 16000"])
        one.close()
        for _ in 0..<200 where !closed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(closed)
    }

    /// A program that Fastdive did not start must not be able to ask for anything.
    @Test func aStrangerCannotComeIn() async throws {
        let path = "/tmp/fastdive-test-\(getpid()).sock"
        var came = 0
        func knock() async throws {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(fd) }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let up = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            #expect(up == 0)
            try await Task.sleep(for: .milliseconds(150))
        }
        let port = Port(path: path)
        var wires: [Wire] = []
        port.onOpen = {
            came += 1
            wires.append($0)
        }
        // This test is no child of that process.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["5"]
        try other.run()
        defer { other.terminate() }
        #expect(port.open(for: other.processIdentifier))
        var info = stat()
        #expect(stat(path, &info) == 0 && info.st_mode & 0o077 == 0)
        try await knock()
        #expect(came == 0)
        #expect(port.open(for: getpid()))
        try await knock()
        #expect(came == 1)
        port.close()
        #expect(stat(path, &info) != 0)
    }
}
