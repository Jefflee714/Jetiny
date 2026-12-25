import CBrotli
import Compression
import Foundation

/// Brotli in both directions: packing with Google's encoder, because the one in
/// macOS only offers a fast setting that saves little, and unpacking with macOS.
public enum Brotli {

    /// Pack as small as possible.
    ///
    /// This takes a second or two per megabyte. `onProgress` is called along the way
    /// with the share of the input that has been dealt with, and returns `false` to
    /// stop. The result is `nil` when it was stopped or the encoder failed.
    public static func compress(_ input: [UInt8], onProgress: (Double) -> Bool = { _ in true }) -> [UInt8]? {
        guard let encoder = BrotliEncoderCreateInstance(nil, nil, nil) else { return nil }
        defer { BrotliEncoderDestroyInstance(encoder) }
        let settings: [(BrotliEncoderParameter, UInt32)] = [
            (BROTLI_PARAM_MODE, UInt32(BROTLI_MODE_FONT.rawValue)),
            (BROTLI_PARAM_QUALITY, UInt32(BROTLI_MAX_QUALITY)),
            (BROTLI_PARAM_LGWIN, UInt32(BROTLI_MAX_WINDOW_BITS)),
            (BROTLI_PARAM_SIZE_HINT, UInt32(clamping: input.count)),
        ]
        for (parameter, value) in settings {
            guard BrotliEncoderSetParameter(encoder, parameter, value) == BROTLI_TRUE else { return nil }
        }

        // Handed over in pieces, only to be able to report and stop in between; the
        // encoder looks at the same stretches of data either way.
        let pieceSize = 1 << 18
        var output: [UInt8] = []
        let succeeded = input.withUnsafeBufferPointer { buffer in
            var offset = 0
            while true {
                guard onProgress(Double(offset) / Double(max(input.count, 1))) else { return false }
                var available = min(pieceSize, buffer.count - offset)
                var next = buffer.baseAddress.map { $0 + offset }
                offset += available
                let isLast = offset == buffer.count
                let operation = isLast ? BROTLI_OPERATION_FINISH : BROTLI_OPERATION_PROCESS

                repeat {
                    var noSpace = 0
                    guard BrotliEncoderCompressStream(
                        encoder, operation, &available, &next, &noSpace, nil, nil
                    ) == BROTLI_TRUE else { return false }

                    var size = 0        // All there is.
                    if let packed = BrotliEncoderTakeOutput(encoder, &size) {
                        output.append(contentsOf: UnsafeBufferPointer(start: packed, count: size))
                    }
                } while available > 0 || BrotliEncoderHasMoreOutput(encoder) == BROTLI_TRUE
                    || (isLast && BrotliEncoderIsFinished(encoder) == BROTLI_FALSE)

                if isLast { return true }
            }
        }
        return succeeded ? output : nil
    }

    /// `nil` unless the input is complete and holds exactly `size` bytes.
    public static func decompress(_ input: ArraySlice<UInt8>, size: Int) -> [UInt8]? {
        guard size > 0, !input.isEmpty else { return nil }
        // One spare byte, so that an input holding more than it says is noticed.
        let output = [UInt8](unsafeUninitializedCapacity: size + 1) { buffer, count in
            count = input.withUnsafeBufferPointer {
                compression_decode_buffer(
                    buffer.baseAddress!, size + 1, $0.baseAddress!, $0.count, nil, COMPRESSION_BROTLI
                )
            }
        }
        return output.count == size ? output : nil
    }
}
