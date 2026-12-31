#import "CarPlaySiri.h"
#import "Inject.h"
#import "Prefs.h"
#import "ViewController.h"
#include <objc/runtime.h>
#include <string.h>
#include <unistd.h>

static NSString *const kCPSProcess = @"CarPlay";
static NSString *const kCPSBundle = @"com.apple.CarPlayApp";
static NSString *const kCPSPrefNotification = @"AFPreferencesDidChangeNotification";

static uint64_t cps_sel(const inj_oneshot_t *ctx, const char *name) {
    uint64_t s = (uint64_t)(void *)sel_registerName(name);
    if (s) {
        uint64_t t = inject_oneshot_there(ctx, s);
        if (t != s) return t;
    }
    uint64_t fn = inject_oneshot_fn(ctx, "sel_registerName");
    if (!fn) return 0;
    return pump_call((Pump *)&ctx->pump, fn, 1, pump_cstr((Pump *)&ctx->pump, name));
}

static uint64_t cps_class(inj_oneshot_t *ctx, const char *name) {
    uint64_t fn = inject_oneshot_fn(ctx, "objc_getClass");
    if (!fn) return 0;
    return pump_call(&ctx->pump, fn, 1, pump_cstr(&ctx->pump, name));
}

static uint64_t cps_method(inj_oneshot_t *ctx, const char *className, const char *selName) {
    uint64_t cls = cps_class(ctx, className);
    uint64_t sel = cps_sel(ctx, selName);
    uint64_t fn = inject_oneshot_fn(ctx, "class_getInstanceMethod");
    if (!cls || !sel || !fn) return 0;
    return pump_call(&ctx->pump, fn, 2, cls, sel);
}

static uint64_t cps_imp(inj_oneshot_t *ctx, uint64_t method) {
    uint64_t fn = inject_oneshot_fn(ctx, "method_getImplementation");
    if (!method || !fn) return 0;
    return pump_call(&ctx->pump, fn, 1, method);
}

static uint64_t cps_cfstr(inj_oneshot_t *ctx, const char *s) {
    uint64_t fn = inject_oneshot_fn(ctx, "CFStringCreateWithCString");
    if (!fn || !s) return 0;
    return pump_call(&ctx->pump, fn, 3, 0ull, pump_cstr(&ctx->pump, s), 0x08000100ull);
}

static void cps_run_main_loop(inj_oneshot_t *ctx, double seconds) {
    uint64_t fn = inject_oneshot_fn(ctx, "CFRunLoopRunInMode");
    uint64_t mode = cps_cfstr(ctx, "kCFRunLoopDefaultMode");
    if (!fn || !mode) {
        if (mode) pump_call(&ctx->pump, inject_oneshot_fn(ctx, "CFRelease"), 1, mode);
        usleep((useconds_t)(seconds * 1000000.0));
        return;
    }
    Pump *p = &ctx->pump;
    pump_begin(p);
    uint8_t *f = (uint8_t *)pump_frame(p, 0);
    memset(f, 0, PUMP_FRAME);
    ((uint64_t *)f)[0] = mode;
    ((uint64_t *)f)[1] = 0;
    memcpy(f + 0x50, &seconds, 8);
    pump_set(p, 0, fn, -1, PUMP_FRAME);
    (void)pump_run(p, 1, 5000);
    pump_end(p);
    pump_call(p, inject_oneshot_fn(ctx, "CFRelease"), 1, mode);
}

