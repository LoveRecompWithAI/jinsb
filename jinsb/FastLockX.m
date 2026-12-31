#import "FastLockX.h"
#import "Bridge.h"
#include <dlfcn.h>
#include <math.h>
#include <string.h>

static const uint64_t kFLXUnlockSource = 17;
static const uint64_t kFLXUnlockIntentUnlock = 2;
static const uint64_t kFLXUnlockIntentDismiss = 3;

static const char *const kFLXJSTimerKey = "jinsbFastLockXJSTimer";
static const char *const kFLXJSNotifObserverKey = "jinsbFastLockXJSNotifObserver";
static const char *const kFLXJSTickInvKey = "jinsbFastLockXJSTickInv";
static const char *const kFLXJSContextKey = "jinsbFastLockXJSContext";

typedef struct {
    const void *data;
    size_t size;
} FLXInvArg;

typedef struct {
    const char *name;
    const char *typeEnc;
    bool readonly;
    const char *getterName;
} FLXJSPropSpec;

static NSString *const kFLXNativeJS = @
"var _flxLastDismissMs = 0;\n"
"var _flxLastPulseMs = 0;\n"
"var _flxPulseWaitingOn = false;\n"
"var _flxArmedForUnlock = true;\n"
"function _flxStillLocked() {\n"
"  if (mgr) { try { if (mgr.isUILocked) return true; } catch(e) {} }\n"
"  if (csMgr) { try { if (csMgr.isPresented || csMgr.isCoverSheetPresented) return true; } catch(e) {} }\n"
"  return false;\n"
"}\n"
"function _flxAuthed() {\n"
"  if (userAuth) { try { if (userAuth.isAuthenticated) return true; } catch(e) {} }\n"
"  if (coord) { try { if (coord.isAuthenticated) return true; } catch(e) {} }\n"
"  if (cover) { try { if (cover.isAuthenticated) return true; } catch(e) {} }\n"
"  if (env) { try { if (env.isAuthenticated) return true; } catch(e) {} }\n"
"  return false;\n"
"}\n"
"function _flxIsNotificationCenter() {\n"
"  if (csMgr) {\n"
"    try {\n"
"      var authDismissed = csMgr.hasBeenDismissedSinceKeybagLockAndAuthenticated;\n"
"      if (typeof authDismissed === 'boolean') {\n"
"        if (!authDismissed) return false;\n"
"        var screenOnDismissed = cover ? cover.didDismissSinceScreenOn : undefined;\n"
"        if (typeof screenOnDismissed === 'boolean' && !screenOnDismissed) return false;\n"
"        return true;\n"
"      }\n"
"      var keybagDismissed = csMgr.hasBeenDismissedSinceKeybagLock;\n"
"      if (typeof keybagDismissed === 'boolean') {\n"
"        if (!keybagDismissed) return false;\n"
"        var screenOnDismissed2 = cover ? cover.didDismissSinceScreenOn : undefined;\n"
"        if (typeof screenOnDismissed2 === 'boolean' && !screenOnDismissed2) return false;\n"
"        return true;\n"
"      }\n"
"    } catch(e) {}\n"
"  }\n"
"  if (cover) {\n"
"    try {\n"
"      if (typeof cover.didDismissSinceScreenOn === 'boolean') {\n"
"        return !!cover.didDismissSinceScreenOn && !_flxArmedForUnlock;\n"
"      }\n"
"    } catch(e) {}\n"
"  }\n"
"  return !_flxArmedForUnlock;\n"
"}\n"
"function flxTick() {\n"
"  var locked = false;\n"
"  if (mgr) { try { locked = !!mgr.isUILocked; } catch(e) {} }\n"
"  var presented = false;\n"
"  if (csMgr) { try { presented = !!(csMgr.isPresented || csMgr.isCoverSheetPresented); } catch(e) {} }\n"
"  var screenOff = false;\n"
"  if (env) { try { if (env.isInScreenOffMode) screenOff = true; } catch(e) {} }\n"
"  if (!screenOff && cover) { try { if (cover.isInScreenOffMode) screenOff = true; } catch(e) {} }\n"
"  var now = Date.now();\n"
"  var authed = _flxAuthed();\n"
"  if (screenOff) {\n"
"    _flxArmedForUnlock = true;\n"
"    _flxPulseWaitingOn = false;\n"
"    return 'screen-off';\n"
"  }\n"
"  if (!authed) {\n"
"    _flxArmedForUnlock = true;\n"
"  } else {\n"
"    if (!locked && !presented) {\n"
"      _flxArmedForUnlock = false;\n"
"      _flxPulseWaitingOn = false;\n"
"      return 'unlocked';\n"
"    }\n"
"    if (_flxIsNotificationCenter()) {\n"
"      _flxPulseWaitingOn = false;\n"
"      return 'notification-center';\n"
"    }\n"
"  }\n"
"  if (authed) {\n"
"    _flxPulseWaitingOn = false;\n"
"    var unlocking = false;\n"
"    if (mgr) { try { unlocking = !!mgr.isUIUnlocking; } catch(e) {} }\n"
"    if (!unlocking && (now - _flxLastDismissMs) >= 220) {\n"
"      _flxLastDismissMs = now;\n"
"      if (invIntent3) { try { invIntent3.invoke(); } catch(e) {} }\n"
"      if (_flxStillLocked() && invUnlock) { try { invUnlock.invoke(); } catch(e) {} }\n"
"      if (_flxStillLocked() && invCoverDismiss) { try { invCoverDismiss.invoke(); } catch(e) {} }\n"
"      if (_flxStillLocked() && invIntent2) { try { invIntent2.invoke(); } catch(e) {} }\n"
"      if (_flxStillLocked() && invUnlockEmpty) { try { invUnlockEmpty.invoke(); } catch(e) {} }\n"
"      if (_flxStillLocked() && invMesa) { try { invMesa.invoke(); } catch(e) {} }\n"
"    }\n"
"    return 'authed-dismiss';\n"
"  }\n"
"  if (cfgPulse && invRetryOff && invRetryOn) {\n"
"    var visible = false;\n"
"    if (mgr) { try { visible = !!mgr.isLockScreenVisible; } catch(e) {} }\n"
"    if (!visible && presented) visible = true;\n"
"    var passcodeVis = false;\n"
"    if (cover) { try { passcodeVis = !!cover.isPasscodeLockVisible; } catch(e) {} }\n"
"    var matching = true;\n"
"    var lockout = 0;\n"
"    if (bio) {\n"
"      try { matching = !!bio.isMatchingEnabled; } catch(e) {}\n"
"      try { lockout = bio.biometricLockoutState || 0; } catch(e) {}\n"
"    }\n"
"    if (visible && !passcodeVis && lockout === 0) {\n"
"      if (_flxPulseWaitingOn) {\n"
"        if ((now - _flxLastPulseMs) >= retryGapMs) {\n"
"          _flxPulseWaitingOn = false;\n"
"          _flxLastPulseMs = now;\n"
"          try { invRetryOn.invoke(); } catch(e) {}\n"
"        }\n"
"      } else if (!matching && (now - _flxLastPulseMs) >= 1200) {\n"
"        _flxLastPulseMs = now;\n"
"        _flxPulseWaitingOn = true;\n"
"        try { invRetryOff.invoke(); } catch(e) {}\n"
"      }\n"
"    }\n"
"  }\n"
"  return 'waiting-auth';\n"
"}\n";

