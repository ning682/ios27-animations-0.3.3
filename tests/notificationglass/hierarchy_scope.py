#!/usr/bin/env python3
"""Execute extracted production hierarchy predicates with Linux libobjc stand-ins.
No iOS package is built; UIKit geometry/rendering/lifecycle still need a device.
"""
from pathlib import Path
import glob
import subprocess
import tempfile

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1] / 'iOS27Animations/NotificationGlass'
root = ROOT
actions = (root / 'NPGActionGlass.m').read_text()
tweak = (root / 'NotificationGlass.m').read_text()

def extract(source, name):
    import re
    match = re.search(r'^static [^\n]*\b' + name + r'\([^\n]*\) \{', source, re.M)
    if not match:
        raise AssertionError('Production function not found: ' + name)
    return source[match.start():source.index('\n}', match.end()) + 2]

pieces = [(TESTS / 'hierarchy_standins.m').read_text(),
          '@interface NSException : NSObject @end\n@implementation NSException @end\n']
start = actions.index('typedef NS_ENUM(NSUInteger, NPGActionKind)')
pieces.append(actions[start:actions.index('\n};', start) + 3])
for name in ('NPGActionIsClass', 'NPGActionAncestor', 'NPGActionDirectMaterialView',
             'NPGActionContainsForegroundGraphic', 'NPGActionQuickBackground',
             'NPGActionKindForControl', 'NPGActionBackground'):
    pieces.append(extract(actions, name))
for name in ('NPGHasClassInAncestors', 'NPGAncestorWithClass', 'NPGFindLiveActivityContent',
             'NPGContainsLiveActivityContent', 'NPGIsLiveActivityPlatter',
             'NPGIsShortLookNotificationPlatter', 'NPGIsBannerPlatter',
             'NPGIsSummaryPlatter', 'NPGMaterialPlatterHost',
             'NPGIsTargetPlatter', 'NPGIsTargetMaterial'):
    pieces.append(extract(tweak, name))
