#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs a block inside @try/@catch. An Objective-C exception (AVAudioEngine raises these, and Swift's
/// do/catch cannot see them) comes back as an NSError instead of killing the app.
/// In Swift: `try ObjCGuard.run { ... }`.
@interface ObjCGuard : NSObject
+ (BOOL)run:(NS_NOESCAPE void (^)(void))block error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
