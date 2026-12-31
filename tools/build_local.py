#!/usr/bin/env python3
"""
Local Linux x86_64 -> iOS arm64e + arm64e.x1 IPA builder for jinsb.

Uses Swiftly Clang/Swift 6.4.1, xtool's iPhoneOS SDK, and LLD 24.0.0
(/tmp/opencode/ld64-real or $JINSB_LD64) with arm64e PAC relocations,
reusing compiled storyboard/asset/AppIntents resources from build/xcode-resources/.
"""
import argparse
import concurrent.futures
import glob
import os
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile


ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOME = os.path.expanduser("~")
XCODE_DEV = os.environ.get(
    "JINSB_XCODE_DEV",
    f"{HOME}/.config/xtool/components/xcode/Xcode.app/Contents/Developer",
)
SDK = os.environ.get(
    "JINSB_IOS_SDK",
    f"{XCODE_DEV}/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.1.sdk",
)
SWIFT_RES = f"{XCODE_DEV}/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
DT_BIN = f"{HOME}/.config/xtool/components/darwin-toolchain/bin"
SWIFTLY_BIN = os.environ.get(
    "JINSB_SWIFTLY_BIN",
    f"{HOME}/.local/share/swiftly/toolchains/6.4.1/usr/bin",
)
CLANG = shutil.which("clang", path=SWIFTLY_BIN) or shutil.which("clang")
SWIFTC = shutil.which("swiftc", path=SWIFTLY_BIN) or shutil.which("swiftc")
LIPO = f"{DT_BIN}/lipo"
LD64_CANDIDATES = [
    os.environ.get("JINSB_LD64", ""),
    "/tmp/opencode/ld64-real",
    "/var/tmp/llvm-build/bin/ld64.lld",
]

HWX_NAMES = [
    "read", "read_h12", "read_h13", "read_s6", "read_s9",
    "write_exact6", "write_max",
    "zero", "zero_h12", "zero_h18", "zero_s6", "zero_s9",
]

FRAMEWORKS = [
    "Foundation", "UIKit", "JavaScriptCore", "AppIntents",
    "CoreFoundation", "CoreGraphics", "CoreText", "QuartzCore", "WebKit",
]

TARGET = "arm64e-apple-ios26.2"


def find_ld64():
    for cand in LD64_CANDIDATES:
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    raise RuntimeError(
        "Missing arm64e-capable LLD (checked JINSB_LD64, /tmp/opencode/ld64-real, /var/tmp/llvm-build/bin/ld64.lld)"
    )


def ensure_xcode_resources(res_cache_dir, out_ipa_path):
    if os.path.isfile(os.path.join(res_cache_dir, "Payload/jinsb.app/Info.plist")):
        return
    if not os.path.isfile(out_ipa_path):
        raise RuntimeError(
            f"Missing compiled UI resource cache at {res_cache_dir} and no seed IPA at {out_ipa_path}"
        )
    os.makedirs(res_cache_dir, exist_ok=True)
    with zipfile.ZipFile(out_ipa_path, "r") as zf:
        for info in zf.infolist():
            rel = info.filename
            if (
                rel in ("Payload/jinsb.app/Info.plist", "Payload/jinsb.app/PkgInfo", "Payload/jinsb.app/Assets.car")
                or rel.startswith("Payload/jinsb.app/AppIcon")
                or rel.startswith("Payload/jinsb.app/Base.lproj/")
                or rel.startswith("Payload/jinsb.app/zh-Hans.lproj/nlu.appintents/")
                or rel.startswith("Payload/jinsb.app/Metadata.appintents/")
            ):
                zf.extract(info, res_cache_dir)


def run(cmd, **kw):
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"Command failed ({r.returncode}): {' '.join(cmd)}\n{r.stderr}\n{r.stdout}")
    return r


def make_fat_arm64e(thin_path, fat_out):
    work_dir = os.path.dirname(thin_path)
    thin_x1 = os.path.join(work_dir, "jinsb.arm64e.x1")
    d = bytearray(open(thin_path, "rb").read())
    assert struct.unpack_from("<II", d, 0) == (0xFEEDFACF, 0x100000C), "expected 64-bit ARM Mach-O"
    sub = struct.unpack_from("<I", d, 8)[0]
    assert (sub & 0xFFFFFF) == 2, f"expected arm64e subtype 2, got {sub & 0xFFFFFF}"
    struct.pack_into("<I", d, 8, (sub & 0xFF000000) | 12)
    with open(thin_x1, "wb") as f:
        f.write(d)
    run([LIPO, "-create", thin_path, thin_x1, "-output", fat_out])
    os.chmod(fat_out, 0o755)


