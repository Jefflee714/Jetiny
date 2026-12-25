import Testing
import Foundation
@testable import Jetiny

/// Tests for the structured failure types.
///
/// The point of these types is that services carry no human-readable text.
/// These tests assert on cases, which is exactly the property that makes the
/// restructuring worthwhile — before it, the only thing to assert on was a
/// hardcoded Chinese string.
struct ProcessingFailureTests {

    @Test("Wrapping preserves our own failure cases")
    func wrappingPreservesOwnCases() {
        let original = ProcessingFailure.cannotDecodeImage
        let wrapped = ProcessingFailure.wrapping(original)

        #expect(wrapped == .cannotDecodeImage)
    }

    @Test("Wrapping a foreign error produces .underlying")
    func wrappingForeignErrorBecomesUnderlying() {
        struct Foreign: LocalizedError {
            var errorDescription: String? { "disk on fire" }
        }

        let wrapped = ProcessingFailure.wrapping(Foreign())

        guard case .underlying(let message) = wrapped else {
            Issue.record("expected .underlying, got \(wrapped)")
            return
        }
        #expect(message == "disk on fire")
    }

    @Test("Every failure case produces a non-empty message")
    func allCasesHaveMessages() {
        let cases: [ProcessingFailure] = [
            .cannotReadImage, .cannotDecodeImage, .cannotCreateImageOutput,
            .cannotWriteImage, .unsupportedOutputFormat,
            .webpEncodingFailed(detail: "bad header"), .tooLargeForWebP,
            .noIconSizeFits, .watermarkImageUnreadable, .svgNeedsOtherFiles, .svgIsBlank, .outputTooLarge,
            .cannotLoadVideo, .cannotCreateVideoOutput, .cannotWriteVideo,
            .noFramesExtracted,
            .outputDirectoryNotWritable, .cloudFileNotDownloaded,
            .underlying("something")
        ]

        for failure in cases {
            #expect(!failure.userMessage.isEmpty, "\(failure) produced an empty message")
        }
    }

    @Test("webpEncodingFailed includes the underlying detail")
    func webpFailureIncludesDetail() {
        let failure = ProcessingFailure.webpEncodingFailed(detail: "VP8_ENC_ERROR")

        #expect(failure.userMessage.contains("VP8_ENC_ERROR"))
    }

    @Test("underlying passes its message through unchanged")
    func underlyingPassesThrough() {
        // Foundation has already localized these; we must not re-translate.
        #expect(ProcessingFailure.underlying("Permission denied").userMessage == "Permission denied")
    }

    @Test("localizedDescription works when the failure escapes as a generic Error")
    func localizedDescriptionAvailable() {
        let error: Error = ProcessingFailure.noFramesExtracted

        #expect(!error.localizedDescription.isEmpty)
    }
}
