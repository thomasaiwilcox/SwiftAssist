import Foundation

/// Small, dependency-free SHA-256 implementation used to bind external
/// evidence to the exact bytes analyzed by SwiftAssist. Keeping this in core
/// avoids a CryptoKit-only implementation on Linux.
public enum SHA256Digest {
    package struct FileDigest: Sendable {
        package let hexDigest: String
        package let byteCount: Int
    }

    private static let fileChunkBytes = 64 * 1_024

    private static let initialState: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    private static let constants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
        0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
        0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
        0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
        0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public static func hexDigest(_ string: String) -> String {
        hexDigest(Data(string.utf8))
    }

    public static func hexDigest(_ data: Data) -> String {
        let hasher = Hasher()
        hasher.update(data)
        return hasher.finalize()
    }

    /// Hashes a file incrementally so the caller does not need to materialize
    /// the file, or a second byte-array copy, in memory.
    public static func hexDigest(contentsOf url: URL) throws -> String {
        try fileDigest(contentsOf: url).hexDigest
    }

    package static func fileDigest(contentsOf url: URL) throws -> FileDigest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { handle.closeFile() }

        let hasher = Hasher()
        var byteCount = 0
        let readNextChunk = {
            guard let chunk = try handle.read(upToCount: fileChunkBytes), !chunk.isEmpty else {
                return false
            }
            hasher.update(chunk)
            byteCount += chunk.count
            return true
        }
#if canImport(ObjectiveC)
        while try autoreleasepool(invoking: readNextChunk) {}
#else
        while try readNextChunk() {}
#endif
        return FileDigest(hexDigest: hasher.finalize(), byteCount: byteCount)
    }

    public static func isCanonicalHexDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
        }
    }

    private static func rotateRight(_ value: UInt32, by count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static func compress(
        _ bytes: UnsafeRawBufferPointer,
        at offset: Int,
        state: inout [UInt32],
        words: inout [UInt32]
    ) {
        for index in 0..<16 {
            let base = offset + index * 4
            words[index] = UInt32(bytes[base]) << 24 |
                UInt32(bytes[base + 1]) << 16 |
                UInt32(bytes[base + 2]) << 8 |
                UInt32(bytes[base + 3])
        }
        for index in 16..<64 {
            let previous15 = words[index - 15]
            let previous2 = words[index - 2]
            let sigma0 = rotateRight(previous15, by: 7) ^
                rotateRight(previous15, by: 18) ^ (previous15 >> 3)
            let sigma1 = rotateRight(previous2, by: 17) ^
                rotateRight(previous2, by: 19) ^ (previous2 >> 10)
            words[index] = words[index - 16] &+ sigma0 &+ words[index - 7] &+ sigma1
        }

        var a = state[0]
        var b = state[1]
        var c = state[2]
        var d = state[3]
        var e = state[4]
        var f = state[5]
        var g = state[6]
        var h = state[7]

        for index in 0..<64 {
            let sum1 = rotateRight(e, by: 6) ^ rotateRight(e, by: 11) ^ rotateRight(e, by: 25)
            let choice = (e & f) ^ ((~e) & g)
            let temporary1 = h &+ sum1 &+ choice &+ constants[index] &+ words[index]
            let sum0 = rotateRight(a, by: 2) ^ rotateRight(a, by: 13) ^ rotateRight(a, by: 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let temporary2 = sum0 &+ majority

            h = g
            g = f
            f = e
            e = d &+ temporary1
            d = c
            c = b
            b = a
            a = temporary1 &+ temporary2
        }

        state[0] &+= a
        state[1] &+= b
        state[2] &+= c
        state[3] &+= d
        state[4] &+= e
        state[5] &+= f
        state[6] &+= g
        state[7] &+= h
    }

    private final class Hasher {
        private var state = initialState
        private var words = [UInt32](repeating: 0, count: 64)
        private var bufferedBytes: [UInt8] = []
        private var byteCount: UInt64 = 0

        func update(_ data: Data) {
            byteCount &+= UInt64(data.count)
            data.withUnsafeBytes { bytes in
                var offset = 0
                if !bufferedBytes.isEmpty {
                    let copiedCount = min(64 - bufferedBytes.count, bytes.count)
                    bufferedBytes.append(contentsOf: bytes[..<copiedCount])
                    offset += copiedCount
                    if bufferedBytes.count == 64 {
                        bufferedBytes.withUnsafeBytes { block in
                            SHA256Digest.compress(block, at: 0, state: &state, words: &words)
                        }
                        bufferedBytes.removeAll(keepingCapacity: true)
                    }
                }

                while bytes.count - offset >= 64 {
                    SHA256Digest.compress(bytes, at: offset, state: &state, words: &words)
                    offset += 64
                }
                if offset < bytes.count {
                    bufferedBytes.append(contentsOf: bytes[offset...])
                }
            }
        }

        func finalize() -> String {
            let bitCount = byteCount &* 8
            var tail = bufferedBytes
            tail.append(0x80)
            while tail.count % 64 != 56 {
                tail.append(0)
            }
            tail.append(contentsOf: withUnsafeBytes(of: bitCount.bigEndian, Array.init))
            tail.withUnsafeBytes { bytes in
                for offset in stride(from: 0, to: bytes.count, by: 64) {
                    SHA256Digest.compress(bytes, at: offset, state: &state, words: &words)
                }
            }
            return state.map { String(format: "%08x", $0) }.joined()
        }
    }
}
