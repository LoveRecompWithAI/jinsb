#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel), "r", encoding="utf-8") as f:
        return f.read()


class JinsbTweaksTests(unittest.TestCase):
    def test_make_source_inline_bundles_preinstalled_tweaks(self):
        with tempfile.NamedTemporaryFile(suffix=".json") as tmp:
            res = subprocess.run(
                [sys.executable, os.path.join(ROOT, "tools/make_source.py"), "source", "--inline", tmp.name],
                cwd=ROOT,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("10 tweak(s)", res.stdout)
            with open(tmp.name, "r", encoding="utf-8") as f:
                generated = json.load(f)
        with open(os.path.join(ROOT, "jinsb/default_source.json"), "r", encoding="utf-8") as f:
            committed = json.load(f)
        self.assertEqual(generated, committed, "jinsb/default_source.json is out of date with source/tweaks/")

        by_id = {p["id"]: p for p in committed["packages"]}
        for tid in ("com.34306.noapplibrary", "com.34306.notodayview", "com.34306.fastlockx"):
            self.assertIn(tid, by_id)
            pkg = by_id[tid]
            self.assertIs(pkg.get("preinstall"), True)
            self.assertIs(pkg.get("defaultOn"), False)
            self.assertTrue(pkg.get("script"))

        flx = by_id["com.34306.fastlockx"]
        pref_keys = [r["key"] for r in flx.get("prefs", [])]
        self.assertIn("pulse", pref_keys)
        self.assertIn("retry", pref_keys)

    def test_sources_ready_made_handles_preinstall_and_default_on(self):
        src = read("jinsb/Sources.m")
        self.assertIn('p[@"preinstall"]', src)
        self.assertIn('p[@"defaultOn"]', src)
        self.assertIn("sources_compare_versions", src)

    def test_no_app_library_hooks_and_live_toggle(self):
        js = read("source/tweaks/NoAppLibrary/tweak.js")
        for sym in (
            'iosMajor > 0 && iosMajor < 18',
            'always("SBIconController", "isAppLibrarySupported", 0)',
            'always("SBIconController", "isAppLibraryAllowed", 0)',
            'always("SBIconController", "libraryViewControllersForIconManager:", 0)',
            'always("SBRootFolderView", "_trailingCustomPageCount", 0)',
            'always("SBRootFolderView", "_trailingCustomViewShouldBeIndicatedInPageControl", 0)',
            "setTrailingCustomViewPageHidden:",
            "setTrailingCustomViewControllers:",
            "applyPluralTarget(",
            "useSingular",
            "setCanPresentOverscrollLibraryForPageTransition:",
            "_updatePageControlNumberOfPages",
            "setNeedsRelayout:",
            "layoutIconListsWithAnimationType:forceRelayout:",
            "guardedTargets.indexOf(obj)",
            "onSwitch(",
            "whenGone(",
        ):
            self.assertIn(sym, js)
        self.assertNotIn("String(obj)", js)

    def test_no_today_view_hooks_and_live_toggle(self):
        js = read("source/tweaks/NoTodayView/tweak.js")
        for sym in (
            'always("SBRootFolderView", "leadingCustomPageCount", 0)',
            'always("SBRootFolderView", "allowsAutoscrollToLeadingCustomView", 0)',
            'always("SBHIconManager", "presentTodayOverlay", 0)',
            'always("SBHIconManager", "presentTodayOverlayForIconDragManager:", 0)',
            'always("SBIconController", "activateTodayViewWithCompletion:", 0)',
            "setLeadingCustomViewPageHidden:",
            "setTodayViewPageHidden:",
            "setAllowsAutoscrollToLeadingCustomView:",
            "_updatePageControlNumberOfPages",
            "setNeedsRelayout:",
            "layoutIconListsWithAnimationType:forceRelayout:",
            "guardedTargets.indexOf(obj)",
            "onSwitch(",
            "whenGone(",
        ):
            self.assertIn(sym, js)
        self.assertNotIn("String(obj)", js)

    def test_fastlockx_native_engine_and_nc_guard(self):
        src = read("jinsb/FastLockX.m")
        self.assertIn("hasBeenDismissedSinceKeybagLockAndAuthenticated", src)
        self.assertIn("hasBeenDismissedSinceKeybagLock", src)
        self.assertIn("didDismissSinceScreenOn", src)
        self.assertIn("'notification-center'", src)
        self.assertIn("flx_remote_strdup", src)
        self.assertIn("proto + 0x48", src)
        self.assertIn("_protocol_getMethodTypeEncoding", src)
        self.assertIn("SBFUserAuthenticationStateDidChangeNotification", src)
        self.assertIn("sharedInstanceForMainDisplayIfExists", src)
        self.assertIn("rl_m_retained", src)
        self.assertIn("rl_release_later", src)

        script = read("jinsb/Script.m")
        self.assertIn('#ifndef RL_APP_ENGINE', script)
        self.assertIn('__flxApply', script)
        appdel = read("jinsb/AppDelegate.m")
        self.assertIn("fastlockx_teardown()", appdel)

        tjs = read("source/tweaks/FastLockX/tweak.js")
        self.assertIn("__flxApply(active, pulse, retry)", tjs)

    def test_persistent_fsync_logging_and_debug_ci(self):
        vc = read("jinsb/ViewController.m")
        for sym in (
            "fsync(fd)",
            "F_FULLFSYNC",
            "load_saved_log_tail",
            "=== previous log restored ===",
            "[INJ] starting injection",
            "rl_keepalive();",
        ):
            self.assertIn(sym, vc)
        script = read("jinsb/Script.m")
        self.assertIn("inj_there((uint64_t)entry)", script)
        self.assertIn("method_getImplementation", script)
        wf = read(".github/workflows/build.yml")
        self.assertIn("-configuration Debug", wf)
        self.assertIn("Debug-iphoneos", wf)
        self.assertNotIn("-configuration Release", wf)

    def test_carplay_siri_isolation_and_ui(self):
        inject_h = read("jinsb/Inject.h")
        self.assertIn("inject_oneshot_open", inject_h)
        inject_m = read("jinsb/Inject.m")
        self.assertIn("g_os_sg", inject_m)
        self.assertIn("_CS_DARWIN_USER_TEMP_DIR", inject_m)
        self.assertIn("thread_set_exception_ports", inject_m)
        self.assertIn("out->not_found = nf;", inject_m)

        pump_h = read("jinsb/Pump.h")
        self.assertIn("has_custom", pump_h)
        pump_m = read("jinsb/Pump.m")
        self.assertIn("p_sign", pump_m)
        self.assertIn("p->rsrc = src", pump_m)

        cps = read("jinsb/CarPlaySiri.m")
        self.assertIn("DBSiriMonitor", cps)
        self.assertIn("siriEnabled", cps)
        self.assertIn("AFPreferences", cps)
        self.assertIn("assistantIsEnabled", cps)
        self.assertIn("allowsWeakReference", cps)
        self.assertIn("AFPreferencesDidChangeNotification", cps)
        self.assertIn("CFRunLoopRunInMode", cps)

        ui = read("jinsb/AppsUI.m")
        self.assertIn("CarPlay (No Siri)", ui)
        self.assertIn("carplaysiri_apply", ui)

    def test_localizable_strings_parseable(self):
        raw = read("jinsb/zh-Hans.lproj/Localizable.strings")
        self.assertIn('"CarPlay (No Siri)" =', raw)
        for lineno, line in enumerate(raw.splitlines(), 1):
            s = line.strip()
            if not s or s.startswith("/*") or s.startswith("//"):
                continue
            self.assertTrue(s.endswith(";"), f"Line {lineno} missing semicolon: {s}")


if __name__ == "__main__":
    unittest.main()
