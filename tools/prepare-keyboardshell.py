#!/usr/bin/env python3
"""Verify immutable KeyboardShell17 source and stage gated build files into Generated/.

Never modifies iOS27Animations/KeyboardShell17/. All staged files live under
iOS27Animations/KeyboardShell17Feature/Generated/.
"""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANIM = ROOT / 'iOS27Animations'
UPSTREAM = ANIM / 'KeyboardShell17'
MANIFEST = ANIM / 'KeyboardShell17-manifest.json'
GENERATED = ANIM / 'KeyboardShell17Feature' / 'Generated'

HEADERS = [
    'KeyboardShell.h',
    'KS17Preferences.h',
]

SOURCES = [
    'Tweak.m',
    'KeyboardViews.m',
    'Keyplane.m',
    'KeyplaneImages.m',
    'KeyPreview.m',
    'Dock.m',
    'CandidateBar.m',
    'Snapshots.m',
]


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def verify_upstream() -> dict:
    manifest = json.loads(MANIFEST.read_text(encoding='utf-8'))
    actual = {
        p.relative_to(UPSTREAM).as_posix(): sha(p.read_bytes())
        for p in sorted(UPSTREAM.rglob('*'))
        if p.is_file()
    }
    if actual != manifest['files']:
        missing = sorted(set(manifest['files']) - set(actual))
        extra = sorted(set(actual) - set(manifest['files']))
        changed = sorted(k for k in actual.keys() & manifest['files'].keys() if actual[k] != manifest['files'][k])
        raise SystemExit(f'KeyboardShell17 immutable source mismatch: missing={missing} extra={extra} changed={changed}')
    return manifest


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f'prepare-keyboardshell: expected 1 match for {label}, found {count}')
    return text.replace(old, new, 1)


