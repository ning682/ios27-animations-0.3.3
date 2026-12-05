# Candidate isolation regression

Run from repository root:

```sh
# Linux or macOS cross syntax; defaults to /opt/theos/sdks/iPhoneOS16.5.sdk
python3 tests/keyboardglass_test_candidate_isolation.py --syntax-only
# macOS CI: standalone executable, seven fresh processes
python3 tests/keyboardglass_test_candidate_isolation.py
# Optional focused macOS execution
python3 tests/keyboardglass_test_candidate_isolation.py --case hook-cycle
```

## Code provenance and execution

The runner copies **CandidateControls.h, CandidateHighlight.h and
CandidateFeatures.h byte-for-byte** from production into TemporaryDirectory,
prints SHA-256 for all three, then imports CandidateFeatures.h normally. No
candidate implementation is copied into the fixture, no production headers
are rewritten, and source/staged bytes are checked again on exit.

Only new files under this directory and the new runner are required. The
fixture provides its own UIKit surface and does not alter or depend on the
concurrently evolving keyboardglass-lifecycle UIKit files. Objective-C static
functions/variables are declared before use; MSHookMessageEx is intentionally
non-static with an explicit prototype and `-Wl,-export_dynamic`, so production
`dlsym(RTLD_DEFAULT, "MSHookMessageEx")` resolves it. It records every class/SEL,
saves the actual original IMP, and replaces the method using ObjC runtime.
The hook-cycle scenario invokes methods by actual message dispatch, not just
calling wrapper functions or asserting source strings.

Both compile paths enforce ARC, blocks, GNU11, `-Wall -Wextra -Werror`.
Syntax-only targets are **arm64-apple-ios16.5** and
**arm64e-apple-ios16.5**. Runtime builds use macOS `xcrun` and the real
Foundation, QuartzCore and CoreGraphics frameworks. Linux default execution
prints **SKIP runtime**, returns zero, and does not claim behavioral success.
Compilation timeout is at least 120 seconds; each runtime process defaults to
60 seconds. All artifacts are temporary, and nonzero compiler/assertion exits
fail the runner. No app build, injection, signing, commit, push or dispatch.

## Explicit assertions

- `thirdparty` and `unknown` are independent fresh-process cases, both mapping
  to the allowed fixture BOOL `NO`. With both Hide flags still `YES`, both
  installers perform zero hook calls. All five layout/update wrappers call
  their original once with identical receiver/SEL; paint calls preserve the
  exact image/color pointers (including nil). No arrow/cell/grid/background
  interaction is disabled, no glyph/line/selectedRow is hidden, no observer or
  preference reads occur, and helpers/refresh create no ownership, tracking,
  repaint or setNeedsLayout work.
- `system`: with both Hide flags `YES`, hides arrow UIImageView, narrow direct
  TUICandidateLine and matching adjacent separator; disables arrow only;
  leaves background, unrelated line and candidate interaction intact. Cell
  paint reaches the original with nil image and UIColor.clearColor; grid
  layout and selected-row update hide only the dedicated descendant. Native
  originals are counted, observer executes and the preference-load stub runs
  once. Base-cell/non-candidate paint remains unchanged.
- `transition-layout`: system to BOOL false restores owned hidden/interaction
  via layout, preserves another scene until its own restore (scope isolation),
  and preserves originally-hidden/disabled native values rather than forcing
  visible/enabled. Switching back to system reapplies the policy.
- `transition-refresh`: global refresh under BOOL false restores all previous
  ownership without repainting, relayout scheduling or hiding third-party
  candidates, preserving the same originally hidden/disabled values.
- `hook-cycle`: false startup installs nothing; first system activation finds
  exported MSHookMessageEx and installs exactly six unique class/SEL hooks.
  Repeated install, false-mode install, and system reentry leave every count
  exactly one. Saved original IMPs execute once with unchanged false-mode
  parameters; reentering system restores hiding/clearing behavior.
- `flags-off`: after system ownership, disabling both preferences restores
  hidden/interaction, invokes native refresh/relayout, and preserves native
  cell image/color rather than clearing them.

## Stub boundary (not a production-policy test)

- `NGSystemKeyboardMode()` is a read-only predicate of a fixture BOOL. This
  suite does not determine whether an input mode is system, third-party or
  unknown. Real policy/process/lifecycle classification is tested separately
  by the Lifecycle suite.
- `NGObserveView` counts calls only; `NGReadPrefs` counts calls and updates
  loaded/check-time fields only. Hide flags and preference timestamps are
  fixture values; no real defaults/notifications/timers are involved.
- `NGHasVoidMethod` validates an existing instance method's arity and void
  return using the real ObjC runtime, and rejects class-method requests.
  Production object-getter/background-setter checks remain real and unchanged.
- UIKit view tree, TUICandidate classes, UIColor/UIImage and native layout/
  painting are stand-ins. Layout records exact calls; native paint records
  output image/color. UIView uses real CALayer for bounds/frame/hidden.
  convertRect models translation only; no transforms, rendering, device-only
  private UIKit behavior, keyboard extension, or actual input-mode switch is
  claimed. UIColor.clearColor is an identity-stable surface value, not a
  rasterization claim. Selected-row getter and painting encodings are actual
  Objective-C methods inspected by production code.

A syntax pass is **not** a macOS runtime pass or a real-device verification.
