import Foundation
import MatuObjC

/// An Objective-C exception raised by an Apple framework call, caught.
struct ObjCException: Error, CustomStringConvertible {
    /// The exception's name and reason.
    let description: String
}

/// Runs `body`, turning an Objective-C exception it raises into a thrown
/// ``ObjCException``.
///
/// Why: `installTap` raises rather than returning an error when the input
/// device changes format under it, and Swift cannot catch that, so a switch
/// to AirPods crashed Matu. Wrap only calls that raise on a bad state the
/// caller can retry from; an exception that means a programming error
/// should still crash.
/// - Parameter body: The call to guard.
/// - Throws: ``ObjCException`` when `body` raised.
func catchingObjCException(_ body: () -> Void) throws {
    var error: NSError?
    if !__MatuTry(body, &error) {
        throw ObjCException(description: error?.localizedDescription ?? "Objective-C exception")
    }
}
