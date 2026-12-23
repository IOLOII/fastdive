// Changed by Velofy, 2026: from ModelNames.swift, only the names for Pocket TTS.
import Foundation
public enum ModelNames {
    /// PocketTTS model names (flow-matching language model TTS)
    public enum PocketTTS {
        public static let condStep = "cond_step"
        /// Optional one-shot conditioning prefill. Fills the whole voice+text
        /// KV block in a single predict; when the file is absent the prefill
        /// runs token-by-token through `cond_step` (same output schema).
        public static let condPrefill = "cond_prefill"
        public static let flowlmStep = "flowlm_step"
        /// int8 variant of the FlowLM transformer published upstream alongside
        /// the default `flowlm_step`. Lives in the same `v2/<lang>/` directory
        /// and gets selected when the caller asks for `.int8` precision.
        public static let flowlmStepV2 = "flowlm_stepv2"
        public static let flowDecoder = "flow_decoder"
        /// v2.1 fused flow decoder (8-step LSD unrolled, 100% ANE). Replaces
        /// the per-step `flow_decoder` in v2.1 packs.
        public static let flowDecoderFused = "flow_decoder_fused"
        /// Rank-4 ANE-eligible FlowLM step (mobius Trial 19): 100% ANE under
        /// `.cpuAndNeuralEngine`; split k/v cache I/O with explicit output
        /// names. Selected by `PocketTtsModelPlacement.ane`.
        public static let flowlmStepAne = "flowlm_step_ane"
        /// Rank-4 ANE-eligible conditioning prefill (mobius Trial 20).
        public static let condPrefillAne = "cond_prefill_ane"
        /// MLState multifunction package (mobius Trial 23): `write_state` /
        /// `prefill` / `generate` functions over a shared fp16 KV state.
        /// Replaces BOTH the conditioner and the FlowLM+flow-decoder pair
        /// for `PocketTtsModelPlacement.aneState`. Requires macOS 15+/iOS 18+.
        public static let pocketState = "pocket_state"
        public static let mimiDecoder = "mimi_decoder"
        public static let mimiEncoder = "mimi_encoderv2"
        /// Per-language voice-cloning encoder, stored inside each pack's
        /// directory (`v2.1/<lang>/mimi_encoderv3.mlmodelc`). Every language
        /// pack ships its own mimi weights, so cloned-voice conditioning must
        /// be encoded with the pack's own codec + speaker projection (baked
        /// in at conversion). The shared root `mimi_encoderv2` (English mimi)
        /// remains the fallback for English and stale caches (#793).
        public static let mimiEncoderV3 = "mimi_encoderv3"

        /// Function names inside the `pocket_state` multifunction package.
        public enum StateFunction {
            public static let writeState = "write_state"
            public static let prefill = "prefill"
            public static let generate = "generate"
            /// Small-model packs (`v4/<model>/`) only: Mimi decoder over its
            /// own MLState buffers, and the fused per-frame function
            /// (FlowLM step + flow head + Mimi) that `PocketTtsSmallEngine` uses.
            public static let decode = "decode"
            public static let generateDecode = "generate_decode"
        }

        public static let condStepFile = condStep + ".mlmodelc"
        public static let condPrefillFile = condPrefill + ".mlmodelc"
        public static let flowlmStepFile = flowlmStep + ".mlmodelc"
        public static let flowlmStepV2File = flowlmStepV2 + ".mlmodelc"
        public static let flowDecoderFile = flowDecoder + ".mlmodelc"
        public static let flowDecoderFusedFile = flowDecoderFused + ".mlmodelc"
        public static let flowlmStepAneFile = flowlmStepAne + ".mlmodelc"
        public static let condPrefillAneFile = condPrefillAne + ".mlmodelc"
        public static let pocketStateFile = pocketState + ".mlmodelc"
        public static let mimiDecoderFile = mimiDecoder + ".mlmodelc"
        public static let mimiEncoderFile = mimiEncoder + ".mlmodelc"
        public static let mimiEncoderV3File = mimiEncoderV3 + ".mlmodelc"

        /// Directory containing binary constants, tokenizer, and voice data.
        public static let constantsBinDir = "constants_bin"

        /// Per-language speaker projection weight (`flow_lm.speaker_proj_weight`,
        /// `[1024, 32]` row-major F32), stored in each pack's `constants_bin/`.
        /// Live voice cloning re-projects the shared encoder's (English) output
        /// into the target language's conditioning space with this (see #793).
        public static let speakerProjWeightFile = "speaker_proj_weight.bin"

        /// Pseudo-inverse of the shared `mimi_encoderv2`'s baked (English)
        /// speaker projection (`[1024, 32]` row-major F32), stored at the repo
        /// root next to the encoder. Recovers the 32-d latents from the
        /// encoder's English-projected conditioning so they can be re-projected
        /// per language (#793).
        public static let encoderRecoverPinvFile = "encoder_recover_pinv.bin"

        /// FlowLM filename for a given precision. Both variants ship in the
        /// same `v2/<lang>/` directory upstream; only the FlowLM transformer
        /// has an int8 variant — `cond_step`, `flow_decoder`, and
        /// `mimi_decoder` always load the default file.
        public static func flowlmStepFile(precision: PocketTtsPrecision) -> String {
            switch precision {
            case .fp16: return flowlmStepFile
            case .int8: return flowlmStepV2File
            }
        }

        /// Required files inside any language's `v2/<lang>/` pack for the
        /// given precision. The set differs only in the FlowLM filename.
        public static func requiredModels(precision: PocketTtsPrecision) -> Set<String> {
            requiredModels(precision: precision, placement: .gpu)
        }

        /// Required files for a precision + placement combination. `.ane`
        /// swaps the rank-5 conditioner/FlowLM for the rank-4 ANE-eligible
        /// variants (fp16 only — `precision` does not affect the ANE set).
        public static func requiredModels(
            precision: PocketTtsPrecision,
            placement: PocketTtsModelPlacement
        ) -> Set<String> {
            switch placement {
            case .gpu:
                return [
                    condPrefillFile,
                    flowlmStepFile(precision: precision),
                    flowDecoderFusedFile,
                    mimiDecoderFile,
                    constantsBinDir,
                ]
            case .ane:
                return [
                    condPrefillAneFile,
                    flowlmStepAneFile,
                    flowDecoderFusedFile,
                    mimiDecoderFile,
                    constantsBinDir,
                ]
            case .aneState:
                // The multifunction package fuses conditioner + FlowLM +
                // flow decoder; only mimi stays a separate model.
                return [
                    pocketStateFile,
                    mimiDecoderFile,
                    constantsBinDir,
                ]
            }
        }

        /// Required files for the default precision. Kept for callers that
        /// haven't been updated to pass a precision argument.
        public static let requiredModels: Set<String> = [
            condPrefillFile,
            flowlmStepFile,
            flowDecoderFusedFile,
            mimiDecoderFile,
            constantsBinDir,
        ]
    }
}
