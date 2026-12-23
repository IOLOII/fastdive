import CryptoKit
@testable import FastdiveKit
import Foundation
import Network
import Testing

/// Waits until something is so, for some seconds.
@MainActor
private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
    let last = Date() + seconds
    while !so() {
        if Date() > last { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// A model that hums. Each sentence is a tenth of a second of silence, three pieces of sound and
/// half a second of silence, as from the model.
private final class Chorus: Vocal, @unchecked Sendable {
    /// The time between two pieces, in seconds.
    let pace: Double
    private let lock = NSLock()
    private var all: [String] = []
    private var (made, ended) = (0, 0)
    var texts: [String] { lock.withLock { all } }
    /// How many pieces somebody took, and how many sentences were made to their end.
    var counts: (pieces: Int, whole: Int) { lock.withLock { (made, ended) } }

    init(pace: Double = 0) { self.pace = pace }

    func sound(of reading: Reading, voice: String) async throws -> any AsyncSequence<[Float], any Error> {
        let loud: Float = lock.withLock {
            all.append(reading.text)
            return Float(all.count) / 10
        }
        if reading.text == "Bad." { throw Trouble.odd("bad") }
        let pieces = [[Float](repeating: 0.0001, count: 2400)] + Array(repeating: [Float](repeating: loud, count: 1920), count: 3) + [[Float](repeating: 0.0001, count: 12000)]
        var i = 0
        return AsyncThrowingStream(unfolding: { [self] in
            if pace > 0, i > 0 { try await Task.sleep(for: .seconds(pace)) }
            guard i < pieces.count else {
                lock.withLock { ended += 1 }
                return nil
            }
            defer { i += 1 }
            lock.withLock { made += 1 }
            return pieces[i]
        })
    }
}

/// A place on this Mac to get files from. It can send the rest of one, and can hang up early.
private final class Shelf: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "shelf")
    private let listener: NWListener
    private var files: [String: Data] = [:]
    private var asked: [String] = []
    private var left = Int.max
    private let sendsRest: Bool
    /// The files that somebody asked for, with the first byte.
    var asks: [String] { lock.withLock { asked } }
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/pack")! }

    init(sendsRest: Bool = true) async throws {
        self.sendsRest = sendsRest
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: queue)
            take(connection)
        }
        await withCheckedContinuation { up in
            listener.stateUpdateHandler = { if case .ready = $0 { up.resume() } }
            listener.start(queue: queue)
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    func put(_ name: String, _ data: Data) { lock.withLock { files[name] = data } }
    /// Hangs up after so many bytes, once.
    func hangUp(after bytes: Int) { lock.withLock { left = bytes } }

    private func take(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, _, _ in
            guard let self, let data else { return connection.cancel() }
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
            let name = String(lines[0].split(separator: " ")[1].dropFirst("/pack/".count))
            let from = lines.first { $0.lowercased().hasPrefix("range:") }.flatMap { Int($0.split(separator: "=")[1].dropLast()) } ?? 0
            let (file, most) = lock.withLock {
                self.asked.append("\(name) \(from)")
                defer { self.left = .max }
                return (self.files[name], self.left)
            }
            let body = file?.dropFirst(sendsRest ? from : 0) ?? Data()
            let head = "HTTP/1.1 \(file == nil ? 404 : from > 0 && sendsRest ? 206 : 200) X\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + body.prefix(most), completion: .contentProcessed { _ in
                // What was sent arrives before the line goes dead.
                self.queue.asyncAfter(deadline: .now() + 0.2) { connection.cancel() }
            })
        }
    }
}

/// Settings that nobody keeps.
private final class Memory: UserDefaults, @unchecked Sendable {
    private var all: [String: Bool] = [:]
    override func bool(forKey name: String) -> Bool { all[name] ?? false }
    override func set(_ value: Bool, forKey name: String) { all[name] = value }
}