def stage_tweak(text: str) -> str:
    # Omit only the extra contour overlay; keep the keyboard's existing shape.
    for call in (
        '    KSGRefreshContours(frontLayouts, frontPlanes);\n',
        '            KSGClearAllContours();\n',
        '        KSGInitializeContours();\n',
    ):
        text = replace_once(text, call, '', 'Tweak.remove-added-contour')
    text = '#import "../KeyboardShell17Integration.h"\nvoid KS17ClearAllTintedNativeSurfaces(void);\n' + text
    text = replace_once(
        text,
        'static void KS17PrefsChanged(__unused CFNotificationCenterRef center, __unused void *observer,\n'
        '                             __unused CFStringRef name, __unused const void *object,\n'
        '                             __unused CFDictionaryRef userInfo) {\n'
        '    dispatch_async(dispatch_get_main_queue(), ^{\n'
        '        KS17ReloadPreferences();\n'
        '        KS17RefreshCandidateHighlight();\n'
        '        RefreshImmediately();\n'
        '    });\n'
        '}',
        'static void KS17PrefsChanged(__unused CFNotificationCenterRef center, __unused void *observer,\n'
        '                             __unused CFStringRef name, __unused const void *object,\n'
        '                             __unused CFDictionaryRef userInfo) {\n'
        '    dispatch_async(dispatch_get_main_queue(), ^{\n'
        '        if (!I27KS17IsEnabled()) return;\n'
        '        KS17ReloadPreferences();\n'
        '        KS17RefreshCandidateHighlight();\n'
        '        RefreshImmediately();\n'
        '    });\n'
        '}',
        'Tweak.KS17PrefsChanged',
    )
    text = replace_once(
        text,
        'static void Refresh(void) {\n    if (applicationSnapshotPending && !captureWindow) return;',
        'static void Refresh(void) {\n    if (!I27KS17IsEnabled()) { I27KS17DeactivateAll(); return; }\n    if (applicationSnapshotPending && !captureWindow) return;',
        'Tweak.Refresh',
    )
    text = replace_once(
        text,
        'void RefreshImmediately(void) {\n    if (!NSThread.isMainThread || refreshing || (applicationSnapshotPending && !captureWindow)) return;',
        'void RefreshImmediately(void) {\n    if (!I27KS17IsEnabled() || !NSThread.isMainThread || refreshing || (applicationSnapshotPending && !captureWindow)) return;',
        'Tweak.RefreshImmediately',
    )
    text = replace_once(
        text,
        'void QueueRefresh(void) {\n    if (refreshQueued || applicationSnapshotPending || refreshing) return;',
        'void QueueRefresh(void) {\n    if (!I27KS17IsEnabled() || refreshQueued || applicationSnapshotPending || refreshing) return;',
        'Tweak.QueueRefresh',
    )
    text = replace_once(
        text,
        'static void Observe(UIView *view) {\n    if (!NSThread.isMainThread || PreparingSnapshot(view.window) || RenderingDockArtwork(view)) return;',
        'static void Observe(UIView *view) {\n    if (!I27KS17IsEnabled() || !NSThread.isMainThread || PreparingSnapshot(view.window) || RenderingDockArtwork(view)) return;',
        'Tweak.Observe',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view) {\n        ((void (*)(id, SEL))original)(view, selector);\n        Observe(view);\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view) {\n        ((void (*)(id, SEL))original)(view, selector);\n        if (I27KS17IsEnabled()) Observe(view);\n    }));',
        'Tweak.HookVoid',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, BOOL value) {\n        ((void (*)(id, SEL, BOOL))original)(view, selector, value);\n        if (NSThread.isMainThread) after(view);\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, BOOL value) {\n        ((void (*)(id, SEL, BOOL))original)(view, selector, value);\n        if (I27KS17IsEnabled() && NSThread.isMainThread) after(view);\n    }));',
        'Tweak.HookFlag',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id object) {\n        ((void (*)(id, SEL, id))original)(view, selector, object);\n        if (NSThread.isMainThread) after(view, object);\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id object) {\n        ((void (*)(id, SEL, id))original)(view, selector, object);\n        if (I27KS17IsEnabled() && NSThread.isMainThread) after(view, object);\n    }));',
        'Tweak.HookObject',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *layout, NSSet<UITouch *> *touches, UIEvent *event) {\n        if (!NSThread.isMainThread || observingKeyboardTouch) {',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *layout, NSSet<UITouch *> *touches, UIEvent *event) {\n        if (!I27KS17IsEnabled() || !NSThread.isMainThread || observingKeyboardTouch) {',
        'Tweak.HookKeyboardTouches',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *plane, id value) {\n        if (!NSThread.isMainThread) {',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *plane, id value) {\n        if (!I27KS17IsEnabled() || !NSThread.isMainThread) {',
        'Tweak.HookNativeKeyplaneRender',
    )
    text = replace_once(
        text,
        '            Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id bitmap, CGFloat size, id keyplane) {\n                ((void (*)(id, SEL, id, CGFloat, id))original)(view, selector, bitmap, size, keyplane);\n                NativeKeyplaneImageChanged(view);\n            }));',
        '            Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id bitmap, CGFloat size, id keyplane) {\n                ((void (*)(id, SEL, id, CGFloat, id))original)(view, selector, bitmap, size, keyplane);\n                if (I27KS17IsEnabled()) NativeKeyplaneImageChanged(view);\n            }));',
        'Tweak.HookKeyplaneImageCommits1',
    )
    text = replace_once(
        text,
        '    Install(cls, splitSelector, method, imp_implementationWithBlock(^(UIView *view, id image, id left, id right, id keyplane) {\n        ((void (*)(id, SEL, id, id, id, id))original)(view, splitSelector, image, left, right, keyplane);\n        NativeKeyplaneImageChanged(view);\n    }));',
        '    Install(cls, splitSelector, method, imp_implementationWithBlock(^(UIView *view, id image, id left, id right, id keyplane) {\n        ((void (*)(id, SEL, id, id, id, id))original)(view, splitSelector, image, left, right, keyplane);\n        if (I27KS17IsEnabled()) NativeKeyplaneImageChanged(view);\n    }));',
        'Tweak.HookKeyplaneImageCommits2',
    )
    text = replace_once(
        text,
        '            Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, uintptr_t value, id object) {\n                ((void (*)(id, SEL, uintptr_t, id))original)(view, selector, value, object);\n                if (!NSThread.isMainThread) return;\n                if ((int32_t)value <= 0) Press(view, object, NO);\n            }));',
        '            Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, uintptr_t value, id object) {\n                ((void (*)(id, SEL, uintptr_t, id))original)(view, selector, value, object);\n                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;\n                if ((int32_t)value <= 0) Press(view, object, NO);\n            }));',
        'Tweak.HookPress1',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id object, CGPoint at, uintptr_t execution) {\n        if (NSThread.isMainThread) Press(view, object, YES);\n        ((void (*)(id, SEL, id, CGPoint, uintptr_t))original)(view, selector, object, at, execution);\n        if (NSThread.isMainThread && !observingKeyboardTouch) ProbeKeyPreview(view);\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, id object, CGPoint at, uintptr_t execution) {\n        if (I27KS17IsEnabled() && NSThread.isMainThread) Press(view, object, YES);\n        ((void (*)(id, SEL, id, CGPoint, uintptr_t))original)(view, selector, object, at, execution);\n        if (I27KS17IsEnabled() && NSThread.isMainThread && !observingKeyboardTouch) ProbeKeyPreview(view);\n    }));',
        'Tweak.HookPress2',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, BOOL enabled, id label, uintptr_t value) {\n        ((void (*)(id, SEL, BOOL, id, uintptr_t))original)(view, selector, enabled, label, value);\n        if (!NSThread.isMainThread) return;',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *view, BOOL enabled, id label, uintptr_t value) {\n        ((void (*)(id, SEL, BOOL, id, uintptr_t))original)(view, selector, enabled, label, value);\n        if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;',
        'Tweak.HookReturnPresentation',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *dock, id button, id event) {\n        if (NSThread.isMainThread && [button isKindOfClass:UIView.class]) NoteDockTap(dock, button);\n        ((void (*)(id, SEL, id, id))original)(dock, selector, button, event);\n        if (NSThread.isMainThread) QueueRefresh();\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(UIView *dock, id button, id event) {\n        if (I27KS17IsEnabled() && NSThread.isMainThread && [button isKindOfClass:UIView.class]) NoteDockTap(dock, button);\n        ((void (*)(id, SEL, id, id))original)(dock, selector, button, event);\n        if (I27KS17IsEnabled() && NSThread.isMainThread) QueueRefresh();\n    }));',
        'Tweak.HookDockTap',
    )
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^(id owner) {\n        ((void (*)(id, SEL))original)(owner, selector);\n        if (NSThread.isMainThread) NoteDictationStatus(owner, started);\n        else dispatch_async(dispatch_get_main_queue(), ^{ NoteDictationStatus(owner, started); });\n    }));',
        '    Install(cls, selector, method, imp_implementationWithBlock(^(id owner) {\n        ((void (*)(id, SEL))original)(owner, selector);\n        if (!I27KS17IsEnabled()) return;\n        if (NSThread.isMainThread) NoteDictationStatus(owner, started);\n        else dispatch_async(dispatch_get_main_queue(), ^{ if (I27KS17IsEnabled()) NoteDictationStatus(owner, started); });\n    }));',
        'Tweak.HookDictationStatus',
    )
    text = replace_once(
        text,
        '__attribute__((constructor)) static void Start(void) {',
        'void I27KS17DeactivateAll(void) {\n'
        '    if (!NSThread.isMainThread || !states) return;\n'
        '    refreshing = YES;\n'
        '    @try {\n'
        '        [UIView performWithoutAnimation:^{\n'
        '            for (UIWindow *window in states.keyEnumerator.allObjects) {\n'
        '                Reset([states objectForKey:window]);\n'
        '                [states removeObjectForKey:window];\n'
        '            }\n'
        '            foregroundRebuildUntil = 0;\n'
        '            PruneDockArtwork();\n'
        '            RefreshCandidateBars(nil);\n'
        '            KS17RefreshCandidateHighlight();\n'
        '            RefreshKeyboardOutlines();\n'
        '            PruneKeyboardViews([NSSet set]);\n'
        '            KS17ClearAllTintedNativeSurfaces();\n'
        '        }];\n'
        '    } @finally {\n'
        '        refreshing = NO;\n'
        '    }\n'
        '}\n\n'
        'void I27KS17RefreshAfterEnable(void) {\n'
        '    if (!NSThread.isMainThread || !I27KS17IsEnabled()) return;\n'
        '    KS17ReloadPreferences();\n'
        '    KS17RefreshCandidateHighlight();\n'
        '    RefreshImmediately();\n'
        '}\n\n'
        'void I27KS17StartHooks(void) {\n'
        '    static BOOL started = NO;\n'
        '    if (started) return;\n'
        '    started = YES;',
        'Tweak.Start',
    )
    text = replace_once(
        text,
        '        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification\n'
        '                                                        object:nil\n'
        '                                                         queue:NSOperationQueue.mainQueue\n'
        '                                                    usingBlock:^(__unused NSNotification *note) {\n'
        '            KS17ReloadPreferences();\n'
        '            KS17RefreshCandidateHighlight();\n'
        '            QueueRefresh();\n'
        '        }];',
        '        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification\n'
        '                                                        object:nil\n'
        '                                                         queue:NSOperationQueue.mainQueue\n'
        '                                                    usingBlock:^(__unused NSNotification *note) {\n'
        '            if (!I27KS17IsEnabled()) return;\n'
        '            KS17ReloadPreferences();\n'
        '            KS17RefreshCandidateHighlight();\n'
        '            QueueRefresh();\n'
        '        }];',
        'Tweak.BecomeActive',
    )
    text = replace_once(
        text,
        '        NSLog(@"[KeyboardShell17] 0.9.8 loaded in %@", NSProcessInfo.processInfo.processName);\n    }\n}',
        '        QueueRefresh();\n        NSLog(@"[KeyboardShell17] 0.9.8 loaded in %@", NSProcessInfo.processInfo.processName);\n    }\n}',
        'Tweak.EndStart',
    )
    return text


