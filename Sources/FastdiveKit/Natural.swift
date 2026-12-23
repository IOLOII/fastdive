import Foundation
import Observation

/// Keeps the model of the natural voice.
///
/// It takes some memory, so all mouths share one, and it leaves after a while without words.
/// Then it is back in a fifth of a second.
@MainActor
@Observable
public final class Natural {
    public static let own = Natural(.supertonic) { try await Supertonic($0) }

    public let pack: Pack
    /// It does not run on this Mac, though all of its files are good.
    public private(set) var broken = false
    /// macOS makes it ready for the chip of this Mac, which takes about half a minute, once.
    public private(set) var settling = false
    @ObservationIgnored private let load: @Sendable (URL) async throws -> Vocal
    /// How long it stays without words, in seconds.
    @ObservationIgnored private let rest: Double
    @ObservationIgnored private var model: Vocal?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?

    init(_ pack: Pack, rest: Double = 180, load: @escaping @Sendable (URL) async throws -> Vocal) {
        (self.pack, self.rest, self.load) = (pack, rest, load)
    }

    /// It is in memory.
    var ready: Bool { model != nil }

    /// Brings it into memory, because there may be something to say soon.
    func wake(for voice: String) {
        pack.onHere = { [weak self] in self?.wake(for: voice) }
        stay()
        guard model == nil, loading == nil, !broken, pack.state == .here else { return }
        let late = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { settling = true }
        }
        loading = Task {
            defer {
                late.cancel()
                (loading, settling) = (nil, false)
            }
            do {
                let new = try await load(pack.folder)
                // The first words of a voice take longer, so nobody hears them.
                for try await _ in try await new.sound(of: Reading("Okay.")!, voice: voice) {}
                model = new
                stay()
            } catch {
                NSLog("Fastdive could not load its voice: %@", error.localizedDescription)
                broken = await pack.isGood()
            }
        }
    }

    func sound(of reading: Reading, voice: String) async throws -> any AsyncSequence<[Float], any Error> {
        wake(for: voice)
        await loading?.value
        guard let model else { throw Trouble.absent }
        return try await model.sound(of: reading, voice: voice)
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
    /// Supertonic 3 with its ten voices. Its licence comes along.
    /// https://huggingface.co/FluidInference/supertonic-3-coreml
    static let supertonic = Pack([
        File("LICENSE", 15007, "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f"),
        File("unicode_indexer.json", 277676, "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        File("voice_styles/F1.json", 292046, "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
        File("voice_styles/F2.json", 292423, "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
        File("voice_styles/F3.json", 290794, "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
        File("voice_styles/F4.json", 291808, "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
        File("voice_styles/F5.json", 291479, "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
        File("voice_styles/M1.json", 291748, "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        File("voice_styles/M2.json", 292055, "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        File("voice_styles/M3.json", 290198, "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        File("voice_styles/M4.json", 291522, "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        File("voice_styles/M5.json", 291469, "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
        File("DurationPredictor_v2.mlmodelc/analytics/coremldata.bin", 243, "d8bfa7996e1b4c0e26c9c1edc3861f28726bbd30f74d4a7519e69ef78c1b2d1c"),
        File("DurationPredictor_v2.mlmodelc/coremldata.bin", 426, "f4f1630670632dd149787fb6ea4f934ab915c390a88d87a4e825ca58f041b4b2"),
        File("DurationPredictor_v2.mlmodelc/model.mil", 105229, "0c9c67236d575b2b8f0077815e0b57a30cc7d770dead3ad068fc060c68e33920"),
        File("DurationPredictor_v2.mlmodelc/weights/weight.bin", 1797952, "7f709c544087966d6b2538ac50b7a4014d6e1049e21d713cf3bc71c4c5b9307c"),
        File("TextEncoder_v2.mlmodelc/analytics/coremldata.bin", 243, "973b90afda5d837c037cef2dcbbda275f005eeeb55f2712ca6fbcfa68220f5b5"),
        File("TextEncoder_v2.mlmodelc/coremldata.bin", 432, "c1177e3e03cc4130e5dca18eb007f20573bf95d3938abf62ab2d3470b04cbe7f"),
        File("TextEncoder_v2.mlmodelc/model.mil", 158547, "b0fd5d9a34a301221194a90aa2ba9133b34ed981209f5e6c7b89733c1491074b"),
        File("TextEncoder_v2.mlmodelc/weights/weight.bin", 18022016, "7c7afa5d02426a8a363c9cef0e27ce64a5c57a67d1a59f60aac0ac58ffb9877f"),
        File("VectorEstimatorVariants/VectorEstimator_v2_L128_int6.mlmodelc/analytics/coremldata.bin", 243, "13cece5dc645c542ec2b26a45d9d4d1a417511eadcef491d265edfdad160fb7b"),
        File("VectorEstimatorVariants/VectorEstimator_v2_L128_int6.mlmodelc/coremldata.bin", 553, "e0e863f61bb384f8db2de50948dbdc391357945af6bce6deb327460cbe6625a7"),
        File("VectorEstimatorVariants/VectorEstimator_v2_L128_int6.mlmodelc/model.mil", 373429, "5d1165694666df2d481875b3214a0d3c5c23ab46aeea15b65e2dd8222f85c02b"),
        File("VectorEstimatorVariants/VectorEstimator_v2_L128_int6.mlmodelc/weights/weight.bin", 48101120, "72b5e863e923e8dd37071f9bcc2cb17f7e42b4565306bbf9169f5b7ba9b43935"),
        File("Vocoder.mlmodelc/analytics/coremldata.bin", 243, "4fe1b825137629a96dc58a1339bc4ece32041b755f99d638f21a153f2e7faed6"),
        File("Vocoder.mlmodelc/coremldata.bin", 388, "dbf54fc98879ee1c9a213452e16d09367f3c34ad489b175bcae7ef5f74f8d121"),
        File("Vocoder.mlmodelc/model.mil", 75626, "5f57d6b16a4ee7237e046a423c265aa2c487857eb0003bba1c89fa66e577353f"),
        File("Vocoder.mlmodelc/weights/weight.bin", 50672512, "b45e4c17a45cc4de30dcedae9f662548aa35f8f9763632c342b8bbef3089fcee"),
    ], from: URL(string: "https://huggingface.co/FluidInference/supertonic-3-coreml/resolve/2b5b939dfa1bca362c5212dcafeb8aadde90b1bc")!,
       in: URL.applicationSupportDirectory.appending(path: "Fastdive/voice"), name: "supertonic-3-2b5b939d")
}
