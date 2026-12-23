// Changed by Velofy, 2026: from Assets/PocketTtsConstantsLoader.swift and others, only what the small models use.
import Foundation
public enum PocketTtsConstantsLoader {
    /// One tensor entry from a safetensors file.
    struct SafetensorsTensor {
        let dtype: String
        let shape: [Int]
        /// Absolute byte offset into the original file (already includes
        /// the 8-byte size prefix and JSON header length).
        let byteOffset: Int
        let byteCount: Int
    }
    public enum LoadError: Error {
        case fileNotFound(String)
        case invalidSize(String, expected: Int, actual: Int)
        case malformed(String)
        case tokenizerLoadFailed(String)
    }
    /// Minimal safetensors reader: 8-byte LE u64 header length, then JSON
    /// header, then raw tensor bytes. Only used for v2 voice prebakes — no
    /// need to support arbitrary safetensors features.
    static func parseSafetensors(
        _ data: Data, fileLabel: String
    ) throws -> [String: SafetensorsTensor] {
        guard data.count >= 8 else {
            throw LoadError.invalidSize(
                "\(fileLabel).safetensors: too small",
                expected: 8,
                actual: data.count
            )
        }
        // Header length: little-endian u64 at byte 0.
        let headerLen: UInt64 = data.withUnsafeBytes { rawBuf -> UInt64 in
            let typed = rawBuf.baseAddress!.assumingMemoryBound(to: UInt64.self)
            return UInt64(littleEndian: typed.pointee)
        }
        let headerStart = 8
        // Reject corrupt/malicious files whose header length doesn't fit in
        // an Int before `Int(_:)` would trap.
        guard let headerLenInt = Int(exactly: headerLen) else {
            throw LoadError.invalidSize(
                "\(fileLabel).safetensors: header length \(headerLen) exceeds Int.max",
                expected: Int.max,
                actual: data.count
            )
        }
        // Bounds-check BEFORE adding `headerStart` to avoid an arithmetic
        // overflow trap when a corrupt/malicious file encodes a header
        // length close to `Int.max`.
        guard headerLenInt <= data.count - headerStart else {
            throw LoadError.invalidSize(
                "\(fileLabel).safetensors: header overflow",
                expected: data.count,
                actual: headerLenInt
            )
        }
        let headerEnd = headerStart + headerLenInt
        let headerBytes = data.subdata(in: headerStart..<headerEnd)
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: headerBytes, options: [])
        } catch {
            throw LoadError.malformed(
                "\(fileLabel).safetensors: header JSON parse failed: \(error)")
        }
        guard let dict = json as? [String: Any] else {
            throw LoadError.malformed(
                "\(fileLabel).safetensors: header is not a JSON object")
        }

        let dataStart = headerEnd
        var tensors: [String: SafetensorsTensor] = [:]
        for (key, value) in dict {
            if key == "__metadata__" { continue }
            guard let entry = value as? [String: Any] else { continue }
            guard let dtype = entry["dtype"] as? String,
                let shapeArr = entry["shape"] as? [Any],
                let offsets = entry["data_offsets"] as? [Any],
                offsets.count == 2
            else {
                throw LoadError.malformed(
                    "\(fileLabel).safetensors: malformed entry '\(key)'")
            }
            let shape: [Int] = shapeArr.compactMap { ($0 as? NSNumber)?.intValue }
            guard shape.count == shapeArr.count else {
                throw LoadError.malformed(
                    "\(fileLabel).safetensors: bad shape for '\(key)'")
            }
            guard let startNum = offsets[0] as? NSNumber,
                let endNum = offsets[1] as? NSNumber
            else {
                throw LoadError.malformed(
                    "\(fileLabel).safetensors: bad offsets for '\(key)'")
            }
            let start = startNum.intValue
            let end = endNum.intValue
            guard end >= start else {
                throw LoadError.invalidSize(
                    "\(fileLabel).safetensors: negative span for '\(key)'",
                    expected: start,
                    actual: end
                )
            }
            let absStart = dataStart + start
            let span = end - start
            guard absStart + span <= data.count else {
                throw LoadError.invalidSize(
                    "\(fileLabel).safetensors: tensor '\(key)' overflows file",
                    expected: data.count,
                    actual: absStart + span
                )
            }
            tensors[key] = SafetensorsTensor(
                dtype: dtype,
                shape: shape,
                byteOffset: absStart,
                byteCount: span
            )
        }
        return tensors
    }
}
