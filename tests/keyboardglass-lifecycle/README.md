# Keyboard Glass production lifecycle executable

Run from the repository root on a macOS CI host with Xcode Command Line Tools:

```sh
python3 tests/keyboardglass_test_lifecycle.py
# Minimal required core while integrating the independent candidate work:
python3 tests/keyboardglass_test_lifecycle.py --case ownership --case hooks --case traits
```

The runner compiles **only a temporary test executable**, not the tweak/app,
using ARC, blocks, Foundation, QuartzCore and CoreGraphics. No simulator or
third-party Python packages are needed. `MSHookMessageEx` is exported from the
executable; the production installer finds it with its real `dlsym` call. Its
stand-in performs real Objective-C class-local method replacement and preserves
inherited originals. The fixture pumps the main run loop to wait for the real
constructor's deferred main-queue installation; it does not call the installer
itself to fake initialization. The production constructor, wrappers, association keys,
weak links, main dispatch queue, serial raster queue and cache are not modeled
or replaced. Each scenario starts a fresh executable process, including cache,
constructor, hook-once state and timers. A timeout is a failure.

Only UIKit view/trait/image/container APIs and preference access are stand-ins.
CALayer, CAShapeLayer, CGPath, CGImage, bitmap contexts, ObjC runtime, dispatch,
NSRunLoop, Foundation collections, KVO and ARC weak references are real Apple
implementations. The window/hierarchy stand-in sends explicit lifecycle events;
it does not claim to reproduce UIKit layout, trait propagation, rendering,
private classes or actual keyboard/candidate behavior on a device.

## Cases

- `ownership`: multiple small UIKBBackdropViews resolve to one UIInputSetHostView;
  one host root and no backdrop state; plain containers/chat inputs rejected;
  frame, alpha, transforms, native contents and child/layer order preserved;
  nonzero bounds origin, radius clamping and inherited visibility. A foreign
  native mask is deliberately present here, and must remain untouched.
- `contour`: explicitly authorized owned mask/radius changes are allowed, while
  every other native snapshot field must remain unchanged. Verifies bounds-origin
  alignment, radius/shape preference reload (14/2 -> 31/4), one root and no new
  raster work across 80 unchanged host/backdrop events; disable restores native
  radius/mask, including during a blocked raster, with no stale publication.
  A later foreign mask supersedes ownership and survives disable; a later native
  corner-radius write is not overwritten during restoration.
- `hooks`: actual production hook installation, eight distinct class/selector
  slots, repeated installation is a no-op, inherited original methods run once
  without recursive wrapping, invalid selector ABI is rejected.
- `traits`: Light -> Dark -> Light from backdrop then host trait wrappers with
  no layout calls; a controlled real-worker barrier proves the old complete
  CGImage pair stays until publication. Actual CALayer KVO rejects nil contents.
- `stale-color`, `stale-size`: controlled serial worker, obsolete in-flight
  requests, combined latest color/geometry, and a final bounds change without
  another event; only final-sized images may be published. Both shade/glow image
  buffers are compared with the production circular edge renderer (shape 2).
- `lifecycle`: native removal/reordering of the owned root, detach/reattach while
  a request is blocked, old completion ownership rejection, host/observer parent
  migration, disable/enable via real preference callback/notification/discovery.
  The explicitly authorized owned mask/corner-radius override is **not** treated
  as a native-preservation violation: disabling must restore original values.
- `weak-owner`: owner/native teardown without an extra notification, zeroing
  weak owner/state references, surviving backdrop migration to another host.
- `failure-alloc-first`, `failure-alloc-second`, `failure-image-first`,
  `failure-image-second`: fail the first/second real allocation or image creation
  call. Exercise production partial-cleanup and missing-pair branches, exactly
  three attempts, no timer loop even after cooldown, old contents retained, and
  same-key recovery on a later event.

## One temporary-source insertion, no production edit

The runner copies the current `KeyboardBackground.m` and same-directory `.h`
files into a TemporaryDirectory, reports the source SHA256, and checks all
original input bytes again on exit. Only the copied .m is instrumented. The
exact full NGMakeEdgeImages signature is asserted to occur once. Immediately
inside its opening brace, one block is inserted:

```objc
KGLRasterEnter(size,radius,scale,dark,brightness,thickness);
void *(*calloc)(size_t,size_t)=KGLControlledCalloc;
CGImageRef (*CGBitmapContextCreateImage)(CGContextRef)=KGLControlledImage;
```

The locally scoped function pointers drive the **real existing** failure paths;
the renderer, allocation checks, image-pair checks, cleanup, request/completion
logic and layer publication remain production code. Removing that one inserted
block must reproduce the original .m exactly. The gate runs only on the real
worker. All successful rastering and CG image creation use actual production
code/Apple functions. No Python lifecycle model is used.

The real preference header is retained as `GlassPreferences.production.h` in
the temp directory, but the include uses `GlassPreferences.stub.h`: in-memory
configuration, no CFPreferences sync, global snapshot/config file access/writes.
Default corner settings are radius 14 / shape 2; the in-memory preference stub
also accepts explicit `CornerRadius` / `CornerShape` updates for `contour`.
Candidate behavior is out of scope: `CandidateFeatures.stub.h` replaces the
copied candidate header and defines all three no-ops (`NGRefreshCandidateControls`,
`NGRefreshCandidateHighlight`, `NGInstallCandidateHooks`). It is pre-imported by
Lifecycle.m and protected with `#pragma once`, so a production candidate import
and installer call remain intact without executing candidate logic or hooks.
Candidate-specific source/runtime regression belongs to the separate suite;
this test does not assert its switches work.

## Linux/local verification

```sh
PYTHONDONTWRITEBYTECODE=1 python3 tests/keyboardglass_test_lifecycle.py
# SKIP mac executable: ... no lifecycle executable ran.
PYTHONDONTWRITEBYTECODE=1 python3 tests/keyboardglass_test_lifecycle.py \
  --syntax-only --sdk /opt/theos/sdks/iPhoneOS16.5.sdk
# -fsyntax-only, -Wall -Wextra -Werror for arm64 and arm64e.
```

Observed locally on Linux: both strict syntax checks passed; normal invocation
printed `SKIP mac executable`. **No macOS executable/runtime pass is claimed.**
The first cross-check caught a missing new contour-header copy; the runner now
copies all same-directory production headers. UIKit-only NSValue convenience
methods were also removed in favor of Foundation's generic struct boxing.

## Mainline integration still needed

Add the macOS command above to the chosen CI workflow or test driver. No existing
workflow, `tests/run.sh` or `keyboardglass_test_native_edges.py` is modified.
Run the executable scenarios on macOS before calling them passed; ARM iOS syntax
checks do not prove macOS linking, CALayer KVO notifications or runtime behavior.
The 12 scenarios include shape-2 pixel equality against the frozen circular
renderer and shape-4 publication consistency against the production contour
renderer. The latter is not an independent numerical oracle for superellipse
math. The UIKit stand-in deliberately does not implement the dynamic iOS 17
trait registration API (`registerForTraitChanges:withHandler:`), so production
`respondsToSelector:` guards skip it; `traits` covers the actual fallback hook
wrappers, not trait-token registration/unregistration. Candidate behavior and
real UIKit/private keyboard rendering remain explicitly out of scope.
If the production raster signature changes, update the exact entry anchor;
failed matching must stop rather than silently run an uninstrumented model.