NSString *fastlockx_native_js(void) { return kFLXNativeJS; }

static BOOL flx_obj_ok(uint64_t p) { return p > 0x10000ull && !(p >> 63); }
static BOOL flx_val_ok(uint64_t p) { return p != 0; }
static BOOL flx_responds(uint64_t obj, const char *selName) {
    if (!flx_obj_ok(obj) || !selName) return NO;
    return (rl_m(obj, "respondsToSelector:", 1, rl_sel(selName)) & 1) != 0;
}

static uint64_t flx_remote_strdup(const char *s) {
    if (!s) return 0;
    return rl_c("strdup", 1, rl_cstr(s));
}

static uint64_t flx_nsstr(const char *s) {
    if (!s) return 0;
    uint64_t cls = rl_class("NSString");
    return cls ? rl_m_retained(cls, "stringWithUTF8String:", 1, rl_cstr(s)) : 0;
}

static uint64_t flx_shared_instance(const char *className) {
    uint64_t cls = rl_class(className);
    if (!flx_obj_ok(cls)) return 0;
    if (flx_responds(cls, "sharedInstance")) return rl_m(cls, "sharedInstance", 0);
    return 0;
}

static uint64_t flx_ivar_ptr(uint64_t obj, const char *ivarName) {
    if (!flx_obj_ok(obj) || !ivarName) return 0;
    uint64_t cls = rl_c("object_getClass", 1, obj);
    uint64_t ivar = cls ? rl_c("class_getInstanceVariable", 2, cls, rl_cstr(ivarName)) : 0;
    if (!ivar) return 0;
    uint64_t off = rl_c("ivar_getOffset", 1, ivar);
    uint64_t t = 0; uint64_t *l = rl_scratch(8, &t);
    rl_c("memcpy", 3, t, obj + off, 8ull);
    return *l;
}

static uint64_t flx_user_auth_controller(uint64_t manager) {
    uint64_t ua = flx_ivar_ptr(manager, "_userAuthController");
    if (!flx_obj_ok(ua) && flx_responds(manager, "userAuthController")) {
        ua = rl_m(manager, "userAuthController", 0);
    }
    if (!flx_obj_ok(ua)) ua = flx_shared_instance("SBFUserAuthenticationController");
    return ua;
}

static uint64_t flx_coversheet_presentation_manager(void) {
    uint64_t cls = rl_class("SBCoverSheetPresentationManager");
    uint64_t mgr = 0;
    if (flx_obj_ok(cls)) {
        if (flx_responds(cls, "sharedInstanceForMainDisplayIfExists")) {
            mgr = rl_m_retained(cls, "sharedInstanceForMainDisplayIfExists", 0);
        }
        if (!flx_obj_ok(mgr) && flx_responds(cls, "sharedInstanceForMainDisplay")) {
            rl_release_later(mgr);
            mgr = rl_m_retained(cls, "sharedInstanceForMainDisplay", 0);
        }
        if (!flx_obj_ok(mgr) && flx_responds(cls, "sharedInstance")) {
            rl_release_later(mgr);
            mgr = rl_m_retained(cls, "sharedInstance", 0);
        }
    }
    if (!flx_obj_ok(mgr)) {
        rl_release_later(mgr);
        mgr = 0;
        uint64_t appCls = rl_class("UIApplication");
        uint64_t app = appCls ? rl_m_retained(appCls, "sharedApplication", 0) : 0;
        uint64_t scenes = flx_responds(app, "connectedScenes") ? rl_m_retained(app, "connectedScenes", 0) : 0;
        uint64_t arr = flx_responds(scenes, "allObjects") ? rl_m_retained(scenes, "allObjects", 0) : 0;
        uint64_t n = arr ? rl_m(arr, "count", 0) : 0;
        for (uint64_t i = 0; i < n && !flx_obj_ok(mgr); i++) {
            uint64_t sc = rl_m_retained(arr, "objectAtIndex:", 1, i);
            if (flx_responds(sc, "coverSheetPresentationManager")) {
                mgr = rl_m_retained(sc, "coverSheetPresentationManager", 0);
            }
            if (!flx_obj_ok(mgr) && flx_responds(sc, "_sbWindowScene")) {
                rl_release_later(mgr);
                uint64_t sbws = rl_m_retained(sc, "_sbWindowScene", 0);
                if (flx_responds(sbws, "coverSheetPresentationManager")) {
                    mgr = rl_m_retained(sbws, "coverSheetPresentationManager", 0);
                } else {
                    mgr = 0;
                }
                rl_release_later(sbws);
            }
            rl_release_later(sc);
        }
        rl_release_later(arr);
        rl_release_later(scenes);
        rl_release_later(app);
    }
    return mgr; // +1 retained (or 0); caller releases
}

