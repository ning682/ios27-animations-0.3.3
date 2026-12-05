#!/usr/bin/env python3
"""Production candidate headers against real Foundation/QuartzCore, fake UIKit.

macOS: xcrun builds a standalone executable, each case in a fresh process.
Linux: explicit runtime SKIP; --syntax-only checks both iOS16.5 architectures.
No application build, SDK download, injection, dispatch, or source rewriting.
"""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PRODUCTION = ROOT / "iOS27Animations/KeyboardGlass"
FIXTURE = Path(__file__).resolve().parent / "keyboardglass-candidate-isolation"
HEADERS = ("CandidateControls.h", "CandidateHighlight.h", "CandidateFeatures.h")
CASES = ("thirdparty", "unknown", "system", "transition-layout",
         "transition-refresh", "hook-cycle", "flags-off")


def stage(directory):
    originals = {name: (PRODUCTION / name).read_bytes() for name in HEADERS}
    for name, data in originals.items():
        (directory / name).write_bytes(data)
        if (directory / name).read_bytes() != data:
            raise AssertionError("candidate header changed during staging: " + name)
        print("SOURCE SHA256:", name, hashlib.sha256(data).hexdigest(), flush=True)
    shutil.copytree(FIXTURE / "UIKit", directory / "UIKit")
    for name in ("UIKit.m", "CandidateIsolation.m"):
        shutil.copyfile(FIXTURE / name, directory / name)
    print("SOURCE: all three production candidate headers byte-identical; "
          "CandidateFeatures.h imports the real Controls/Highlight implementations.", flush=True)
    return originals


def run(command, timeout):
    subprocess.run(command, check=True, timeout=timeout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--syntax-only", action="store_true",
                        help="strict iOS16.5 arm64 + arm64e compile; NOT runtime evidence")
    parser.add_argument("--sdk", type=Path,
                        default=Path("/opt/theos/sdks/iPhoneOS16.5.sdk"))
    parser.add_argument("--case", choices=CASES, action="append",
                        help="selected runtime cases, default all; each in its own process")
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if platform.system() != "Darwin" and not args.syntax_only:
        print("SKIP runtime: requires macOS xcrun and real Foundation/QuartzCore/CoreGraphics; "
              "no candidate-isolation executable ran.")
        return 0
    with tempfile.TemporaryDirectory(prefix="keyboardglass-candidate-isolation-") as tmp:
        directory = Path(tmp)
        originals = stage(directory)
        try:
            common = ["-fobjc-arc", "-fblocks", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                      "-I", str(directory)]
            sources = [str(directory / name) for name in ("UIKit.m", "CandidateIsolation.m")]
            if args.syntax_only:
                sdk = args.sdk.resolve()
                if not sdk.is_dir():
                    parser.error("iOS16.5 SDK missing: " + str(sdk))
                for arch in ("arm64", "arm64e"):
                    print("SYNTAX:", arch, "iOS16.5 -Wall -Wextra -Werror", flush=True)
                    run([os.environ.get("CLANG", "clang"), "-target", arch + "-apple-ios16.5",
                         "-isysroot", str(sdk), *common, "-fsyntax-only", *sources],
                        max(120, args.timeout))
                print("PASS syntax-only: arm64 + arm64e iOS16.5; SKIP runtime "
                      "(syntax is not a Foundation/runtime or behavioral pass).")
            else:
                sdk = subprocess.check_output(
                    ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
                binary = directory / "candidate-isolation"
                run(["xcrun", "--sdk", "macosx", "clang", "-isysroot", sdk, *common,
                     *sources, "-framework", "Foundation", "-framework", "QuartzCore",
                     "-framework", "CoreGraphics", "-Wl,-export_dynamic", "-o", str(binary)],
                    max(120, args.timeout))
                for case in args.case or CASES:
                    print("RUN:", case, flush=True)
                    run([str(binary), case], args.timeout)
                print("PASS runtime: %d isolated production candidate scenarios."
                      % len(args.case or CASES))
        finally:
            for name, data in originals.items():
                if (PRODUCTION / name).read_bytes() != data:
                    raise AssertionError("production candidate header changed while testing: " + name)
                if (directory / name).read_bytes() != data:
                    raise AssertionError("staged candidate header was rewritten: " + name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