static CarPlaySiriStatus cps_apply_in_session(inj_oneshot_t *ctx) {
    uint64_t monitorGetter = cps_method(ctx, "DBSiriMonitor", "siriEnabled");
    uint64_t assistantEnabled = cps_method(ctx, "AFPreferences", "assistantIsEnabled");
    uint64_t trueImp = cps_imp(ctx, cps_method(ctx, "NSObject", "allowsWeakReference"));
    uint64_t note = cps_cfstr(ctx, kCPSPrefNotification.UTF8String);
    uint64_t setImp = inject_oneshot_fn(ctx, "method_setImplementation");
    uint64_t msgSend = inject_oneshot_fn(ctx, "objc_msgSend");
    uint64_t cfRelease = inject_oneshot_fn(ctx, "CFRelease");

    app_log([NSString stringWithFormat:@"[CARPLAY] pid=%llu monitor=0x%llx assistant=0x%llx trueImp=0x%llx note=0x%llx",
             ctx->pid, monitorGetter, assistantEnabled, trueImp, note].UTF8String);

    if (!monitorGetter || !assistantEnabled || !trueImp || !note || !setImp || !msgSend) {
        if (note && cfRelease) pump_call(&ctx->pump, cfRelease, 1, note);
        return CarPlaySiriStatusUnsupported;
    }

    if (cps_imp(ctx, monitorGetter) != trueImp) {
        uint64_t old = pump_call(&ctx->pump, setImp, 2, monitorGetter, trueImp);
        if (!old || cps_imp(ctx, monitorGetter) != trueImp) {
            if (cfRelease) pump_call(&ctx->pump, cfRelease, 1, note);
            return CarPlaySiriStatusFailed;
        }
    }

    uint64_t origAssistant = pump_call(&ctx->pump, setImp, 2, assistantEnabled, trueImp);
    if (!origAssistant) {
        if (cfRelease) pump_call(&ctx->pump, cfRelease, 1, note);
        return CarPlaySiriStatusFailed;
    }

    uint64_t centerCls = cps_class(ctx, "NSNotificationCenter");
    uint64_t defSel = cps_sel(ctx, "defaultCenter");
    uint64_t postSel = cps_sel(ctx, "postNotificationName:object:");
    uint64_t center = (centerCls && defSel) ? pump_call(&ctx->pump, msgSend, 2, centerCls, defSel) : 0;
    BOOL posted = NO;
    if (center && postSel) {
        pump_call(&ctx->pump, msgSend, 4, center, postSel, note, 0ull);
        posted = YES;
    }

    cps_run_main_loop(ctx, 1.5);

    if (origAssistant != trueImp) {
        pump_call(&ctx->pump, setImp, 2, assistantEnabled, origAssistant);
    }
    if (cfRelease) pump_call(&ctx->pump, cfRelease, 1, note);
    app_log([NSString stringWithFormat:@"[CARPLAY] notification posted=%d assistantIsEnabled restored", posted].UTF8String);
    return posted ? CarPlaySiriStatusApplied : CarPlaySiriStatusFailed;
}

NSString *carplaysiri_status_message(CarPlaySiriStatus status) {
    switch (status) {
        case CarPlaySiriStatusApplied:
            return T(@"CarPlay works without Siri until the car disconnects.");
        case CarPlaySiriNotConnected:
            return T(@"CarPlay is not running right now. Connect to your car so the display shows CarPlay Not Available, then tap again.");
        case CarPlaySiriUnsupported:
            return T(@"This iOS version has no CarPlay Siri check jinsb knows.");
        case CarPlaySiriFailed:
            return T(@"Could not attach to CarPlay. Check the Log tab for details.");
    }
}

void carplaysiri_apply(void (^done)(CarPlaySiriStatus status, NSString *message)) {
    void (^finish)(CarPlaySiriStatus) = ^(CarPlaySiriStatus st) {
        NSString *msg = carplaysiri_status_message(st);
        app_log([NSString stringWithFormat:@"[CARPLAY] %@", msg].UTF8String);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(st, msg);
        });
    };

    if ([(id)MainViewController.shared respondsToSelector:@selector(busy)] &&
        [[MainViewController.shared valueForKey:@"busy"] boolValue]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *msg = T(@"Wait for the current injection to finish first.");
            if (done) done(CarPlaySiriStatusFailed, msg);
        });
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        inj_oneshot_t ctx;
        if (inject_oneshot_open(kCPSProcess.UTF8String, kCPSBundle.UTF8String, "carplay", &ctx)) {
            finish(ctx.not_found ? CarPlaySiriStatusNotConnected : CarPlaySiriStatusFailed);
            return;
        }
        CarPlaySiriStatus st = cps_apply_in_session(&ctx);
        inject_oneshot_close(&ctx);
        finish(st);
    });
}