static uint64_t flx_assoc_get(uint64_t owner, const char *keyName) {
    if (!flx_obj_ok(owner) || !keyName) return 0;
    return rl_c("objc_getAssociatedObject", 2, owner, rl_sel(keyName));
}

static void flx_assoc_set(uint64_t owner, const char *keyName, uint64_t object) {
    if (!flx_obj_ok(owner) || !keyName) return;
    rl_c("objc_setAssociatedObject", 4, owner, rl_sel(keyName), object, 1ull /* OBJC_ASSOCIATION_RETAIN_NONATOMIC */);
}

static uint64_t flx_invocation(uint64_t target, const char *selName, const FLXInvArg *args, size_t count) {
    if (!flx_obj_ok(target) || !selName) return 0;
    uint64_t sel = rl_sel(selName);
    if (!sel || !flx_responds(target, selName)) return 0;
    uint64_t sig = rl_m_retained(target, "methodSignatureForSelector:", 1, sel);
    if (!flx_obj_ok(sig)) return 0;
    uint64_t nargs = rl_m(sig, "numberOfArguments", 0);
    if (nargs < count + 2) { rl_release_later(sig); return 0; }
    uint64_t invCls = rl_class("NSInvocation");
    uint64_t inv = invCls ? rl_m_retained(invCls, "invocationWithMethodSignature:", 1, sig) : 0;
    rl_release_later(sig);
    if (!flx_obj_ok(inv)) return 0;
    rl_m(inv, "setTarget:", 1, target);
    rl_m(inv, "setSelector:", 1, sel);
    for (size_t i = 0; i < count; i++) {
        size_t sz = args[i].size > 8 ? args[i].size : 8;
        uint64_t bufT = 0; void *bufL = rl_scratch(sz, &bufT);
        if (args[i].data && args[i].size) memcpy(bufL, args[i].data, args[i].size);
        rl_m(inv, "setArgument:atIndex:", 2, bufT, (uint64_t)i + 2);
    }
    rl_m(inv, "retainArguments", 0);
    return inv; // +1 retained; caller calls rl_release_later(inv) when stored
}

static void flx_remove_assoc_observer(uint64_t owner, const char *keyName) {
    uint64_t obs = flx_assoc_get(owner, keyName);
    if (flx_obj_ok(obs)) {
        uint64_t centerCls = rl_class("NSNotificationCenter");
        uint64_t center = centerCls ? rl_m_retained(centerCls, "defaultCenter", 0) : 0;
        if (flx_responds(center, "removeObserver:")) rl_m(center, "removeObserver:", 1, obs);
        rl_release_later(center);
    }
    flx_assoc_set(owner, keyName, 0);
}

static BOOL flx_register_assoc_observer(uint64_t owner, const char *keyName, uint64_t observer,
                                        const char *const *names, size_t count) {
    if (!flx_obj_ok(owner) || !flx_obj_ok(observer) || !names || !count) return NO;
    flx_remove_assoc_observer(owner, keyName);
    uint64_t centerCls = rl_class("NSNotificationCenter");
    uint64_t center = centerCls ? rl_m_retained(centerCls, "defaultCenter", 0) : 0;
    uint64_t invokeSel = rl_sel("invoke");
    if (!flx_obj_ok(center) || !invokeSel || !flx_responds(center, "addObserver:selector:name:object:")) {
        rl_release_later(center);
        return NO;
    }
    for (size_t i = 0; i < count; i++) {
        uint64_t nstr = flx_nsstr(names[i]);
        if (!nstr) continue;
        rl_m(center, "addObserver:selector:name:object:", 4, observer, invokeSel, nstr, 0ull);
        rl_release_later(nstr);
    }
    rl_release_later(center);
    flx_assoc_set(owner, keyName, observer);
    return YES;
}

static void flx_invalidate_assoc_timer(uint64_t owner, const char *keyName) {
    uint64_t timer = flx_assoc_get(owner, keyName);
    if (flx_obj_ok(timer) && flx_responds(timer, "invalidate")) {
        rl_m(timer, "invalidate", 0);
    }
    flx_assoc_set(owner, keyName, 0);
}