def copy_license_files(app_dir):
    candidates = [
        "jinsb/Cylinder/LICENSE-Cylinder-scripts.txt",
        "jinsb/Cylinder/LICENSE-ios-cylinder-AGPL3.txt",
        "jinsb/Cylinder/LICENSE-Lua.txt",
        "jinsb/terminus/LICENSE-terminus.txt",
    ] + sorted(glob.glob(os.path.join(ROOT, "jinsb/terminus/third_party/**/LICENSE*.txt"), recursive=True))
    # Preserve partial license name seen in Xcode bundle if named LICENSE or LICENSE-partial.txt
    for rel in candidates:
        p = os.path.join(ROOT, rel) if not os.path.isabs(rel) else rel
        if os.path.isfile(p):
            shutil.copy2(p, os.path.join(app_dir, os.path.basename(p)))
    for sub, outname in [
        ("jinsb/terminus/third_party/libgrabkernel2", "LICENSE-libgrabkernel2.txt"),
        ("jinsb/terminus/third_party/partial", "LICENSE-partial.txt"),
    ]:
        for name in ("LICENSE", "LICENSE.txt", outname):
            cand = os.path.join(ROOT, sub, name)
            if os.path.isfile(cand):
                shutil.copy2(cand, os.path.join(app_dir, outname))
                break


