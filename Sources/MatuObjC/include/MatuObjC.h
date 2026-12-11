#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The error domain for an Objective-C exception caught by `MatuTry`.
FOUNDATION_EXPORT NSErrorDomain const MatuObjCExceptionDomain;

/// Runs `block`, and turns an Objective-C exception it raises into an error.
///
/// Why it exists: some Apple audio calls report a bad state by raising an
/// `NSException` rather than returning an error. `-[AVAudioNode
/// installTapOnBus:...]` raises one when the device's format changed under
/// it (switching to AirPods), and Swift cannot catch it, so the app crashed.
/// Use only around such a call, and only where the state it leaves is safe.
/// - Returns: `YES` when the block returned normally; `NO` with `error` set
///   (domain `MatuObjCExceptionDomain`, the exception's name and reason in
///   the description) when it raised.
BOOL MatuTry(NS_NOESCAPE void (^block)(void), NSError *_Nullable *_Nullable error)
    NS_REFINED_FOR_SWIFT;

NS_ASSUME_NONNULL_END