@MainActor
@Suite(.serialized)
struct NaturalTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "fastdive-\(UUID().uuidString)")
    private let settings = Memory()
    private let one = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }), two = Data("small".utf8)

    private func file(_ name: String, _ data: Data) -> Pack.File { .init(name, data.count, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()) }
    private func pack(_ source: URL) -> Pack { Pack([file("deep/one", one), file("two", two)], from: source, in: home, name: "voice", settings: settings) }
    private var here: Pack { Pack([], from: URL(string: "http://127.0.0.1:9")!, in: home, name: "voice", settings: settings) }
    private func names() -> [String] { (FileManager.default.enumerator(atPath: home.path)?.allObjects as? [String] ?? []).sorted() }

    /// What a narrator lets somebody hear.
    private final class Heard {
        var sound: [Int: [Float]] = [:]
        var whole: [Int] = []
        /// The loudest sample tells which sentence it was.
        func loud(_ n: Int) -> Float { sound[n]?.max() ?? 0 }
    }

    private func narrator(_ natural: Natural) -> (Narrator, Heard) {
        let heard = Heard()
        let narrator = Narrator(ahead: { _ in 0 }) { n, piece in
            if piece.isEmpty { heard.whole.append(n) } else { heard.sound[n, default: []] += piece }
        }
        narrator.voice = NaturalSpeaker(natural, voice: "x")
        return (narrator, heard)
    }

    // MARK: Speaking

    @Test func sentencesComeInOrderWithABreathBetweenThem() async {
        let chorus = Chorus(), natural = Natural(here) { _ in chorus }
        let (narrator, heard) = narrator(natural)
        // It says something that nobody hears, so that the first real words come faster.
        #expect(await soon { natural.ready } && chorus.texts == ["Okay."])
        for (n, text) in ["Sure, it is here.", "It is new,", "और यह ठीक है।"].enumerated() { narrator.say(text, n) }
        #expect(await soon { heard.whole == [0, 1, 2] } && narrator.trouble == nil && !narrator.missed)
        #expect(chorus.texts.dropFirst() == ["Sure, it is here.", "It is new,", "और यह ठीक है।"])
        #expect([0, 1, 2].map(heard.loud) == [0.2, 0.3, 0.4])
        // The silence before the first word is gone but for a fiftieth of a second, and most of that after the last.
        let starts = [0, 1, 2].map { n in heard.sound[n]!.firstIndex { $0 > 0.1 }! }
        #expect(starts == [480, 480 + 7200, 480 + 2880] && heard.sound[0]!.count == 480 + 5760 + 960)
    }

    @Test func soundComesBeforeTheSentenceIsWholeAndStopsAtOnce() async {
        let chorus = Chorus(pace: 0.05), natural = Natural(here) { _ in chorus }
        let speaker = NaturalSpeaker(natural, voice: "x")
        #expect(await soon { natural.ready })
        let before = chorus.counts
        var (sound, ends, next) = (0, 0, false)
        let stop = speaker.speak("One.", first: true, sound: { sound += $0.count }, end: { _ in ends += 1 })
        _ = speaker.speak("Two.", first: false, sound: { _ in }, end: { next = $0 == nil })
        #expect(await soon { sound > 0 } && ends == 0 && chorus.counts.whole == before.whole)
        stop()
        let heard = sound
        #expect(await soon { next } && sound == heard && ends == 0)
        // Only the second sentence was made to its end.
        #expect(chorus.counts.whole == before.whole + 1)
    }

    @Test func itSpeaksAsSoonAsTheVoiceIsHere() async throws {
        let shelf = try await Shelf()
        let chorus = Chorus(), natural = Natural(pack(shelf.url)) { _ in
            try await Task.sleep(for: .seconds(0.3))
            return chorus
        }
        let (narrator, heard) = narrator(natural)
        narrator.say("It is done.", 0)
        #expect(await soon(0.5) { heard.whole == [0] } && heard.sound.isEmpty && narrator.trouble == .absent && narrator.missed)
        shelf.put("deep/one", one)
        shelf.put("two", two)
        natural.pack.start()
        #expect(await soon { natural.pack.state == .here })
        // It loads by itself now, and the next answer waits for that.
        narrator.stop()
        heard.whole = []
        narrator.say("It is done.", 0)
        #expect(!natural.ready)
        #expect(await soon { heard.whole == [0] } && heard.loud(0) > 0 && narrator.trouble == nil && !narrator.missed)
        try FileManager.default.removeItem(at: home)
    }

    @Test func aModelThatFailsIsSilent() async {
        let natural = Natural(here) { _ in Chorus() }
        let (narrator, heard) = narrator(natural)
        #expect(await soon { natural.ready })
        for (n, text) in ["Fine.", "Bad.", "More."].enumerated() { narrator.say(text, n) }
        #expect(await soon { heard.whole.count == 3 } && heard.loud(0) > 0 && heard.sound[1] == nil && narrator.trouble == .odd("bad"))
        // One that does not load is no reason to get the files again, when they are good.
        let never = Natural(here) { _ in throw Trouble.odd("no") }
        never.wake(for: "x")
        #expect(await soon { never.broken } && !never.ready)
    }

    @Test func itsMemoryIsFreeAfterAWhileWithoutWords() async {
        weak var model: Chorus?
        let natural = Natural(here, rest: 0.4) { _ in
            let new = Chorus()
            await MainActor.run { model = new }
            return new
        }
        let speaker = NaturalSpeaker(natural, voice: "x")
        #expect(await soon { natural.ready } && model != nil)
        try? await Task.sleep(for: .milliseconds(250))
        // It is needed again, so it stays.
        speaker.warm()
        try? await Task.sleep(for: .milliseconds(250))
        #expect(natural.ready)
        #expect(await soon { !natural.ready && model == nil })
        // Now it is back in a moment, and an answer waits for it.
        var sound = 0
        _ = speaker.speak("It is done.", first: true, sound: { sound += $0.count }, end: { _ in })
        #expect(await soon { sound > 0 })
    }

    // MARK: Languages

    private func language(_ text: String, _ mine: [String] = ["en-IN", "hi-IN"], india: Bool = true) -> String? { Reading(text, mine: mine, india: india)?.language }

    @Test func aSentenceIsReadInItsOwnLanguage() {
        for text in ["Okay.", "Done, it’s saved.", "Playing Main Hoon Na.", "Sure, Paul Müller has it.", "It’s called नोट्स, and it’s open.", "Zoë moved it to München.", "3.", "That’s 240 dollars.", "Your battery is at forty percent."] {
            #expect(language(text) == "en", "\(text)")
        }
        for text in ["हो गया।", "हो गया, file save हो गई है और meeting कल तीन बजे है।", "Meeting cancel कर दी।", "Theek hai, ho gaya.", "ফাইলটা সেভ হয়ে গেছে।", "கோப்பு சேமிக்கப்பட்டது.", "फाइल सेव्ह झाली आहे."] {
            #expect(language(text) == "hi", "\(text)")
        }
        // Somebody in America asks how to say something elsewhere.
        for (code, text) in ["fr": "La réunion est demain à trois heures.", "de": "Die Besprechung ist morgen um drei Uhr.", "es": "La reunión es mañana a las tres.", "vi": "Cuộc họp là vào ngày mai lúc ba giờ.", "tr": "Toplantı yarın saat üçte, dosya kaydedildi.",
                             "ja": "会議は明日の三時です。", "ko": "회의는 내일 세 시입니다.", "ru": "Встреча завтра в три часа.", "uk": "Зустріч завтра о третій годині, файл збережено.", "ar": "الاجتماع غدا في الساعة الثالثة.", "el": "Η συνάντηση είναι αύριο στις τρεις."] {
            #expect(language(text, ["en-US"], india: false) == code, "\(text)")
        }
        // Short words are in the person's own language.
        #expect(language("C’est fait.", ["fr-FR"], india: false) == "fr" && language("Okay.", ["de-DE"], india: false) != nil)
        // Its makers never taught it these.
        for text in ["会议是明天三点。", "การประชุมคือพรุ่งนี้", "הפגישה מחר בשלוש", "میٹنگ کل تین بجے ہے"] { #expect(language(text) == nil, "\(text)") }
    }

    @Test func aTextBecomesLettersThatTheVoiceKnows() {
        #expect(Reading("Kannada: ಫೈಲ್ ಸೇವ್ ಆಗಿದೆ.", mine: ["en"], india: true)?.text == "Kannada: फैल् सेव् आगिदे.")
        #expect(Reading("कुल 1,250 रुपए, और meeting 3:30 बजे है।", mine: ["en"], india: true)?.text.contains(#/[0-9]/#) == false)
        #expect(Reading.plain("“Wait” – it’s… done") == "\"Wait\" - it's. done." && Reading.plain("Is it ?") == "Is it?")
        #expect(Supertonic.halves("Well, this is one half, and this is the other one.") == ["Well, this is one half,", "and this is the other one."])
        #expect(Supertonic.halves("一二三四、五六七八").joined() == "一二三四、五六七八")
    }

    @Test func textBecomesWhatSomebodyWouldSay() {
        for (text, words) in [
            "It’s in ~/Documents/Work/report.pdf.": "It’s in report dot pdf.",
            "Go to https://www.fastdive.velofy.co/docs?x=1, please.": "Go to fastdive dot velofy dot co, please.",
            "Write to paul.smith@example.com.": "Write to paul dot smith at example dot com.",
            "Press ⌘S, or Cmd+Shift+S.": "Press Command S, or Command Shift S.",
            "Click File > Save As → PDF.": "Click File, then Save As, then PDF.",
            "Well — not yet – so wait, e.g. a day.": "Well, not yet, so wait, for example, a day.",
            "It costs ₹49,999, on pages 9–12.": "It costs 49,999 rupees, on pages 9 to 12.",
        ] { #expect(text.aloud == words) }
        for text in ["It’s 3:30 pm, or 9 a.m. in the U.S.", "Version 1.4.0 costs $3.50 and/or 20%.", "Done... It’s saved."] { #expect(text.aloud == text) }
    }

    // MARK: Getting the files

    @Test func aBrokenDownloadGoesOnWhereItEnded() async throws {
        let shelf = try await Shelf()
        shelf.put("deep/one", one)
        shelf.put("two", two)
        shelf.hangUp(after: 100_000)
        // The app ends in the middle of it.
        let first = pack(shelf.url)
        first.start()
        #expect(await soon { if case .late = first.state { true } else { false } })
        #expect(names() == ["voice.half", "voice.half/deep", "voice.half/deep/one.part"])
        // The next start gets only the rest.
        let next = pack(shelf.url)
        #expect(next.state == .away)
        next.start()
        #expect(await soon { next.state == .here })
        #expect(shelf.asks == ["deep/one 0", "deep/one 100000", "two 0"])
        #expect(try Data(contentsOf: next.folder.appending(path: "deep/one")) == one && names() == ["voice", "voice/deep", "voice/deep/one", "voice/two"])
        #expect(pack(shelf.url).state == .here)
        try FileManager.default.removeItem(at: home)
    }

    @Test func aServerThatCannotSendTheRestSendsAllOfIt() async throws {
        let shelf = try await Shelf(sendsRest: false)
        shelf.put("deep/one", one)
        shelf.put("two", two)
        try FileManager.default.createDirectory(at: home.appending(path: "voice.half/deep"), withIntermediateDirectories: true)
        try one.prefix(5000).write(to: home.appending(path: "voice.half/deep/one.part"))
        let pack = pack(shelf.url)
        pack.start()
        #expect(await soon { pack.state == .here } && shelf.asks == ["deep/one 5000", "two 0"])
        #expect(await pack.isGood())
        try FileManager.default.removeItem(at: home)
    }

    @Test func aDamagedFileIsNeverUsed() async throws {
        let shelf = try await Shelf()
        shelf.put("deep/one", Data(one.reversed()))
        shelf.put("two", two)
        let bad = pack(shelf.url)
        bad.start()
        #expect(await soon { bad.state == .late("a file arrived damaged") } && names() == ["voice.half", "voice.half/deep"])
        bad.drop()
        #expect(bad.state == .away && names().isEmpty)
        // One that is too short, or gone, is as good as none.
        shelf.put("deep/one", one)
        let good = pack(shelf.url)
        good.start()
        #expect(await soon { good.state == .here })
        try two.write(to: good.folder.appending(path: "deep/one"))
        #expect(pack(shelf.url).state == .away)
        // The right size with the wrong bytes shows when the model does not load.
        try Data(one.reversed()).write(to: good.folder.appending(path: "deep/one"))
        let again = pack(shelf.url)
        #expect(again.state == .here)
        #expect(await again.isGood() == false)
        #expect(await soon { again.state == .here })
        #expect(await again.isGood())
        try FileManager.default.removeItem(at: home)
    }

    @Test func thePersonCanStopAndRemoveIt() async throws {
        let shelf = try await Shelf()
        shelf.put("deep/one", one)
        shelf.hangUp(after: 50000)
        let first = pack(shelf.url)
        first.start()
        #expect(await soon { if case .late = first.state { true } else { false } })
        first.remove()
        #expect(first.state == .away && names().isEmpty)
        // It does not come by itself any more, only when the person says so.
        shelf.put("two", two)
        let next = pack(shelf.url)
        next.start()
        #expect(next.state == .away && next.unwanted)
        next.get()
        #expect(await soon { next.state == .here } && !next.unwanted)
        next.remove()
        #expect(next.state == .away && names().isEmpty)
        try FileManager.default.removeItem(at: home)
    }

    @Test func theFilesComeFromOneFixedPlace() {
        let pack = Pack.supertonic
        #expect(pack.source.absoluteString.contains("/resolve/2b5b939dfa1bca362c5212dcafeb8aadde90b1bc") && pack.source.scheme == "https")
        #expect(pack.files.allSatisfy { $0.hash.count == 64 && $0.size > 0 } && Set(pack.files.map(\.hash)).count == pack.files.count)
        #expect(Tongue.natural.voices.allSatisfy { voice in pack.files.contains { $0.path == "voice_styles/\(voice.id).json" } })
        #expect(pack.megabytes == 122 && Tongue.natural.voices[0].name.hasPrefix("Male"))
    }

    // MARK: The real voice

    /// Runs only where `FASTDIVE_VOICE` names a folder with the files.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FASTDIVE_VOICE"] != nil))
    func theRealVoiceAnswersFastInEveryLanguage() async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["FASTDIVE_VOICE"]!)
        let natural = Natural(here) { _ in try await Supertonic(folder) }
        let speaker = NaturalSpeaker(natural, voice: Tongue.natural.voices[0].id)
        let began = Date()
        #expect(await soon(60) { natural.ready })
        print("loaded after \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        var times: [Double] = []
        let long = "I’ve added the meeting to your calendar for tomorrow at three, and I told Paul about it, who says that he will bring the numbers from last month and the new plan for the shop in Delhi."
        for text in ["Okay, done.", "Do you want me to send it to Paul as well?", "हो गया, file save हो गई है और meeting कल तीन बजे है।", "La réunion est demain à trois heures.", "会議は明日の三時です。", long] {
            let asked = Date()
            var (first, sound, over) = (Date?.none, [Float](), false)
            _ = speaker.speak(text, first: true, sound: {
                first = first ?? Date()
                sound += $0
            }, end: { over = $0 == nil })
            #expect(await soon(5) { over })
            times.append(first!.timeIntervalSince(asked))
            // Somebody who is quick says up to 25 letters in a second, and Japanese has few of them.
            #expect((4.0...28).contains(Double(text.count) / (Double(sound.count) / Narrator.rate)), "\(text)")
            #expect(sound.max()! > 0.1 && sound.allSatisfy { abs($0) < 1 })
        }
        print("first sound after", times.map { "\(Int($0 * 1000)) ms" }.joined(separator: ", "))
        #expect(times.allSatisfy { $0 < 0.3 })
    }
}
