#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#include <assert.h>
#include <stdio.h>
#include <unistd.h>

@protocol MockInvExport <JSExport>
- (void)invoke;
@end

@interface MockInv : NSObject <MockInvExport>
@property (nonatomic, assign) int calls;
@property (nonatomic, copy) void (^onInvoke)(void);
@end
@implementation MockInv
- (void)invoke { self.calls++; if (self.onInvoke) self.onInvoke(); }
@end

@protocol MockMgrExport <JSExport>
@property (nonatomic) BOOL isUILocked;
@property (nonatomic) BOOL isLockScreenVisible;
@property (nonatomic) BOOL isLockScreenActive;
@property (nonatomic) BOOL isUIUnlocking;
@end
@interface MockMgr : NSObject <MockMgrExport>
@property (nonatomic) BOOL isUILocked, isLockScreenVisible, isLockScreenActive, isUIUnlocking;
@end
@implementation MockMgr @end

@protocol MockAuthExport <JSExport>
@property (nonatomic) BOOL isAuthenticated;
@end
@interface MockAuth : NSObject <MockAuthExport>
@property (nonatomic) BOOL isAuthenticated;
@end
@implementation MockAuth @end

@protocol MockCoverExport <JSExport>
@property (nonatomic) BOOL isAuthenticated;
@property (nonatomic) BOOL isPasscodeLockVisible;
@property (nonatomic) BOOL didDismissSinceScreenOn;
@property (nonatomic) BOOL isInScreenOffMode;
@end
@interface MockCover : NSObject <MockCoverExport>
@property (nonatomic) BOOL isAuthenticated, isPasscodeLockVisible, didDismissSinceScreenOn, isInScreenOffMode;
@end
@implementation MockCover @end

@protocol MockCSMgrExport <JSExport>
@property (nonatomic) BOOL isPresented;
@property (nonatomic) BOOL isCoverSheetPresented;
@property (nonatomic) BOOL hasBeenDismissedSinceKeybagLock;
@property (nonatomic) BOOL hasBeenDismissedSinceKeybagLockAndAuthenticated;
@end
@interface MockCSMgr : NSObject <MockCSMgrExport>
@property (nonatomic) BOOL isPresented, isCoverSheetPresented, hasBeenDismissedSinceKeybagLock, hasBeenDismissedSinceKeybagLockAndAuthenticated;
@end
@implementation MockCSMgr @end

@protocol MockBioExport <JSExport>
@property (nonatomic) BOOL isMatchingEnabled;
@property (nonatomic) uint64_t biometricLockoutState;
@end
@interface MockBio : NSObject <MockBioExport>
@property (nonatomic) BOOL isMatchingEnabled;
@property (nonatomic) uint64_t biometricLockoutState;
@end
@implementation MockBio @end

