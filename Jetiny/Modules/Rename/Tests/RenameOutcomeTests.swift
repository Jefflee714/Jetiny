import Testing
import Foundation
@testable import Jetiny

/// Tests for this module's structured skip and failure types.
///
/// Services carry no human-readable text, so what there is to assert on is cases
/// rather than a hardcoded string.
struct RenameOutcomeTests {

    @Test("Every skip reason produces a non-empty message")
    func skipReasonMessages() {
        let skips: [RenameSkipReason] = [
            .searchTextNotFound, .nameTooShort, .emptyName, .nameConflictInBatch, .nameUnchanged
        ]

        for skip in skips {
            #expect(!skip.userMessage.isEmpty, "\(skip) produced an empty message")
        }
    }

    @Test("Every failure produces a non-empty message")
    func failureMessages() {
        let failures: [RenameFailure] = [
            .targetExistsOnDisk, .targetFileExists, .illegalCharacters,
            .nameTooLong, .startsWithDot, .tradeFailed, .leftUnderTemporaryName("a_jetiny-1"),
            .underlying("EPERM")
        ]

        for failure in failures {
            #expect(!failure.userMessage.isEmpty, "\(failure) produced an empty message")
        }
    }
}
