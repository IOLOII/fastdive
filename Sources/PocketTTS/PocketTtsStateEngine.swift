// Changed by Velofy, 2026: only what the small models use.
import Accelerate
import CoreML
import Foundation
enum PocketTtsStateEngine {
    static func isContiguous(shape: [Int], strides: [Int]) -> Bool {
        guard shape.count == strides.count else { return false }
        var expected = 1
        for axis in stride(from: shape.count - 1, through: 0, by: -1) {
            if strides[axis] != expected { return false }
            expected *= shape[axis]
        }
        return true
    }
    /// A voice KV snapshot converted to the state's at-rest format: fp16 bit
    /// patterns, zero-padded to the full `[1, 512, 16, 64]` buffer so that
    /// injecting it doubles as the utterance reset.
    struct Fp16Snapshot: Sendable {
        /// Per-layer K buffers, each `kvCacheMaxLen * 16 * 64` fp16 values.
        let kBuffers: [[UInt16]]
        /// Per-layer V buffers, same element count as `kBuffers`.
        let vBuffers: [[UInt16]]
        /// KV position right after the snapshot (number of valid slots).
        let position: Float
    }
    enum StateError: Error {
        case stateBufferMismatch(name: String, expected: Int, actual: Int)
        case unsupportedStateLayout(name: String)
        case missingOutput(String)
    }
    /// Convert `count` floats starting at `offset` into a full-length,
    /// zero-padded fp16 state buffer (IEEE round-to-nearest-even via vImage).
    static func fp16Buffer(
        from source: [Float], offset: Int, count: Int, totalCount: Int? = nil
    ) -> [UInt16] {
        var dst = [UInt16](repeating: 0, count: totalCount ?? bufferElementCount)
        guard count > 0 else { return dst }
        source.withUnsafeBufferPointer { src in
            guard let srcBase = src.baseAddress else { return }
            dst.withUnsafeMutableBufferPointer { dstBuf in
                guard let dstBase = dstBuf.baseAddress else { return }
                var srcVImage = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: srcBase.advanced(by: offset)),
                    height: 1,
                    width: vImagePixelCount(count),
                    rowBytes: count * MemoryLayout<Float>.size
                )
                var dstVImage = vImage_Buffer(
                    data: dstBase,
                    height: 1,
                    width: vImagePixelCount(count),
                    rowBytes: count * MemoryLayout<UInt16>.size
                )
                vImageConvert_PlanarFtoPlanar16F(
                    &srcVImage, &dstVImage, vImage_Flags(kvImageNoFlags))
            }
        }
        return dst
    }
    /// Elements per state buffer: `1 * kvCacheMaxLen * 16 * 64`.
    private static var bufferElementCount: Int {
        PocketTtsConstants.kvCacheMaxLen * 16 * 64
    }
}