def verify_fat_binary(fat_path):
    with open(fat_path, "rb") as f:
        d = f.read()
    magic, nfat = struct.unpack_from(">II", d, 0)
    assert magic == 0xCAFEBABE and nfat == 2, f"expected FAT 2-slice Mach-O, got magic=0x{magic:x} nfat={nfat}"
    subs = set()
    for i in range(nfat):
        cputype, cpusubtype, offset, size, _ = struct.unpack_from(">IIIII", d, 8 + i * 20)
        assert cputype == 0x100000C, f"unexpected cputype 0x{cputype:x}"
        subs.add(cpusubtype & 0xFFFFFF)
        slice_hdr = struct.unpack_from("<8I", d, offset)
        assert slice_hdr[0] == 0xFEEDFACF
        assert (slice_hdr[2] & 0xFFFFFF) == (cpusubtype & 0xFFFFFF)
    assert subs == {2, 12}, f"expected subtypes {{2, 12}}, got {subs}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("-o", "--out", default=os.path.join(ROOT, "build/jinsb-2.2.1.ipa"))
    args = parser.parse_args()

    out_ipa = os.path.abspath(args.out)
    out_dir = os.path.dirname(out_ipa)
    os.makedirs(out_dir, exist_ok=True)
    res_cache = os.path.join(ROOT, "build/xcode-resources")
    ensure_xcode_resources(res_cache, out_ipa)

    ld64 = find_ld64()
    print(f"==> Updating inline default_source.json")
    run([sys.executable, "tools/make_source.py", "source", "--inline", "jinsb/default_source.json"])

    incs = [
        "-Ijinsb",
        "-Ijinsb/terminus/krw",
        "-Ijinsb/terminus/kaslr",
        "-Ijinsb/terminus/kpf",
        "-Ijinsb/terminus/third_party/libgrabkernel2/include",
        "-Ijinsb/terminus/third_party/partial/include",
    ]
    common = ["-target", TARGET, "-isysroot", SDK, "-O0", "-DDEBUG=1", "-g0"]
    srcs = sorted(
        glob.glob("jinsb/**/*.c", recursive=True)
        + glob.glob("jinsb/**/*.m", recursive=True)
        + glob.glob("jinsb/**/*.s", recursive=True),
    )

    with tempfile.TemporaryDirectory(prefix="jinsb_local_") as tmp:
        objs_dir = os.path.join(tmp, "objs")
        os.makedirs(objs_dir, exist_ok=True)

        def compile_one(rel):
            obj = os.path.join(objs_dir, rel.replace("/", "_") + ".o")
            if rel.endswith(".c"):
                cmd = [CLANG] + common + ["-std=gnu17"] + incs + ["-c", rel, "-o", obj]
            elif rel.endswith(".m"):
                cmd = [CLANG] + common + ["-fobjc-arc", "-fobjc-weak", "-fmodules"] + incs + ["-c", rel, "-o", obj]
            else:
                cmd = [CLANG] + common + ["-c", rel, "-o", obj]
            r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
            return rel, obj, r.returncode, r.stderr + r.stdout

        print(f"==> Compiling {len(srcs)} C/ObjC/asm files + Shortcuts.swift ({TARGET})")
        objs = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 8) as ex:
            for rel, obj, rc, log in ex.map(compile_one, srcs):
                if rc != 0:
                    raise RuntimeError(f"Compile failed for {rel}:\n{log}")
                objs.append(obj)

        swift_obj = os.path.join(objs_dir, "Shortcuts.swift.o")
        run([
            SWIFTC, "-target", TARGET, "-sdk", SDK, "-resource-dir", SWIFT_RES,
            "-Onone", "-DDEBUG", "-import-objc-header", "jinsb/jinsb-Bridging-Header.h",
            "-parse-as-library", "-emit-object", "jinsb/Shortcuts.swift", "-o", swift_obj,
        ])
        objs.append(swift_obj)

        thin_bin = os.path.join(tmp, "jinsb.arm64e")
        hwx_flags = []
        for name in HWX_NAMES:
            hwx_flags += ["-sectcreate", "__HWX", f"__{name}", f"jinsb/terminus/resources/{name}_template.hwx"]

        link_cmd = [
            ld64, "-dynamic", "-arch", "arm64e", "-platform_version", "ios", "26.2", "27.1",
            "-syslibroot", SDK,
            f"-L{SDK}/usr/lib/swift",
            f"-L{SWIFT_RES}/iphoneos",
            f"-F{SDK}/System/Library/Frameworks",
            f"-F{SDK}/Developer/Library/Frameworks",
        ]
        for fw in FRAMEWORKS:
            link_cmd += ["-framework", fw]
        link_cmd += [
            "-lSystem", "-lobjc", "-lc++", "-lcompression", "-lz",
            "-lswiftCore", "-lswift_Concurrency",
            "-rpath", "/usr/lib/swift", "-rpath", "@executable_path/Frameworks",
            "-o", thin_bin,
        ] + hwx_flags + objs

        print(f"==> Linking with {ld64}")
        run(link_cmd)

        stage = os.path.join(tmp, "stage")
        shutil.copytree(os.path.join(res_cache, "Payload"), os.path.join(stage, "Payload"))
        app_dir = os.path.join(stage, "Payload/jinsb.app")
        shutil.rmtree(os.path.join(app_dir, "_CodeSignature"), ignore_errors=True)
        mp = os.path.join(app_dir, "embedded.mobileprovision")
        if os.path.exists(mp):
            os.remove(mp)

        fat_bin = os.path.join(app_dir, "jinsb")
        make_fat_arm64e(thin_bin, fat_bin)
        verify_fat_binary(fat_bin)

        shutil.copy2(os.path.join(ROOT, "jinsb/default_source.json"), os.path.join(app_dir, "default_source.json"))
        shutil.copy2(os.path.join(ROOT, "jinsb/zh-Hans.lproj/Localizable.strings"), os.path.join(app_dir, "zh-Hans.lproj/Localizable.strings"))
        shutil.copy2(os.path.join(ROOT, "jinsb/respring.html"), os.path.join(app_dir, "respring.html"))
        shutil.copy2(os.path.join(ROOT, "jinsb/Cylinder/CylinderScripts.json"), os.path.join(app_dir, "CylinderScripts.json"))
        for hwx in glob.glob(os.path.join(ROOT, "jinsb/terminus/resources/*.hwx")):
            shutil.copy2(hwx, os.path.join(app_dir, os.path.basename(hwx)))
        copy_license_files(app_dir)

        tmp_ipa = out_ipa + ".tmp"
        if os.path.exists(tmp_ipa):
            os.remove(tmp_ipa)
        with zipfile.ZipFile(tmp_ipa, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for root, dirs, files in os.walk(stage):
                dirs.sort()
                files.sort()
                rel_dir = os.path.relpath(root, stage)
                if rel_dir != ".":
                    zf.write(root, rel_dir + "/")
                for fn in files:
                    fp = os.path.join(root, fn)
                    arc = os.path.relpath(fp, stage)
                    zi = zipfile.ZipInfo(arc)
                    st = os.stat(fp)
                    zi.external_attr = (stat.S_IFREG | (st.st_mode & 0o777)) << 16
                    zi.compress_type = zipfile.ZIP_DEFLATED
                    with open(fp, "rb") as f:
                        zf.writestr(zi, f.read())
        os.replace(tmp_ipa, out_ipa)
        symlink_ipa = os.path.join(out_dir, "jinsb.ipa")
        if os.path.lexists(symlink_ipa):
            os.remove(symlink_ipa)
        os.symlink(os.path.basename(out_ipa), symlink_ipa)
        print(f"==> Built {out_ipa} ({os.path.getsize(out_ipa)} bytes)")


if __name__ == "__main__":
    main()
