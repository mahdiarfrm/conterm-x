import Foundation
import Sparkle
import Testing
@testable import ContermX

struct UpdateCheckerTests {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()

    @Test func withoutAKeyThereAreNoUpdates() {
        #expect(!UpdateChecker.offers(key: nil, isTest: false, testFeed: nil))
        #expect(!UpdateChecker.offers(key: "", isTest: false, testFeed: nil))
        #expect(!UpdateChecker.offers(key: "c2hvcnQ=", isTest: false, testFeed: nil))
        #expect(UpdateChecker.offers(key: key, isTest: false, testFeed: nil))
    }

    @Test func aTestCopyOnlyLooksAtAFeedOfItsOwn() {
        #expect(!UpdateChecker.offers(key: key, isTest: true, testFeed: nil))
        #expect(UpdateChecker.offers(key: key, isTest: true, testFeed: "http://localhost/appcast.xml"))
        #expect(!UpdateChecker.offers(key: "", isTest: true, testFeed: "http://localhost/appcast.xml"))
    }

    @Test func aBadSignatureIsToldFromOtherFailures() {
        func failure(_ code: SUError, _ cause: NSError? = nil) -> NSError {
            NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: cause.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        }
        #expect(UpdateChecker.isForged(failure(.signatureError)))
        #expect(UpdateChecker.isForged(failure(.installationError, failure(.validationError))))
        #expect(!UpdateChecker.isForged(failure(.downloadError)))
        #expect(!UpdateChecker.isForged(NSError(domain: NSURLErrorDomain, code: 3001)))
    }
}