pieces.append(r'''
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); abort(); } } while (0)
int main(void) {
    unsigned checks = 0;
    UIView *quick = [CSQuickActionsView new];
    UIView *button = [CSQuickActionsButton new];
    button.accessibilityIdentifier = @"camera-orb-button";
    add(quick, button);
    UIView *wrapper = [UIView new], *effect = [UIVisualEffectView new];
    add(button, wrapper); add(wrapper, effect); add(wrapper, [UIImageView new]);
    CHECK(NPGActionKindForControl(button) == NPGActionQuickAction);
    CHECK(NPGActionBackground(button, NPGActionQuickAction) == effect);
    CHECK(NPGActionBackground(button, NPGActionNone) == nil);
    button.accessibilityIdentifier = @"flashlight-orb-button";
    CHECK(NPGActionKindForControl(button) == NPGActionQuickAction);
    // Both known buttons retain the same native material target across every
    // selected/highlighted combination, including a pressed active flashlight.
    for (NSString *identifier in @[@"camera-orb-button", @"flashlight-orb-button"]) {
        button.accessibilityIdentifier = identifier;
        for (unsigned selected = 0; selected < 2; ++selected) {
            for (unsigned highlighted = 0; highlighted < 2; ++highlighted) {
                ((UIControl *)button).selected = selected;
                ((UIControl *)button).highlighted = highlighted;
                NPGActionKind kind = NPGActionKindForControl(button);
                CHECK(kind == NPGActionQuickAction);
                CHECK(NPGActionBackground(button, kind) == effect);
                CHECK(effect.superview == wrapper);
            }
        }
    }
    ((UIControl *)button).selected = NO;
    ((UIControl *)button).highlighted = NO;
    button.accessibilityIdentifier = @"unrelated-button";
    CHECK(NPGActionKindForControl(button) == NPGActionNone);
    button.accessibilityIdentifier = @"camera-orb-button";
    button.superview = [UIView new];
    CHECK(NPGActionKindForControl(button) == NPGActionNone);
    button.superview = quick;
    UIView *graphic = [UIImageView new]; add(effect, graphic);
    CHECK(NPGActionQuickBackground(button) == nil);
    effect.subviews = nil;
    add(effect, [UIView new]);
    CHECK(NPGActionQuickBackground(button) == effect);
    add(wrapper, [UIVisualEffectView new]);
    CHECK(NPGActionQuickBackground(button) == nil);
    wrapper.subviews = [NSArray arrayWithObjects:(id[]){effect, [UIImageView new]} count:2];
    CHECK(NPGActionQuickBackground(button) == effect);
    UIView *direct = [CSQuickActionsButton new]; add(direct, [UIVisualEffectView new]);
    CHECK(NPGActionQuickBackground(direct) == direct.subviews->entries[0]);
    UIView *deep = [CSQuickActionsButton new], *outer = [UIView new], *inner = [UIView new];
    add(deep, outer); add(outer, inner); add(inner, [UIVisualEffectView new]);
    CHECK(NPGActionQuickBackground(deep) == nil);

    UIView *list = [NCNotificationListView new], *cell = [NCNotificationListCell new];
    UIView *shortlook = [NCNotificationShortLookView new], *platter = [PLPlatterView new];
    UIView *containing = [NCNotificationSummaryPlatterContainingView new];
    UIView *summary = [NCNotificationSummaryPlatterView new];
    UIView *material = [MTMaterialView new], *content = [PLPlatterCustomContentView new];
    add(list, cell); add(cell, shortlook); add(shortlook, platter);
    add(platter, containing); add(containing, summary); add(summary, material); add(summary, content);
    summary.window = [UIView new];
    CHECK(NPGIsSummaryPlatter(summary));
    CHECK(NPGAncestorWithClass(summary, @"NCNotificationListCell") == cell);
    CHECK(NPGIsTargetPlatter(summary));
    CHECK(NPGMaterialPlatterHost(material) == summary);
    CHECK(NPGIsTargetMaterial(material));
    UIView *nested = [MTMaterialView new]; add(content, nested);
    CHECK(NPGMaterialPlatterHost(nested) == summary);
    CHECK(!NPGIsTargetMaterial(nested));
    UIView *ordinary = [MTMaterialView new]; add(platter, ordinary);
    CHECK(NPGMaterialPlatterHost(ordinary) == platter);
    CHECK(NPGIsTargetMaterial(ordinary));
    CHECK(NPGIsTargetPlatter(platter));
    CHECK(!NPGIsTargetMaterial(content));
    summary.window = nil;
    CHECK(!NPGIsTargetMaterial(material));
    summary.window = [UIView new]; summary.superview = list;
    CHECK(!NPGIsSummaryPlatter(summary));
    CHECK(!NPGIsTargetPlatter(summary));
    CHECK(!NPGIsTargetMaterial(material));
    summary.superview = containing; containing.superview = [UIView new];
    CHECK(!NPGIsSummaryPlatter(summary));
    CHECK(!NPGIsTargetMaterial(material));
    CHECK(NPGMaterialPlatterHost([MTMaterialView new]) == nil);
    printf("%u extracted production hierarchy checks passed (stand-ins, not UIKit)\n", checks);
    return 0;
}
''')
headers = glob.glob('/usr/lib/gcc/*/*/include/objc/runtime.h')
if not headers:
    raise SystemExit('Linux libobjc development headers required; no test executed')
with tempfile.TemporaryDirectory(prefix='npg-hierarchy-') as folder:
    source = Path(folder) / 'scope.m'
    binary = Path(folder) / 'scope'
    source.write_text('\n\n'.join(pieces))
    subprocess.run(['clang', '-x', 'objective-c', '-fobjc-runtime=gcc', '-fobjc-exceptions',
                    '-fconstant-string-class=NSString', '-Wall', '-Wextra', '-Werror',
                    '-I' + str(Path(headers[0]).parent.parent), str(source), '-lobjc',
                    '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
