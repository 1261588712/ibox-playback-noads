#import <Foundation/Foundation.h>
#include <assert.h>

@interface IBSmokeFixture : NSObject
+ (int)getKey1:(id)key now:(id)now;
@end
@implementation IBSmokeFixture
+ (int)getKey1:(id)key now:(id)now {
    (void)key; (void)now;
    return -7;
}
@end

int main(void) {
    @autoreleasepool {
        // Let the production constructor's main-queue block execute.
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        assert([IBSmokeFixture getKey1:nil now:nil] == -7);
        NSLog(@"macOS dynamic-load smoke PASS: non-target host untouched");
    }
    return 0;
}