static NSString *load_flx_js(void) {
    NSString *src = [NSString stringWithContentsOfFile:@"jinsb/FastLockX.m" encoding:NSUTF8StringEncoding error:nil];
    assert(src.length > 0);
    NSRange start = [src rangeOfString:@"static NSString *const kFLXNativeJS = @\n"];
    assert(start.location != NSNotFound);
    NSRange end = [src rangeOfString:@";\n\nNSString *fastlockx_native_js" options:0 range:NSMakeRange(NSMaxRange(start), src.length - NSMaxRange(start))];
    assert(end.location != NSNotFound);
    NSString *lit = [src substringWithRange:NSMakeRange(NSMaxRange(start), end.location - NSMaxRange(start))];
    NSMutableString *out = [NSMutableString string];
    for (NSString *line in [lit componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!t.length) continue;
        assert([t hasPrefix:@"\""] && [t hasSuffix:@"\""]);
        NSString *inner = [t substringWithRange:NSMakeRange(1, t.length - 2)];
        inner = [inner stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
        [out appendString:inner];
    }
    return out;
}

int main(void) {
    @autoreleasepool {
        NSString *js = load_flx_js();
        JSContext *ctx = [JSContext new];
        __block NSError *excErr = nil;
        ctx.exceptionHandler = ^(JSContext *c, JSValue *e) {
            fprintf(stderr, "JS Exception: %s\n", e.toString.UTF8String);
            excErr = [NSError errorWithDomain:@"JS" code:1 userInfo:nil];
        };

        MockMgr *mgr = [MockMgr new];
        MockAuth *auth = [MockAuth new];
        MockCover *cover = [MockCover new];
        MockCSMgr *csMgr = [MockCSMgr new];
        MockBio *bio = [MockBio new];
        MockInv *invIntent3 = [MockInv new];
        MockInv *invRetryOff = [MockInv new];
        MockInv *invRetryOn = [MockInv new];
        invIntent3.onInvoke = ^{
            mgr.isUILocked = NO;
            csMgr.isPresented = NO;
            csMgr.hasBeenDismissedSinceKeybagLockAndAuthenticated = YES;
            cover.didDismissSinceScreenOn = YES;
        };

        ctx[@"mgr"] = mgr;
        ctx[@"userAuth"] = auth;
        ctx[@"coord"] = [NSNull null];
        ctx[@"cover"] = cover;
        ctx[@"env"] = [NSNull null];
        ctx[@"csMgr"] = csMgr;
        ctx[@"bio"] = bio;
        ctx[@"cfgPulse"] = @YES;
        ctx[@"retryGapMs"] = @300;
        ctx[@"invIntent3"] = invIntent3;
        ctx[@"invIntent2"] = [NSNull null];
        ctx[@"invUnlock"] = [NSNull null];
        ctx[@"invUnlockEmpty"] = [NSNull null];
        ctx[@"invCoverDismiss"] = [NSNull null];
        ctx[@"invMesa"] = [NSNull null];
        ctx[@"invRetryOff"] = invRetryOff;
        ctx[@"invRetryOn"] = invRetryOn;

        [ctx evaluateScript:js];
        assert(excErr == nil);
        JSValue *tick = ctx[@"flxTick"];
        assert(tick && !tick.isUndefined);

        // 1. Locked, waiting for Face ID
        mgr.isUILocked = YES; mgr.isLockScreenVisible = YES; csMgr.isPresented = YES;
        auth.isAuthenticated = NO; cover.isInScreenOffMode = NO;
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"waiting-auth"]);
        assert(invIntent3.calls == 0);

        // 2. Face ID authenticates -> immediate dismiss
        auth.isAuthenticated = YES;
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"authed-dismiss"]);
        assert(invIntent3.calls == 1);
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"unlocked"]);

        // 3. Swipe down Notification Center while unlocked -> must NOT auto-dismiss
        mgr.isUILocked = YES; csMgr.isPresented = YES;
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"notification-center"]);
        assert(invIntent3.calls == 1);

        // 4. Screen turns off -> re-arms, then relocks and re-authenticates -> dismisses cleanly
        cover.isInScreenOffMode = YES;
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"screen-off"]);
        cover.isInScreenOffMode = NO;
        csMgr.hasBeenDismissedSinceKeybagLockAndAuthenticated = NO;
        cover.didDismissSinceScreenOn = NO;
        auth.isAuthenticated = NO;
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"waiting-auth"]);

        auth.isAuthenticated = YES;
        usleep(250000);
        assert([[tick callWithArguments:@[]].toString isEqualToString:@"authed-dismiss"]);
        assert(invIntent3.calls == 2);

        printf("FastLockX JSC state-machine tests PASSED (dismiss calls=%d)\n", invIntent3.calls);

        // 5. Verify all 3 source tweak scripts execute cleanly in JSC with stubbed jinsb runtime
        NSArray<NSString *> *paths = @[
            @"source/tweaks/NoAppLibrary/tweak.js",
            @"source/tweaks/NoTodayView/tweak.js",
            @"source/tweaks/FastLockX/tweak.js",
        ];
        for (NSString *sysVer in @[@"17.6", @"27.0"]) {
            for (NSString *path in paths) {
                JSContext *sc = [JSContext new];
                __block int swCalled = 0;
                __block int libControllersHooked = 0;
                sc.exceptionHandler = ^(JSContext *c, JSValue *e) {
                    fprintf(stderr, "Tweak JS Exception (%s, iOS %s): %s\n", path.UTF8String, sysVer.UTF8String, e.toString.UTF8String);
                    assert(0);
                };
                sc[@"device"] = @{ @"system": sysVer, @"model": @"iPhone17,1" };
                sc[@"log"] = ^(JSValue *a, JSValue *b) {};
                sc[@"always"] = ^(NSString *c, NSString *s, int v) {
                    if ([s isEqualToString:@"libraryViewControllersForIconManager:"]) libControllersHooked++;
                    return YES;
                };
                sc[@"views"] = ^(NSString *c) { return @[]; };
                sc[@"cls"] = ^(NSString *c) { return [NSNull null]; };
                sc[@"pref"] = ^(NSString *k) { return @YES; };
                sc[@"onPrefs"] = ^(JSValue *fn) {};
                sc[@"whenGone"] = ^(id o, NSString *s, int a) {};
                sc[@"every"] = ^(double s, JSValue *fn) {};
                sc[@"__flxApply"] = ^(BOOL a, BOOL p, double r) { return YES; };
                sc[@"onSwitch"] = ^(JSValue *fn) { swCalled++; [fn callWithArguments:@[@YES]]; [fn callWithArguments:@[@NO]]; };
                NSString *script = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
                assert(script.length > 0);
                [sc evaluateScript:script];
                assert(swCalled == 1);
                if ([path hasSuffix:@"NoAppLibrary/tweak.js"]) {
                    assert(libControllersHooked == ([sysVer isEqualToString:@"17.6"] ? 1 : 0));
                }
            }
        }
        printf("Source tweak JS runtime tests PASSED (3 tweaks x iOS 17/27)\n");
    }
    return 0;
}
