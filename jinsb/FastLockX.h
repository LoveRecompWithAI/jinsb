#import <Foundation/Foundation.h>

BOOL fastlockx_apply(BOOL active, BOOL pulse, double retrySeconds);
void fastlockx_teardown(void);
NSString *fastlockx_native_js(void);