static BOOL flx_schedule_invocation_timer(uint64_t owner, const char *keyName, double interval,
                                          double tolerance, uint64_t invocation, uint64_t *outTimer) {
    if (outTimer) *outTimer = 0;
    if (!flx_obj_ok(owner) || !flx_obj_ok(invocation) || !isfinite(interval) || interval <= 0.0) return NO;
    flx_invalidate_assoc_timer(owner, keyName);
    uint64_t timerCls = rl_class("NSTimer");
    if (!flx_obj_ok(timerCls) || !flx_responds(timerCls, "scheduledTimerWithTimeInterval:invocation:repeats:")) return NO;

    uint64_t msgSend = rl_fn("objc_msgSend");
    uint8_t f[RL_FRAME] = {0}, r[RL_FRAME] = {0};
    RL_X(f, 0) = timerCls;
    RL_X(f, 1) = rl_sel("scheduledTimerWithTimeInterval:invocation:repeats:");
    memcpy(RL_Q(f, 0), &interval, 8);
    RL_X(f, 2) = invocation;
    RL_X(f, 3) = 1;
    if (rl_raw(msgSend, f, RL_FRAME, r, 1) || !flx_obj_ok(RL_X(r, 0))) return NO;
    uint64_t timer = RL_X(r, 0);

    if (isfinite(tolerance) && tolerance >= 0.0 && flx_responds(timer, "setTolerance:")) {
        memset(f, 0, RL_FRAME); memset(r, 0, RL_FRAME);
        RL_X(f, 0) = timer;
        RL_X(f, 1) = rl_sel("setTolerance:");
        memcpy(RL_Q(f, 0), &tolerance, 8);
        rl_raw(msgSend, f, RL_FRAME, r, 0);
    }

    uint64_t rlCls = rl_class("NSRunLoop");
    uint64_t loop = flx_responds(rlCls, "mainRunLoop") ? rl_m_retained(rlCls, "mainRunLoop", 0) : 0;
    uint64_t mode = flx_nsstr("kCFRunLoopCommonModes");
    if (flx_obj_ok(loop) && mode && flx_responds(loop, "addTimer:forMode:")) {
        rl_m(loop, "addTimer:forMode:", 2, timer, mode);
    }
    rl_release_later(loop);
    rl_release_later(mode);

    flx_assoc_set(owner, keyName, timer);
    if (outTimer) *outTimer = timer;
    rl_release_later(timer);
    return YES;
}

static const char *flx_getter_sig(const char *t) {
    if (!t) return "@16@0:8";
    if (!strcmp(t, "Q")) return "Q16@0:8";
    if (!strcmp(t, "q")) return "q16@0:8";
    if (!strcmp(t, "B")) return "B16@0:8";
    return "@16@0:8";
}

static BOOL flx_export_js_protocol(uint64_t jsExportProto, const char *protoName, uint64_t targetCls,
                                   const FLXJSPropSpec *props, size_t propCount,
                                   const char *const *voidMethods, size_t voidCount) {
    if (!jsExportProto || !protoName || !flx_obj_ok(targetCls)) return NO;
    uint64_t proto = rl_c("objc_getProtocol", 1, rl_cstr(protoName));
    if (proto) {
        rl_c("class_addProtocol", 2, targetCls, proto);
        return YES;
    }
    proto = rl_c("objc_allocateProtocol", 1, rl_cstr(protoName));
    if (!proto) return NO;
    rl_c("protocol_addProtocol", 2, proto, jsExportProto);

    uint64_t kT = rl_cstr("T"), kN = rl_cstr("N"), kR = rl_cstr("R"), kG = rl_cstr("G"), kEmpty = rl_cstr("");
    uint64_t extPtrs[32] = {0};
    size_t extCount = 0;
    uint64_t firstSel = 0;

    for (size_t i = 0; i < propCount && extCount < 32; i++) {
        const char *gName = props[i].getterName ? props[i].getterName : props[i].name;
        uint64_t gSel = rl_sel(gName);
        if (!gSel || !rl_c("class_getInstanceMethod", 2, targetCls, gSel)) continue;

        uint64_t pairsT = 0; uint64_t *pairsL = rl_scratch(8 * 8, &pairsT);
        unsigned int ac = 0;
        pairsL[ac * 2 + 0] = kT; pairsL[ac * 2 + 1] = rl_cstr(props[i].typeEnc); ac++;
        pairsL[ac * 2 + 0] = kN; pairsL[ac * 2 + 1] = kEmpty; ac++;
        if (props[i].readonly) { pairsL[ac * 2 + 0] = kR; pairsL[ac * 2 + 1] = kEmpty; ac++; }
        if (props[i].getterName) { pairsL[ac * 2 + 0] = kG; pairsL[ac * 2 + 1] = rl_cstr(props[i].getterName); ac++; }
        rl_c("protocol_addProperty", 6, proto, rl_cstr(props[i].name), pairsT, (uint64_t)ac, 1ull, 1ull);

        uint64_t gSig = flx_remote_strdup(flx_getter_sig(props[i].typeEnc));
        if (gSig) {
            rl_c("protocol_addMethodDescription", 5, proto, gSel, gSig, 1ull, 1ull);
            extPtrs[extCount++] = gSig;
            if (!firstSel) firstSel = gSel;
        }
    }
    for (size_t i = 0; i < voidCount && extCount < 32; i++) {
        uint64_t mSel = rl_sel(voidMethods[i]);
        if (!mSel) continue;
        uint64_t mSig = flx_remote_strdup("v16@0:8");
        if (mSig) {
            rl_c("protocol_addMethodDescription", 5, proto, mSel, mSig, 1ull, 1ull);
            extPtrs[extCount++] = mSig;
            if (!firstSel) firstSel = mSel;
        }
    }

    uint64_t psT = 0; uint32_t *psL = rl_scratch(8, &psT);
    rl_c("memcpy", 3, psT, proto + 0x40, 4ull);
    uint32_t protoSize = *psL;
    rl_log(@"[FLX] protocol %s size=0x%x ext=%zu", protoName, protoSize, extCount);
    if (extCount > 0 && protoSize >= 0x50 && protoSize <= 0x200) {
        uint64_t extArr = rl_c("calloc", 2, (uint64_t)extCount, 8ull);
        if (extArr) {
            uint64_t extBufT = 0; void *extBufL = rl_scratch(extCount * 8, &extBufT);
            memcpy(extBufL, extPtrs, extCount * 8);
            rl_c("memcpy", 3, extArr, extBufT, (uint64_t)extCount * 8);
            uint64_t ptrT = 0; uint64_t *ptrL = rl_scratch(8, &ptrT); *ptrL = extArr;
            rl_c("memcpy", 3, proto + 0x48, ptrT, 8ull);
        }
    }

    rl_c("objc_registerProtocol", 1, proto);
    if (firstSel) {
        uint64_t enc = rl_c("_protocol_getMethodTypeEncoding", 4, proto, firstSel, 1ull, 1ull);
        if (!enc) {
            rl_log(@"[FLX] _protocol_getMethodTypeEncoding failed for %s", protoName);
            return NO;
        }
    }
    rl_c("class_addProtocol", 2, targetCls, proto);
    return extCount > 0;
}