def stage_candidate_bar(text: str) -> str:
    text = '#import "../KeyboardShell17Integration.h"\n' + text
    text = replace_once(
        text,
        'static BOOL UseCompactNativeCandidateStyle(void) {\n    if (!NSThread.isMainThread) return NO;',
        'static BOOL UseCompactNativeCandidateStyle(void) {\n    if (!I27KS17IsEnabled() || !NSThread.isMainThread) return NO;',
        'CandidateBar.UseCompactNativeCandidateStyle',
    )
    text = replace_once(
        text,
        '                if (!NSThread.isMainThread) return;\n                if (view.window && !PreparingSnapshot(view.window)) RefreshImmediately();',
        '                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;\n                if (view.window && !PreparingSnapshot(view.window)) RefreshImmediately();',
        'CandidateBar.Waveform',
    )
    text = replace_once(
        text,
        '        Install(base, paint, m, imp_implementationWithBlock(^(id selfObj, id image, id color) {\n            if (NSThread.isMainThread && KS17IsCandidateCell(selfObj)) {',
        '        Install(base, paint, m, imp_implementationWithBlock(^(id selfObj, id image, id color) {\n            if (I27KS17IsEnabled() && NSThread.isMainThread && KS17IsCandidateCell(selfObj)) {',
        'CandidateBar.HighlightBase',
    )
    text = replace_once(
        text,
        '        Install(cell, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {\n            ((void (*)(id, SEL))orig)(selfObj, layout);\n            if (!NSThread.isMainThread) return;',
        '        Install(cell, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {\n            ((void (*)(id, SEL))orig)(selfObj, layout);\n            if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;',
        'CandidateBar.HighlightCell',
    )
    text = replace_once(
        text,
        '            Install(grid, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {\n                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);\n                ((void (*)(id, SEL))orig)(selfObj, layout);\n                if (!NSThread.isMainThread) return;',
        '            Install(grid, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {\n                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);\n                ((void (*)(id, SEL))orig)(selfObj, layout);\n                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;',
        'CandidateBar.HighlightGridLayout',
    )
    text = replace_once(
        text,
        '            Install(grid, update, m, imp_implementationWithBlock(^(UIView *selfObj) {\n                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);\n                ((void (*)(id, SEL))orig)(selfObj, update);\n                if (!NSThread.isMainThread) return;',
        '            Install(grid, update, m, imp_implementationWithBlock(^(UIView *selfObj) {\n                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);\n                ((void (*)(id, SEL))orig)(selfObj, update);\n                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;',
        'CandidateBar.HighlightGridUpdate',
    )
    return text


