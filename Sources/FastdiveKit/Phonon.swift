import Foundation
import Observation
import PocketTTS

/// Makes the sound of words, 24000 samples a second, and hands over each piece as soon as it is there.
protocol Vocal: Sendable {
    func sound(of text: String, voice: String) async throws -> any AsyncSequence<[Float], any Error>
}

extension PocketTtsSmallManager: Vocal {
    func sound(of text: String, voice: String) async throws -> any AsyncSequence<[Float], any Error> {
        try await synthesizeStreaming(text: text, voice: voice).map(\.samples)
    }
}

/// The model of the natural voice: Phonon 31m by Gradium, which runs on the Neural Engine.
///
/// It takes about 100 MB of memory, so all mouths share one, and it leaves after a while without
/// words. Then it is back in a fifth of a second.
@MainActor
@Observable
public final class Phonon {
    public static let own = Phonon(.phonon, load: load)

    public let pack: Pack
    /// It does not run on this Mac, though all of its files are good.
    public private(set) var broken = false
    @ObservationIgnored private let load: @Sendable (URL) async throws -> Vocal
    /// How long it stays without words, in seconds.
    @ObservationIgnored private let rest: Double
    @ObservationIgnored private var model: Vocal?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// It was in memory before. Only the first time takes long, because macOS makes it ready for its chip.
    @ObservationIgnored private var known = false

    init(_ pack: Pack, rest: Double = 180, load: @escaping @Sendable (URL) async throws -> Vocal) {
        (self.pack, self.rest, self.load) = (pack, rest, load)
    }

    /// Loads the model from files on this Mac.
    static let load: @Sendable (URL) async throws -> Vocal = { folder in
        // It would write down each sentence, and what Fastdive says belongs in no log.
        AppLogger.minimumLevel = .warning
        let model = PocketTtsSmallManager(model: .phonon31m)
        try await model.load(from: folder)
        return model
    }

    /// It can speak now, or in a moment.
    var ready: Bool { pack.state == .here && (model != nil || known && loading != nil) }

    /// Brings it into memory, because there may be something to say soon.
    func wake(for voice: String) {
        pack.onHere = { [weak self] in self?.wake(for: voice) }
        stay()
        guard model == nil, loading == nil, !broken, pack.state == .here else { return }
        loading = Task {
            defer { loading = nil }
            do {
                let new = try await load(pack.folder)
                // The first words of a voice take longer, so nobody hears them.
                for try await _ in try await new.sound(of: "Okay.", voice: voice) {}
                (model, known) = (new, true)
                stay()
            } catch {
                NSLog("Fastdive could not load its natural voice: %@", error.localizedDescription)
                broken = await pack.isGood()
            }
        }
    }

    func sound(of text: String, voice: String) async throws -> any AsyncSequence<[Float], any Error> {
        wake(for: voice)
        await loading?.value
        guard let model else { throw Trouble.odd("not loaded") }
        return try await model.sound(of: text, voice: voice)
    }

    /// It is needed, so its time starts again.
    private func stay() {
        leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .seconds(rest))
            if !Task.isCancelled { model = nil }
        }
    }
}

extension Pack {
    /// Phonon 31m, as FluidInference converted it for Apple's chips, with the voices of `Tongue`.
    /// https://huggingface.co/FluidInference/pocket-tts-coreml/tree/main/phonon/phonon-31m-en
    static let phonon = Pack([
        File("arch.json", 811, "15f402005db3f2cf2274cfa6173c3661ee906111b2a7722d967af30e188e32d8"),
        File("pocket_state.json", 2918, "9675b15fd9d221ea935df8f9ed60698735e14a5855693c65de2a125efab3b62c"),
        File("constants_bin/bos_emb.bin", 128, "1010476e005ac8b08a2fb3d73d853327148d818ec09e4df99611840233081fac"),
        File("constants_bin/text_embed_table.bin", 8194048, "4a41cf481b98ddad78ec6f50dda7eca2a5033ea75cd1fa54d7381231d65818e7"),
        File("constants_bin/tokenizer.model", 65045, "82e4572006d64d483317074c22c368e87779640b6f3a9dcd07b7caae32b030ce"),
        File("pocket_state.mlmodelc/analytics/coremldata.bin", 243, "931c1ec027815fbcfd55c4757a3d21c3c46ad12586a366ec24b16ed64e8439ef"),
        File("pocket_state.mlmodelc/coremldata.bin", 4771, "10091f1e21e7be6ad7be9f7509697b8ff075cdce3806f2eef3f582f5d45556c2"),
        File("pocket_state.mlmodelc/model.mil", 744313, "70df3c50476ba5c9526bfc3e5a9f8a2d2912652bb8d4a41f91904f45a1d23070"),
        File("pocket_state.mlmodelc/weights/weight.bin", 79068864, "cbe7fe8d1843021a9ad2995fda682ef85f949290ef65a58b8976b2c2e2a64502"),
        File("mimi_decoder.mlmodelc/analytics/coremldata.bin", 243, "12f9e3aea28056a789b9a35c7ffcb6eeb53a607d8358998c1d25a41fdc49ee17"),
        File("mimi_decoder.mlmodelc/coremldata.bin", 1852, "89525846d461c4dbc7a593c9719bfee18a7284b8d11f464d8860f37199dc875a"),
        File("mimi_decoder.mlmodelc/model.mil", 95070, "f6ca7ee07fe0cacb6fea7558a1f5c8b10ed80e8e94f965585946326f731db830"),
        File("mimi_decoder.mlmodelc/weights/weight.bin", 44897216, "fc998dd13becc51a05e74b2f7efd4bc0f05defafdc6baefe0a424ee6f7427e5a"),
        File("voices/en_us_Harper.safetensors", 256208, "44bbecc069b7c1872ba548ceddde8064ff674feed9989313191449fce72d2a08"),
        File("voices/en_us_Hadley.safetensors", 256208, "4c5e11a691dfe73d6dc307cf83cfb00df8c866cbdbf4e128561adddfbdd0820d"),
        File("voices/en_us_Everly.safetensors", 256208, "64c37adead347b6b4c5acfc3e5883341bcdcd94538a146e521a1f9ec0fad1d6b"),
        File("voices/en_us_Miles.safetensors", 256208, "eb0e61e9354e1fa7c1647530ff0c5ce4ea6f96fa65729594e443765208fe761e"),
        File("voices/en_us_Easton.safetensors", 256208, "3fb875c9b120b314d7dac804812aeaf50f5d0c6e3a8be798951b792483078cd1"),
        File("voices/en_gb_Maeve.safetensors", 256208, "be1231af76129234ff1aa8b7d03531e2c1410d6599eb085c0e9bc7335bd79eb4"),
        File("voices/en_gb_Imogen.safetensors", 256208, "b464982a70d2991318db971173e2f5c3fffb7d2bd11730be256eb3b434d88e2c"),
        File("voices/en_gb_Hugh.safetensors", 256208, "7ce9388b0e5122009280be57d0ce0a46151e92e1a1ec927f88e386b9e6d402a0"),
    ], from: URL(string: "https://huggingface.co/FluidInference/pocket-tts-coreml/resolve/c2e998e269e4d4b51f74061faddb8450cd8f9a9a/phonon/phonon-31m-en")!,
       in: URL.applicationSupportDirectory.appending(path: "Fastdive/voice"), name: "phonon-31m-en-c2e998e2")
}
