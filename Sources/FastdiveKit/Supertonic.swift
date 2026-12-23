import AVFoundation
import CoreML

/// Makes the sound of words, 24000 samples a second, and hands over each piece as soon as it is there.
protocol Vocal: Sendable {
    func sound(of reading: Reading, voice: String) async throws -> any AsyncSequence<[Float], any Error>
}

/// Supertonic 3 by Supertone, as FluidInference converted it for Apple's chips. One speaker has
/// the same voice in every language.
///
/// It starts from noise and makes the sound of a whole piece of text clearer in a few steps. That
/// takes about a twentieth of a second, however long the piece is.
/// https://github.com/supertone-oss-archive/supertonic
actor Supertonic: Vocal {
    /// The most letters, and the most frames of sound, that fit into one piece.
    private static let letters = 128, frames = 128
    /// Every frame has so many numbers, and so many samples of sound.
    private static let depth = 144, frame = 3072
    private static let rate = 44100.0
    /// More steps sound a little cleaner, and take longer.
    private static let steps = 8
    /// How fast it says a text. By itself it speaks as fast as a quick person, and then it swallows
    /// the end of a short sentence.
    private static func pace(_ text: String) -> Float { min(0.9 + Float(text.count) * 0.002, 1) }

    private struct Style: Decodable {
        struct Table: Decodable {
            let data: [[[Float]]]
            let dims: [Int]
        }
        let style_ttl, style_dp: Table
    }

    private let folder: URL
    /// The model's number for each letter, or -1.
    private let numbers: [Int32]
    private let timer, reader, painter, player: MLModel
    private var styles: [String: (look: MLMultiArray, pace: MLMultiArray)] = [:]
    private let converter = AVAudioConverter(from: .init(standardFormatWithSampleRate: rate, channels: 1)!, to: .init(standardFormatWithSampleRate: Narrator.rate, channels: 1)!)!

    init(_ folder: URL) async throws {
        self.folder = folder
        numbers = try JSONDecoder().decode([Int32].self, from: Data(contentsOf: folder.appending(path: "unicode_indexer.json")))
        let units = MLModelConfiguration()
        units.computeUnits = .cpuAndNeuralEngine
        @Sendable func load(_ name: String) async throws -> MLModel { try await MLModel.load(contentsOf: folder.appending(path: name + ".mlmodelc"), configuration: units) }
        async let timer = load("DurationPredictor_v2"), reader = load("TextEncoder_v2")
        async let painter = load("VectorEstimatorVariants/VectorEstimator_v2_L128_int6"), player = load("Vocoder")
        (self.timer, self.reader, self.painter, self.player) = try await (timer, reader, painter, player)
    }

    nonisolated func sound(of reading: Reading, voice: String) async throws -> any AsyncSequence<[Float], any Error> {
        var rest = [reading.text]
        return AsyncThrowingStream(unfolding: {
            while let text = rest.first {
                rest.removeFirst()
                if let sound = try await self.make(text, reading.language, voice) { return sound }
                rest = Self.halves(text) + rest
            }
            return nil
        })
    }

    /// The sound of a piece, or nil if it is too long for one.
    private func make(_ text: String, _ language: String, _ voice: String) throws -> [Float]? {
        let known = "<\(language)>\(text)</\(language)>".unicodeScalars.compactMap { $0.value < numbers.count && numbers[Int($0.value)] >= 0 ? numbers[Int($0.value)] : nil }
        guard known.count <= Self.letters || text.count < 2 else { return nil }
        let count = min(known.count, Self.letters), style = try style(voice)
        let letters = MLMultiArray(MLShapedArray(scalars: known.prefix(count) + [Int32](repeating: 0, count: Self.letters - count), shape: [1, Self.letters]))
        let written = Self.mask(count, of: Self.letters)

        let time = try timer.run(["text_ids": letters, "text_mask": written, "style_dp": style.pace], "duration")
        let samples = Int(Double(MLShapedArray<Float>(converting: time).scalars[0] / Self.pace(text)) * Self.rate)
        let length = (samples + Self.frame - 1) / Self.frame
        guard length <= Self.frames || text.count < 2 else { return nil }
        let frames = min(max(length, 1), Self.frames)

        let words = try reader.run(["text_ids": letters, "text_mask": written, "style_ttl": style.look], "text_emb")
        var picture = Self.array((0..<Self.depth * Self.frames).map { $0 % Self.frames < frames ? Self.noise() : 0 }, [1, Self.depth, Self.frames])
        let heard = Self.mask(frames, of: Self.frames), steps = Self.array([Float(Self.steps)], [1])
        for step in 0..<Self.steps {
            try Task.checkCancellation()
            picture = try painter.run(["noisy_latent": picture, "text_emb": words, "style_ttl": style.look, "latent_mask": heard, "text_mask": written,
                                       "current_step": Self.array([Float(step)], [1]), "total_step": steps], "denoised_latent")
        }
        // Only the frames that count, row by row.
        let all = MLShapedArray<Float>(converting: picture).scalars
        let whole = (0..<Self.depth).flatMap { all[$0 * Self.frames..<$0 * Self.frames + frames] }
        let sound = try player.run(["latent": Self.array(whole, [1, Self.depth, frames])], "wav")
        return convert(Array(MLShapedArray<Float>(converting: sound).scalars.prefix(samples)))
    }

    /// Cuts a text in two, near its middle and best where somebody would breathe.
    static func halves(_ text: String) -> [String] {
        let all = Array(text), middle = all.count / 2
        let cuts = all.indices.dropFirst().filter { all[$0].isWhitespace || "、。，".contains(all[$0 - 1]) }
        func cost(_ i: Int) -> Int { abs(i - middle) - (all[i - 1].isPunctuation ? all.count / 4 : 0) }
        let cut = cuts.min { cost($0) < cost($1) } ?? middle
        return [String(all[..<cut]), String(all[cut...])].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func style(_ voice: String) throws -> (look: MLMultiArray, pace: MLMultiArray) {
        if let known = styles[voice] { return known }
        let file = try JSONDecoder().decode(Style.self, from: Data(contentsOf: folder.appending(path: "voice_styles/\(voice).json")))
        func table(_ t: Style.Table) -> MLMultiArray { Self.array(t.data.flatMap { $0.flatMap(\.self) }, t.dims) }
        let style = (look: table(file.style_ttl), pace: table(file.style_dp))
        styles[voice] = style
        return style
    }

    private func convert(_ sound: [Float]) -> [Float] {
        let room = AVAudioFrameCount(Double(sound.count) * Narrator.rate / Self.rate) + 64
        guard !sound.isEmpty, let from = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(sound.count)),
              let to = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return [] }
        from.frameLength = from.frameCapacity
        sound.withUnsafeBufferPointer { from.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count) }
        converter.reset()
        var given = false
        converter.convert(to: to, error: nil) { _, status in
            defer { given = true }
            status.pointee = given ? .endOfStream : .haveData
            return given ? nil : from
        }
        return Array(UnsafeBufferPointer(start: to.floatChannelData![0], count: Int(to.frameLength)))
    }

    private static func array(_ numbers: [Float], _ shape: [Int]) -> MLMultiArray { MLMultiArray(MLShapedArray(scalars: numbers, shape: shape)) }
    /// Tells the model how much of a row counts.
    private static func mask(_ count: Int, of size: Int) -> MLMultiArray { array((0..<size).map { $0 < count ? 1 : 0 }, [1, 1, size]) }
    private static func noise() -> Float { sqrt(-2 * log(Float.random(in: 0.0001..<1))) * cos(2 * .pi * Float.random(in: 0..<1)) }
}

private extension MLModel {
    func run(_ inputs: [String: MLMultiArray], _ output: String) throws -> MLMultiArray {
        let answer = try prediction(from: MLDictionaryFeatureProvider(dictionary: inputs)).featureValue(for: output)?.multiArrayValue
        guard let answer else { throw Trouble.odd("no \(output)") }
        return answer
    }
}
