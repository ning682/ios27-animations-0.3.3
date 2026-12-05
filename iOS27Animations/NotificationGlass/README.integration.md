# Notification Glass 0.2.3 runtime import

## Source files

All files in this change are under `iOS27Animations/NotificationGlass/`:

1. `NotificationGlass.m` — complete plain Objective-C import of upstream `Tweak.xm`; no Logos directives. Adds independent runtime gates, owned material/overlay registries, exact prior-hidden restoration, full restore/refresh exports, and one-time IMP installation.
2. `NPGGlassPlatterView.m` — **byte-for-byte upstream renderer**, including the full blur/fixed-material/shadow/rim/stack renderer, equations, parameters, caches and all pixels.
3. `NPGGlassPlatterView.h` — upstream renderer interface with namespace header prepended.
4. `NPGActionGlass.m` — complete upstream action renderer and selectors, plus independent gates, mask ownership bookkeeping and restore-all/refresh entry points.
5. `NPGActionGlass.h` — namespaced install declaration and new restore-all/refresh exports.
6. `NPGStackGeometry.h` — **byte-for-byte upstream geometry**.
7. `NotificationGlassNamespace.h` — maps all five Objective-C classes (`NPGGlassPlatterView`, `NPGStackRegistration`, `NPGStackListState`, `NPGActionGlassState`, `NPGEdgeImagePair`) and the original action install export into the `I27NG` namespace without editing renderer source.
8. `NotificationGlassIntegration.h` — independent gate, reload, platter install, restore and bounded-scan refresh API.
9. `NotificationGlassIntegration.m` — sole constructor, SpringBoard/iOS gate, Darwin preference observer, conflict fail-closed, finite visible-window scans and preference reload.
10. `README.integration.md` — this integration and validation contract.

No files outside this directory were edited by this worker. No build, package, injection, restart, commit or push was performed.

## Required Makefile translation units

The parent must include **all four** files in the tweak's `_FILES`:

```makefile
NotificationGlass/NotificationGlass.m \
NotificationGlass/NPGGlassPlatterView.m \
NotificationGlass/NPGActionGlass.m \
NotificationGlass/NotificationGlassIntegration.m
```

The fourth TU is mandatory: it owns the constructor and defines the gate exports used by the other runtime files. Headers must not be added as TUs. Requires ARC, blocks, UIKit, Foundation, QuartzCore and CoreFoundation (already common in the parent).

## Enable predicate

```text
com.apple.springboard bundle ID
AND processName == SpringBoard
AND @available(iOS 17.0, *)
AND no latched legacy NPGGlassPlatterView class collision
AND com.ning.notificationplatterglass:NotificationGlassEnabled == YES
```

`NotificationGlassEnabled` defaults to NO on a missing or wrong-type value. CFBoolean and integer CFNumber values are accepted. The 27-animation global enable key is never read. The renderer keeps the original five parameter keys/domain and the original notification observer.

Darwin notification: `com.ning.notificationplatterglass.preferences-changed`.

Constructor checks process/OS/legacy collision before registering preferences or scheduling installation. Non-SpringBoard/iOS <17 installs no hooks or runtime observer. UIKit work is deferred onto the main queue, not executed from a dyld constructor. Reloads synchronize the preference domain and serialize all UI changes on main.

If `objc_lookUpClass("NPGGlassPlatterView")` exists, this module permanently latches fail-closed for that SpringBoard process. Its own classes are `I27NG...`, so its own renderer cannot trigger the collision. Later legacy appearance is checked at gates, disables this module and restores its owned UI. There is no package Conflicts change and no attempt to remove or disable the independent package.

## Disable / restoration

The reload first atomically turns the gate off and invalidates the visible-scan generation; it then restores immediately in the same main-queue turn, without waiting for a new layout or respring:

- `I27NGRestoreAllMaterials()` walks weak owned-native-material registrations, removes every associated owned glass overlay, unregisters stack shading, clears installation/validation ownership, and restores the exact captured native `hidden` value if this module still has the hidden state applied. A separate weak overlay registry also removes orphan siblings whose native material deallocated.
- `I27NGRestoreAllActionGlass()` restores `originalMask` **only when** the current mask pointer is still this state object's `transparentMask`, removes the owned glass views and clears state/ownership. It never overwrites another module's later mask. A material-side association retains restoration state while the material survives even if the old control disappears; the back-reference is weak. Separate weak overlay tracking catches orphan views.
- Action background reuse detaches an older owner before claiming the material, avoiding nested transparent-mask restoration chains.
- Main material/layout/hosting/summary/stack paths, action normal/fast/window/state paths, and delayed live-activity/stack callbacks all gate before applying UI. Queued work cannot restore glass while disabled. Retained renderer preference callbacks only change detached views; they cannot mount overlays.
- Hook implementations remain installed as inert original-forwarding shims rather than attempting unsafe unswizzling of a possibly extended third-party chain.

## Re-enable / installation bounds

Enabling installs each method at most once, preserving its previous IMP. Inherited methods become class-local overrides via `class_addMethod`; existing own methods use `method_setImplementation`. Install guards never recapture the module's own hook. All hooks call the previous implementation before their own gated work. Class discovery has an initial pass plus at most 12 one-second retries; toggling does not re-swizzle an installed method.

Re-enable does not wait for native relayout: three finite main-queue BFS passes at 0/0.20/0.60 seconds visit visible application/foreground-scene windows and invoke the targeted material/action refresh exports. Each pass is bounded by 16 scenes, 128 scene-window candidates plus 128 legacy-window candidates, 32 accepted windows, 4096 queued nodes and depth 48. Hidden branches, the owned renderer subtree and visual-effect internals are skipped. A generation token plus enabled gate cancels obsolete passes. Targets outside these bounds retain the existing layout hooks as the eventual refresh path. There is no unbounded scan loop or automatic restart.

All pure hierarchy selectors remain upstream-identical: 22 relevant selector/helper function bodies were checked byte-for-byte unchanged. Gate checks are in mutation/refresh/hook entry points, not `NPGIsTargetPlatter`, `NPGIsTargetMaterial` or `NPGActionKindForControl`.

## Validation completed

All four TUs passed for both arm64 and arm64e (8/8) with:

```sh
/opt/theos/toolchain/linux/iphone/bin/clang \
  -target arm64-apple-ios16.0 \
  -isysroot /opt/theos/sdks/iPhoneOS16.5.sdk \
  -I/opt/theos/vendor/include -fobjc-arc -fblocks \
  -Wall -Wextra -Werror -Werror=implicit-function-declaration \
  -Werror=incompatible-pointer-types -fsyntax-only -x objective-c FILE.m
```

Repeat with `-target arm64e-apple-ios16.0`. Using deployment 16 additionally checks compatibility with the parent minimum while the constructor restricts runtime activation to 17+.

Renderer SHA-256 (matches upstream):
`f51c9571f824a53bb7c1e1cf33e604dbdffd6bba22f0ba312a7e7cd643de0233`

Stack geometry SHA-256 (matches upstream):
`235602db52609e641c1717e54bd0b8c1cf821f497ad9fcf4276c4a303663d8d8`

The local Alpine clang rejects `-fno-ptrauth-objc-class-ro`; that unsupported flag was not used for these syntax-only checks. No linked binary was generated.

## Not tested by this worker

No UIKit/SpringBoard device execution, deb build/link/signing, runtime IMP-chain instrumentation, actual preference delivery/rapid toggles, legacy-package coexistence, private-class late availability, memory lifecycle stress, or pixel rendering was executed. The parent's native hierarchy/pixel regressions remain separate. Upstream renderer bytes and the selected hierarchy helpers are unchanged, but syntax/equality checks are not substitutes for real UIKit lifecycle and visual tests.
