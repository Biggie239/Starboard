import Foundation
import Testing
@testable import BoardifyCore

struct ErrorLogSummaryTests {
    @Test("the summary of a file error names its kind and code, never the path")
    func fileErrorKeepsThePathOut() {
        let url = URL(fileURLWithPath: "/private/var/tmp/Angebot Müller.pdf")
        let error = CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path, NSURLErrorKey: url])

        #expect(error.logSummary == "NSCocoaErrorDomain 4")
        #expect(error.logSummary.contains("Müller") == false)
    }

    @Test("the summary of an app error names its type")
    func appErrorNamesItsType() {
        let error = BoardRepositoryError.attachmentTooLarge

        #expect(error.logSummary.hasPrefix("BoardifyCore.BoardRepositoryError "))
    }

    @Test("an app error that carries a file name keeps it out of the summary")
    func appErrorPayloadStaysOut() {
        let error = WorkspaceBackupError.attachmentDataUnavailable("Angebot Müller.pdf")

        #expect(error.logSummary.contains("Müller") == false)
    }

    @Test("an error with a freely chosen domain is summarised without its domain and code")
    func unknownDomainStaysOut() {
        let error = NSError(domain: "Angebot Müller.pdf", code: 123_456_789)

        #expect(error.logSummary == "unknown")
    }

    @Test("an error type that sets its own domain and code is summarised by its type name only")
    func customDomainAndCodeStayOut() {
        let error = SelfDescribingError()

        #expect(error.logSummary.hasSuffix("SelfDescribingError"))
        #expect(error.logSummary.contains("Müller") == false)
        #expect(error.logSummary.contains("123") == false)
    }

    @Test("an error type that names itself as its domain still keeps its own code out")
    func ownCodeUnderTheTypeNameStaysOut() {
        let error = MatchingDomainError()

        #expect(error.logSummary.hasSuffix("MatchingDomainError"))
        #expect(error.logSummary.contains("123") == false)
    }
}

private struct MatchingDomainError: CustomNSError {
    static var errorDomain: String { String(reflecting: Self.self) }
    var errorCode: Int { 123_456_789 }
}

private struct SelfDescribingError: CustomNSError {
    static var errorDomain: String { "Angebot Müller.pdf" }
    var errorCode: Int { 123_456_789 }
}
