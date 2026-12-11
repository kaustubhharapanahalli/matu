#import "MatuObjC.h"

NSErrorDomain const MatuObjCExceptionDomain = @"app.matu.objc-exception";

BOOL MatuTry(NS_NOESCAPE void (^block)(void), NSError *_Nullable *_Nullable error) {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *reason = exception.reason ?: @"no reason given";
            *error = [NSError errorWithDomain:MatuObjCExceptionDomain
                                         code:1
                                     userInfo:@{
                                         NSLocalizedDescriptionKey :
                                             [NSString stringWithFormat:@"%@: %@", exception.name, reason],
                                     }];
        }
        return NO;
    }
}
