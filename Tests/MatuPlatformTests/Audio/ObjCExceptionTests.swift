import Foundation
import Testing
@testable import MatuPlatform

/// The safety net around Apple audio calls that raise Objective-C exceptions.
/// Why: an uncaught one aborts the app (it crashed Matu when the microphone
/// switched to AirPods); caught, it is an ordinary error the caller retries.
@Suite("Microphone: Objective-C exceptions")
struct ObjCExceptionTests {
    @Test func aRaisedExceptionBecomesAnError() {
        #expect(throws: ObjCException.self) {
            try catchingObjCException {
                NSException(name: .invalidArgumentException, reason: "format mismatch", userInfo: nil).raise()
            }
        }
        do {
            try catchingObjCException {
                NSException(name: .invalidArgumentException, reason: "format mismatch", userInfo: nil).raise()
            }
        } catch {
            #expect("\(error)".contains("format mismatch"))
        }
    }

    @Test func normalCodeRunsOnceAndThrowsNothing() throws {
        var runs = 0
        try catchingObjCException { runs += 1 }
        #expect(runs == 1)
    }

}
