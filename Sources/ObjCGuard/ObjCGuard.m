#import "ObjCGuard.h"

@implementation ObjCGuard
+ (BOOL)run:(NS_NOESCAPE void (^)(void))block error:(NSError **)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *reason = exception.reason ?: exception.name;
            *error = [NSError errorWithDomain:@"FlowBetter.ObjCException" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: reason,
                                                @"name": exception.name}];
        }
        return NO;
    }
}
@end