static void flx_js_set_global(uint64_t ctx, const char *key, uint64_t obj) {
    if (!flx_obj_ok(ctx) || !key) return;
    uint64_t k = flx_nsstr(key);
    if (!k) return;
    rl_m(ctx, "setObject:forKeyedSubscript:", 2, obj, k);
    rl_release_later(k);
}

static uint64_t flx_unlock_options(BOOL simulateSwipe) {
    uint64_t dictCls = rl_class("NSMutableDictionary");
    uint64_t opt = dictCls ? rl_m_retained(dictCls, "dictionary", 0) : 0;
    if (!flx_obj_ok(opt)) return 0;
    if (simulateSwipe) {
        uint64_t num = rl_m_retained(rl_class("NSNumber"), "numberWithBool:", 1, 1ull);
        uint64_t key = flx_nsstr("SBUIUnlockOptionsSimulateSwipeToUnlock");
        if (flx_val_ok(num) && key) rl_m(opt, "setObject:forKey:", 2, num, key);
        rl_release_later(num);
        rl_release_later(key);
    }
    return opt; // +1 retained
}

static uint64_t flx_build_intent_inv(uint64_t manager, uint64_t coord, uint64_t intent) {
    if (!flx_obj_ok(manager) || !flx_obj_ok(coord) ||
        !flx_responds(manager, "biometricAuthenticationCoordinator:requestsUnlockWithIntent:")) return 0;
    FLXInvArg args[] = { { &coord, sizeof(coord) }, { &intent, sizeof(intent) } };
    return flx_invocation(manager, "biometricAuthenticationCoordinator:requestsUnlockWithIntent:", args, 2);
}

static uint64_t flx_build_unlock_inv(uint64_t manager, BOOL withOptions) {
    if (!flx_obj_ok(manager) || !flx_responds(manager, "unlockUIFromSource:withOptions:")) return 0;
    uint64_t options = withOptions ? flx_unlock_options(YES) : rl_m_retained(rl_class("NSDictionary"), "dictionary", 0);
    if (!flx_obj_ok(options)) { rl_release_later(options); return 0; }
    uint64_t src = kFLXUnlockSource;
    FLXInvArg args[] = { { &src, sizeof(src) }, { &options, sizeof(options) } };
    uint64_t inv = flx_invocation(manager, "unlockUIFromSource:withOptions:", args, 2);
    rl_release_later(options);
    return inv;
}

static uint64_t flx_build_coversheet_dismiss_inv(uint64_t csMgr) {
    if (!flx_obj_ok(csMgr) || !flx_responds(csMgr, "setCoverSheetPresented:animated:withCompletion:")) return 0;
    uint8_t presented = 0, animated = 1; uint64_t comp = 0;
    FLXInvArg args[] = { { &presented, 1 }, { &animated, 1 }, { &comp, sizeof(comp) } };
    return flx_invocation(csMgr, "setCoverSheetPresented:animated:withCompletion:", args, 3);
}

static uint64_t flx_build_mesa_inv(uint64_t manager) {
    if (!flx_obj_ok(manager)) return 0;
    if (flx_responds(manager, "_attemptUnlockWithPasscode:mesa:finishUIUnlock:")) {
        uint64_t pass = 0; uint8_t mesa = 1, finish = 1;
        FLXInvArg args[] = { { &pass, sizeof(pass) }, { &mesa, 1 }, { &finish, 1 } };
        return flx_invocation(manager, "_attemptUnlockWithPasscode:mesa:finishUIUnlock:", args, 3);
    }
    if (flx_responds(manager, "attemptUnlockWithMesa")) {
        return flx_invocation(manager, "attemptUnlockWithMesa", NULL, 0);
    }
    return 0;
}

static const char *flx_screen_on_selector(uint64_t resource) {
    if (flx_responds(resource, "noteScreenWillTurnOn")) return "noteScreenWillTurnOn";
    if (flx_responds(resource, "noteScreenWillTurnOnFromSource:")) return "noteScreenWillTurnOnFromSource:";
    return NULL;
}

static void flx_disable_in_session(uint64_t manager) {
    if (!flx_obj_ok(manager)) return;
    flx_remove_assoc_observer(manager, kFLXJSNotifObserverKey);
    flx_invalidate_assoc_timer(manager, kFLXJSTimerKey);
    flx_assoc_set(manager, kFLXJSTickInvKey, 0);
    flx_assoc_set(manager, kFLXJSContextKey, 0);
}

