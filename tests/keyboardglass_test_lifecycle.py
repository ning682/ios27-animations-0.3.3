#!/usr/bin/env python3
"""Execute production KeyboardBackground.m against small UIKit stand-ins on macOS.

No application build, configuration writes, simulator, injection or device claim.
Linux: explicit SKIP; --syntax-only --sdk ... checks the fixture with an iOS SDK.
All copied source, object files and executables live in TemporaryDirectory.
"""
from pathlib import Path
import argparse
import hashlib
import os
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PRODUCTION = ROOT / "iOS27Animations/KeyboardGlass"
FIXTURE = Path(__file__).resolve().parent / "keyboardglass-lifecycle"
CASES = (
    "ownership", "contour", "fullscreen", "hooks", "traits", "stale-color", "stale-size",
    "lifecycle", "weak-owner", "failure-alloc-first", "failure-alloc-second",
    "failure-image-first", "failure-image-second", "input-mode-isolation",
    "mode-fail-closed", "process-scope", "extension-process", "thirdparty-start",
)
ANCHOR = """static NGKeyboardEdgeImages *NGMakeEdgeImages(CGSize size,CGFloat radius,CGFloat scale,BOOL dark,
    CGFloat brightness,CGFloat thickness,CGFloat shape) {
"""
INJECTION = """    // TEST COPY ONLY: one insertion; real allocation/image error branches below.
    KGLRasterEnter(size,radius,scale,dark,brightness,thickness);
    void *(*calloc)(size_t,size_t)=KGLControlledCalloc;
    CGImageRef (*CGBitmapContextCreateImage)(CGContextRef)=KGLControlledImage;
"""


def stage(directory):
    originals = {path.name: path.read_bytes() for path in sorted(PRODUCTION.glob("*.h"))}
    originals["KeyboardBackground.m"] = (PRODUCTION / "KeyboardBackground.m").read_bytes()
    source = originals["KeyboardBackground.m"].decode("utf-8")
    if source.count(ANCHOR) != 1:
        raise AssertionError("NGMakeEdgeImages entry anchor must occur exactly once")
    if INJECTION in source:
        raise AssertionError("test injection unexpectedly present in production")
    transformed = source.replace(ANCHOR, ANCHOR + INJECTION, 1)
    if transformed.count(INJECTION) != 1 or transformed.replace(INJECTION, "", 1) != source:
        raise AssertionError("only one insertion into the temporary production copy is allowed")
    for name, data in originals.items():
        (directory / name).write_bytes(data)
    # Preserve the actual preference header as evidence, but never execute it.
    (directory / "GlassPreferences.h").rename(directory / "GlassPreferences.production.h")
    shutil.copyfile(FIXTURE / "GlassPreferences.stub.h", directory / "GlassPreferences.h")
    # Candidate behavior is a separate regression suite, not this UIKit surface.
    # The .m is still unchanged apart from the one raster-entry insertion.
    shutil.copyfile(FIXTURE / "CandidateFeatures.stub.h", directory / "CandidateFeatures.h")
    (directory / "KeyboardBackground.m").write_text(transformed, encoding="utf-8")
    for name in ("UIKit",):
        shutil.copytree(FIXTURE / name, directory / name)
    for name in ("UIKit.m", "Lifecycle.m"):
        shutil.copyfile(FIXTURE / name, directory / name)
    digest = hashlib.sha256(originals["KeyboardBackground.m"]).hexdigest()
    print("SOURCE SHA256:", digest, flush=True)
    print("INJECTION: NGMakeEdgeImages entry only; blocking gate + local calloc/"
          "CGBitmapContextCreateImage function pointers; all remaining source unchanged.", flush=True)
    return originals


def run(command, timeout):
    subprocess.run(command, check=True, timeout=timeout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--case", action="append", choices=CASES,
                        help="run selected scenario(s); default all, isolated processes")
    parser.add_argument("--syntax-only", action="store_true",
                        help="cross-check Objective-C headers/code; NOT a runtime pass")
    parser.add_argument("--sdk", type=Path,
                        default=Path("/opt/theos/sdks/iPhoneOS16.5.sdk"))
    parser.add_argument("--timeout", type=int, default=60,
                        help="seconds per scenario (compiler gets at least 120)")
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if platform.system() != "Darwin" and not args.syntax_only:
        print("SKIP mac executable: requires macOS Foundation/QuartzCore/CoreGraphics; "
              "no lifecycle executable ran.")
        return 0
    with tempfile.TemporaryDirectory(prefix="keyboardglass-lifecycle-") as tmp:
        directory = Path(tmp)
        originals = stage(directory)
        try:
            common = ["-fobjc-arc", "-fblocks", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                      "-I", str(directory)]
            sources = [str(directory / "UIKit.m"), str(directory / "Lifecycle.m")]
            if args.syntax_only:
                if not args.sdk.is_dir():
                    parser.error("iOS SDK missing: " + str(args.sdk))
                for arch in ("arm64", "arm64e"):
                    run([os.environ.get("CLANG", "clang"), "-target", arch + "-apple-ios14.0",
                         "-isysroot", str(args.sdk), *common, "-fsyntax-only", *sources],
                        max(120, args.timeout))
                print("PASS syntax-only: arm64 + arm64e fixture; SKIP mac executable "
                      "(not a Foundation/runtime or lifecycle pass).")
            else:
                sdk = subprocess.check_output(
                    ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
                binary = directory / "keyboardglass-lifecycle"
                run(["xcrun", "--sdk", "macosx", "clang", "-isysroot", sdk, *common,
                     *sources, "-framework", "Foundation", "-framework", "QuartzCore",
                     "-framework", "CoreGraphics", "-Wl,-export_dynamic", "-o", str(binary)],
                    max(120, args.timeout))
                for case in args.case or CASES:
                    print("RUN:", case, flush=True)
                    run([str(binary), case], args.timeout)
                print("PASS: production lifecycle executable; %d isolated scenarios."
                      % len(args.case or CASES))
        finally:
            for name, before in originals.items():
                if (PRODUCTION / name).read_bytes() != before:
                    raise AssertionError("production file changed while testing: " + name)


if __name__ == "__main__":
    main()