def stage_snapshots(text: str) -> str:
    text = '#import "../KeyboardShell17Integration.h"\n' + text
    text = replace_once(
        text,
        '    Install(cls, selector, method, imp_implementationWithBlock(^id(UIView *view, BOOL afterUpdates) {\n        if (!NSThread.isMainThread || takingKeyboardSnapshot)',
        '    Install(cls, selector, method, imp_implementationWithBlock(^id(UIView *view, BOOL afterUpdates) {\n        if (!I27KS17IsEnabled() || !NSThread.isMainThread || takingKeyboardSnapshot)',
        'Snapshots.HookKeyboardSnapshot',
    )
    text = replace_once(
        text,
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            if ([note.name isEqualToString:UIApplicationWillResignActiveNotification]) {',
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            if (!I27KS17IsEnabled()) return;\n            if ([note.name isEqualToString:UIApplicationWillResignActiveNotification]) {',
        'Snapshots.AppDeactivate',
    )
    text = replace_once(
        text,
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            (void)note;\n            RemoveNotesSnapshotArtwork(nil);',
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            (void)note;\n            if (!I27KS17IsEnabled()) return;\n            RemoveNotesSnapshotArtwork(nil);',
        'Snapshots.AppActivate',
    )
    text = replace_once(
        text,
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            UIScene *scene = [note.object isKindOfClass:UIScene.class] ? note.object : nil;\n            if ([note.name isEqualToString:UISceneWillDeactivateNotification]) {',
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            if (!I27KS17IsEnabled()) return;\n            UIScene *scene = [note.object isKindOfClass:UIScene.class] ? note.object : nil;\n            if ([note.name isEqualToString:UISceneWillDeactivateNotification]) {',
        'Snapshots.SceneDeactivate',
    )
    text = replace_once(
        text,
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            UIScene *scene = [note.object isKindOfClass:UIScene.class] ? note.object : nil;\n            if (scene) [snapshotScenes removeObject:scene];',
        '        [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *note) {\n            if (!I27KS17IsEnabled()) return;\n            UIScene *scene = [note.object isKindOfClass:UIScene.class] ? note.object : nil;\n            if (scene) [snapshotScenes removeObject:scene];',
        'Snapshots.SceneActivate',
    )
    return text


def stage_keyboard_views(text: str) -> str:
    text = '#import "../KeyboardShell17Integration.h"\n' + text
    text = replace_once(
        text,
        'void KS17ReloadPreferences(void) {\n    NSDictionary *raw = KS17ReadConfigDictionary();',
        'void KS17ReloadPreferences(void) {\n    I27KS17AcquireKS17SnapshotAccess();\n    NSDictionary *raw = KS17ReadConfigDictionary();',
        'KeyboardViews.ReloadPrefs',
    )
    text = replace_once(
        text,
        'BOOL KS17HideCandidateHighlightEnabled(void) {\n    if (!gKS17PrefsLoaded || CACurrentMediaTime() - gKS17LastPrefsCheck > 2.0) {',
        'BOOL KS17HideCandidateHighlightEnabled(void) {\n    if (!I27KS17IsEnabled()) return NO;\n    if (!gKS17PrefsLoaded || CACurrentMediaTime() - gKS17LastPrefsCheck > 2.0) {',
        'KeyboardViews.HideHighlight',
    )
    text = replace_once(
        text,
        'void PruneKeyboardViews(NSSet<UIView *> *seenBackings) {',
        'void KS17ClearAllTintedNativeSurfaces(void) {\n'
        '    for (UIView *view in tintedNativeSurfaces.allObjects) ClearNativeBackground(view);\n'
        '}\n\n'
        'void PruneKeyboardViews(NSSet<UIView *> *seenBackings) {',
        'KeyboardViews.ClearTinted',
    )
    return text


def build_outputs() -> dict:
    verify_upstream()
    outputs = {}
    for name in HEADERS:
        text = (UPSTREAM / name).read_text(encoding='utf-8')
        if name == 'KeyboardShell.h':
            text = replace_once(
                text,
                '/* RimEffects.m */\n'
                'void KSGInitializeContours(void);\n'
                'void KSGRefreshContours(NSMapTable<UIWindow *, UIView *> *frontLayouts,\n'
                '                        NSMapTable<UIWindow *, UIView *> *frontPlanes);\n'
                'void KSGRemoveContourForLayout(UIView *layout);\n'
                'void KSGClearAllContours(void);\n\n',
                '', 'KeyboardShell.remove-added-contour-declarations',
            )
        outputs[name] = text.encode('utf-8')
    for name in SOURCES:
        text = (UPSTREAM / name).read_text(encoding='utf-8')
        if name == 'Tweak.m':
            text = stage_tweak(text)
        elif name == 'CandidateBar.m':
            text = stage_candidate_bar(text)
        elif name == 'Snapshots.m':
            text = stage_snapshots(text)
        elif name == 'KeyboardViews.m':
            text = stage_keyboard_views(text)
        elif name == 'Keyplane.m':
            text = replace_once(text, '    KSGRemoveContourForLayout(state.layout);\n',
                                '', 'Keyplane.remove-added-contour-cleanup')
        outputs[name] = text.encode('utf-8')
    return outputs


def write_if_changed(path: Path, data: bytes) -> None:
    if not path.exists() or path.read_bytes() != data:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + '.tmp')
        tmp.write_bytes(data)
        tmp.replace(path)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--check', action='store_true')
    args = ap.parse_args()
    outputs = build_outputs()
    if args.check:
        for name, data in outputs.items():
            target = GENERATED / name
            if not target.exists() or target.read_bytes() != data:
                raise SystemExit(f'Stale/missing generated KeyboardShell17 file: {target}')
        actual = {p.name for p in GENERATED.glob('*') if p.is_file()}
        if actual != set(outputs):
            raise SystemExit(f'Unexpected generated KeyboardShell17 files: {sorted(actual ^ set(outputs))}')
        print(f'PASS: KeyboardShell17 upstream verified (32 files) and {len(outputs)} staged files current')
    else:
        GENERATED.mkdir(parents=True, exist_ok=True)
        for name, data in outputs.items():
            write_if_changed(GENERATED / name, data)
        for p in GENERATED.glob('*'):
            if p.is_file() and p.name not in outputs:
                p.unlink()
        print(f'Staged {len(outputs)} KeyboardShell17 files into {GENERATED}')


if __name__ == '__main__':
    main()