static BOOL flx_update_existing(uint64_t manager, BOOL pulse, double retrySeconds) {
    uint64_t jsCtx = flx_assoc_get(manager, kFLXJSContextKey);
    uint64_t jsTimer = flx_assoc_get(manager, kFLXJSTimerKey);
    if (!flx_obj_ok(jsCtx) || !flx_obj_ok(jsTimer)) return NO;

    uint64_t numCls = rl_class("NSNumber");
    uint64_t pulseNum = numCls ? rl_m_retained(numCls, "numberWithBool:", 1, pulse ? 1ull : 0ull) : 0;
    long long ms = llround(retrySeconds * 1000.0);
    uint64_t gapNum = numCls ? rl_m_retained(numCls, "numberWithLongLong:", 1, (uint64_t)ms) : 0;
    flx_js_set_global(jsCtx, "cfgPulse", pulseNum);
    flx_js_set_global(jsCtx, "retryGapMs", gapNum);
    rl_release_later(pulseNum);
    rl_release_later(gapNum);
    rl_log(@"[FLX] updated config pulse=%d retryMs=%lld", pulse, ms);
    return YES;
}

static BOOL flx_install_in_session(uint64_t manager, BOOL pulse, double retrySeconds) {
    rl_log(@"[FLX] installing in-SpringBoard engine");
    rl_c("dlopen", 2, rl_cstr("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore"), (uint64_t)RTLD_NOW);
    uint64_t jsCtxCls = rl_class("JSContext");
    uint64_t jsExportProto = rl_c("objc_getProtocol", 1, rl_cstr("JSExport"));
    if (!flx_obj_ok(jsCtxCls) || !jsExportProto) {
        rl_log(@"[FLX] JavaScriptCore unavailable in SpringBoard");
        return NO;
    }

    uint64_t resource = flx_shared_instance("SBUIBiometricResource");
    uint64_t userAuth = flx_user_auth_controller(manager);
    uint64_t coord = flx_responds(manager, "biometricAuthenticationCoordinator") ? rl_m_retained(manager, "biometricAuthenticationCoordinator", 0) : 0;
    uint64_t cover = flx_responds(manager, "coverSheetViewController") ? rl_m_retained(manager, "coverSheetViewController", 0) : 0;
    uint64_t env = flx_responds(manager, "lockScreenEnvironment") ? rl_m_retained(manager, "lockScreenEnvironment", 0) : 0;
    uint64_t csMgr = flx_coversheet_presentation_manager();
    rl_log(@"[FLX] objects mgr=0x%llx ua=0x%llx coord=0x%llx cover=0x%llx env=0x%llx csMgr=0x%llx bio=0x%llx",
           manager, userAuth, coord, cover, env, csMgr, resource);

    BOOL hasAuth =
        (flx_obj_ok(userAuth) && flx_responds(userAuth, "isAuthenticated")) ||
        (flx_obj_ok(coord) && flx_responds(coord, "isAuthenticated")) ||
        (flx_obj_ok(cover) && flx_responds(cover, "isAuthenticated")) ||
        (flx_obj_ok(env) && flx_responds(env, "isAuthenticated"));
    if (!hasAuth) {
        rl_log(@"[FLX] no authentication state accessor found on SpringBoard");
        rl_release_later(coord); rl_release_later(cover); rl_release_later(env); rl_release_later(csMgr);
        return NO;
    }

    const char *const kInvMethods[] = { "invoke" };
    if (!flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Inv", rl_class("NSInvocation"), NULL, 0, kInvMethods, 1)) {
        rl_release_later(coord); rl_release_later(cover); rl_release_later(env); rl_release_later(csMgr);
        return NO;
    }

    const FLXJSPropSpec kMgrProps[] = {
        { "isUILocked", "B", true, "isUILocked" },
        { "isLockScreenVisible", "B", true, "isLockScreenVisible" },
        { "isLockScreenActive", "B", true, "isLockScreenActive" },
        { "isUIUnlocking", "B", true, "isUIUnlocking" },
    };
    const FLXJSPropSpec kAuthProps[] = { { "isAuthenticated", "B", true, "isAuthenticated" } };
    const FLXJSPropSpec kCoverProps[] = {
        { "isAuthenticated", "B", true, "isAuthenticated" },
        { "isPasscodeLockVisible", "B", true, "isPasscodeLockVisible" },
        { "didDismissSinceScreenOn", "B", true, "didDismissSinceScreenOn" },
        { "isInScreenOffMode", "B", true, "isInScreenOffMode" },
    };
    const FLXJSPropSpec kEnvProps[] = {
        { "isAuthenticated", "B", true, "isAuthenticated" },
        { "isInScreenOffMode", "B", true, "isInScreenOffMode" },
    };
    const FLXJSPropSpec kCSMgrProps[] = {
        { "isPresented", "B", true, "isPresented" },
        { "isCoverSheetPresented", "B", true, "isCoverSheetPresented" },
        { "hasBeenDismissedSinceKeybagLock", "B", true, "hasBeenDismissedSinceKeybagLock" },
        { "hasBeenDismissedSinceKeybagLockAndAuthenticated", "B", true, "hasBeenDismissedSinceKeybagLockAndAuthenticated" },
    };
    const FLXJSPropSpec kBioProps[] = {
        { "isMatchingEnabled", "B", true, "isMatchingEnabled" },
        { "isMatchingAllowed", "B", true, "isMatchingAllowed" },
        { "biometricLockoutState", "Q", true, "biometricLockoutState" },
    };

    flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Mgr", rl_c("object_getClass", 1, manager), kMgrProps, 4, NULL, 0);
    if (flx_obj_ok(userAuth)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2UserAuth", rl_c("object_getClass", 1, userAuth), kAuthProps, 1, NULL, 0);
    if (flx_obj_ok(coord)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Coord", rl_c("object_getClass", 1, coord), kAuthProps, 1, NULL, 0);
    if (flx_obj_ok(cover)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Cover", rl_c("object_getClass", 1, cover), kCoverProps, 4, NULL, 0);
    if (flx_obj_ok(env)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Env", rl_c("object_getClass", 1, env), kEnvProps, 2, NULL, 0);
    if (flx_obj_ok(csMgr)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2CSMgr", rl_c("object_getClass", 1, csMgr), kCSMgrProps, 4, NULL, 0);
    if (flx_obj_ok(resource)) flx_export_js_protocol(jsExportProto, "JinsbFLXJSV2Bio", rl_c("object_getClass", 1, resource), kBioProps, 3, NULL, 0);

    uint64_t invIntent3 = flx_build_intent_inv(manager, coord, kFLXUnlockIntentDismiss);
    uint64_t invIntent2 = flx_build_intent_inv(manager, coord, kFLXUnlockIntentUnlock);
    uint64_t invUnlock = flx_build_unlock_inv(manager, YES);
    uint64_t invUnlockEmpty = flx_build_unlock_inv(manager, NO);
    uint64_t invCoverDismiss = flx_build_coversheet_dismiss_inv(csMgr);
    uint64_t invMesa = flx_build_mesa_inv(manager);

    const char *screenOn = flx_obj_ok(resource) ? flx_screen_on_selector(resource) : NULL;
    uint64_t invRetryOff = flx_obj_ok(resource) ? flx_invocation(resource, "noteScreenDidTurnOff", NULL, 0) : 0;
    uint64_t wakeSrc = 0;
    FLXInvArg screenOnArgs[] = { { &wakeSrc, sizeof(wakeSrc) } };
    uint64_t invRetryOn = (flx_obj_ok(resource) && screenOn)
        ? flx_invocation(resource, screenOn, screenOnArgs, strchr(screenOn, ':') ? 1 : 0) : 0;

    if (!flx_obj_ok(invIntent3) && !flx_obj_ok(invUnlock) &&
        !flx_obj_ok(invCoverDismiss) && !flx_obj_ok(invMesa)) {
        rl_release_later(invIntent3); rl_release_later(invIntent2);
        rl_release_later(invUnlock); rl_release_later(invUnlockEmpty);
        rl_release_later(invCoverDismiss); rl_release_later(invMesa);
        rl_release_later(invRetryOff); rl_release_later(invRetryOn);
        rl_release_later(coord); rl_release_later(cover); rl_release_later(env); rl_release_later(csMgr);
        rl_log(@"[FLX] no unlock path available on SpringBoard");
        return NO;
    }

    uint64_t ctxAlloc = rl_m(jsCtxCls, "alloc", 0);
    uint64_t jsCtx = ctxAlloc ? rl_m(ctxAlloc, "init", 0) : 0;
    if (!flx_obj_ok(jsCtx)) {
        rl_release_later(invIntent3); rl_release_later(invIntent2);
        rl_release_later(invUnlock); rl_release_later(invUnlockEmpty);
        rl_release_later(invCoverDismiss); rl_release_later(invMesa);
        rl_release_later(invRetryOff); rl_release_later(invRetryOn);
        rl_release_later(coord); rl_release_later(cover); rl_release_later(env); rl_release_later(csMgr);
        return NO;
    }

    uint64_t numCls = rl_class("NSNumber");
    uint64_t pulseNum = numCls ? rl_m_retained(numCls, "numberWithBool:", 1, pulse ? 1ull : 0ull) : 0;
    long long ms = llround(retrySeconds * 1000.0);
    uint64_t gapNum = numCls ? rl_m_retained(numCls, "numberWithLongLong:", 1, (uint64_t)ms) : 0;

    flx_js_set_global(jsCtx, "mgr", manager);
    flx_js_set_global(jsCtx, "userAuth", userAuth);
    flx_js_set_global(jsCtx, "coord", coord);
    flx_js_set_global(jsCtx, "cover", cover);
    flx_js_set_global(jsCtx, "env", env);
    flx_js_set_global(jsCtx, "csMgr", csMgr);
    flx_js_set_global(jsCtx, "bio", resource);
    flx_js_set_global(jsCtx, "cfgPulse", pulseNum);
    flx_js_set_global(jsCtx, "retryGapMs", gapNum);
    flx_js_set_global(jsCtx, "invIntent3", invIntent3);
    flx_js_set_global(jsCtx, "invIntent2", invIntent2);
    flx_js_set_global(jsCtx, "invUnlock", invUnlock);
    flx_js_set_global(jsCtx, "invUnlockEmpty", invUnlockEmpty);
    flx_js_set_global(jsCtx, "invCoverDismiss", invCoverDismiss);
    flx_js_set_global(jsCtx, "invMesa", invMesa);
    flx_js_set_global(jsCtx, "invRetryOff", invRetryOff);
    flx_js_set_global(jsCtx, "invRetryOn", invRetryOn);

    rl_release_later(pulseNum); rl_release_later(gapNum);
    rl_release_later(coord); rl_release_later(cover); rl_release_later(env); rl_release_later(csMgr);
    rl_release_later(invIntent3); rl_release_later(invIntent2);
    rl_release_later(invUnlock); rl_release_later(invUnlockEmpty);
    rl_release_later(invCoverDismiss); rl_release_later(invMesa);
    rl_release_later(invRetryOff); rl_release_later(invRetryOn);

    uint64_t jsStr = flx_nsstr(kFLXNativeJS.UTF8String);
    if (jsStr) rl_m(jsCtx, "evaluateScript:", 1, jsStr);
    rl_release_later(jsStr);

    uint64_t fnKey = flx_nsstr("flxTick");
    uint64_t jsFn = fnKey ? rl_m_retained(jsCtx, "objectForKeyedSubscript:", 1, fnKey) : 0;
    rl_release_later(fnKey);

    uint64_t emptyArr = rl_m_retained(rl_class("NSArray"), "array", 0);
    if (!flx_obj_ok(jsFn) || !flx_obj_ok(emptyArr)) {
        rl_log(@"[FLX] missing flxTick or emptyArr");
        rl_release_later(jsFn);
        rl_release_later(emptyArr);
        rl_release_later(jsCtx);
        return NO;
    }

    uint64_t initRes = rl_m_retained(jsFn, "callWithArguments:", 1, emptyArr);
    uint64_t jsExc = rl_m_retained(jsCtx, "exception", 0);
    if (flx_obj_ok(jsExc)) {
        uint64_t es = rl_m_retained(jsExc, "toString", 0);
        uint64_t u8 = es ? rl_m(es, "UTF8String", 0) : 0;
        NSString *excText = u8 ? rl_string(u8) : nil;
        rl_log(@"[FLX] JS exception: %@", excText ?: @"unknown");
        rl_release_later(es);
        rl_release_later(jsExc);
        rl_release_later(initRes);
        rl_release_later(emptyArr);
        rl_release_later(jsFn);
        rl_release_later(jsCtx);
        return NO;
    }
    rl_release_later(jsExc);

    NSString *stateStr = @"?";
    if (flx_obj_ok(initRes)) {
        uint64_t rs = rl_m_retained(initRes, "toString", 0);
        uint64_t u8 = rs ? rl_m(rs, "UTF8String", 0) : 0;
        if (u8) stateStr = rl_string(u8) ?: @"?";
        rl_release_later(rs);
    }
    rl_release_later(initRes);

    FLXInvArg tickArgs[] = { { &emptyArr, sizeof(emptyArr) } };
    uint64_t tickInv = flx_invocation(jsFn, "callWithArguments:", tickArgs, 1);
    rl_release_later(emptyArr);
    rl_release_later(jsFn);
    if (!flx_obj_ok(tickInv)) {
        rl_log(@"[FLX] failed to build tickInv");
        rl_release_later(jsCtx);
        return NO;
    }

    uint64_t invokeSel = rl_sel("invoke");
    uint64_t nilObj = 0; uint8_t waitNo = 0;
    FLXInvArg mainArgs[] = { { &invokeSel, sizeof(invokeSel) }, { &nilObj, sizeof(nilObj) }, { &waitNo, 1 } };
    uint64_t mainInv = flx_invocation(tickInv, "performSelectorOnMainThread:withObject:waitUntilDone:", mainArgs, 3);
    if (flx_obj_ok(mainInv)) {
        static const char *const kAuthNotifs[] = {
            "SBFUserAuthenticationStateDidChangeNotification",
            "SBFUserAuthenticationRequestCompletedNotification",
            "SBUIBiometricResourceStateDidChangeNotification",
            "SBLockScreenUIDidLockNotification",
            "SBLockScreenUIWillLockNotification",
            "SBLockScreenUIDidDismissNotification",
            "SBLockScreenDimmedNotification",
            "SBLockScreenUndimmedNotification",
            "SBCoverSheetWillPresentNotification",
            "SBCoverSheetDidPresentNotification",
            "SBCoverSheetDidDismissNotification",
            "CSCoverSheetDidPresentNotification",
        };
        flx_register_assoc_observer(manager, kFLXJSNotifObserverKey, mainInv, kAuthNotifs, sizeof(kAuthNotifs) / sizeof(kAuthNotifs[0]));
        rl_release_later(mainInv);
    }

    uint64_t jsTimer = 0;
    if (!flx_schedule_invocation_timer(manager, kFLXJSTimerKey, 0.15, 0.05, tickInv, &jsTimer)) {
        flx_disable_in_session(manager);
        rl_release_later(tickInv);
        rl_release_later(jsCtx);
        rl_log(@"[FLX] failed to schedule in-SpringBoard timer");
        return NO;
    }

    flx_assoc_set(manager, kFLXJSContextKey, jsCtx);
    flx_assoc_set(manager, kFLXJSTickInvKey, tickInv);
    rl_release_later(tickInv);
    rl_release_later(jsCtx);

    rl_log(@"[FLX] in-SpringBoard engine ready (state=%@, pulse=%d, retryMs=%lld)", stateStr, pulse, ms);
    return YES;
}

BOOL fastlockx_apply(BOOL active, BOOL pulse, double retrySeconds) {
    if (!g_rl_ready) return NO;
    if (!isfinite(retrySeconds) || retrySeconds <= 0.0) retrySeconds = 0.3;
    if (retrySeconds < 0.2) retrySeconds = 0.2;
    if (retrySeconds > 1.5) retrySeconds = 1.5;

    uint64_t manager = flx_shared_instance("SBLockScreenManager");
    if (!flx_obj_ok(manager)) {
        rl_log(@"[FLX] SBLockScreenManager unavailable");
        return NO;
    }

    if (!active) {
        flx_disable_in_session(manager);
        rl_log(@"[FLX] disabled");
        return YES;
    }

    if (flx_update_existing(manager, pulse, retrySeconds)) {
        return YES;
    }

    flx_disable_in_session(manager);
    return flx_install_in_session(manager, pulse, retrySeconds);
}

void fastlockx_teardown(void) {
    if (!g_rl_ready) return;
    uint64_t manager = flx_shared_instance("SBLockScreenManager");
    flx_disable_in_session(manager);
}
