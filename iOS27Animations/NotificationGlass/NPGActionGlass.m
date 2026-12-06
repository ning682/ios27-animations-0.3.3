#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>
#import "NPGActionGlass.h"
#import "NPGGlassPlatterView.h"
#import "NotificationGlassIntegration.h"

// Only replace the named background view of known notification controls. The
// original material, labels, glyphs, and event targets remain in their hierarchy.
typedef NS_ENUM(NSUInteger, NPGActionKind) {
    NPGActionNone, NPGActionSwipe, NPGActionToggle, NPGActionClearAll, NPGActionQuickAction
};

@interface NPGActionGlassState : NSObject
@property(nonatomic,weak) UIView *material;
@property(nonatomic,strong) CALayer *originalMask;
@property(nonatomic,strong) CALayer *transparentMask;
@property(nonatomic,strong) NPGGlassPlatterView *glass;
@property(nonatomic) NPGActionKind kind;
@property(nonatomic) CGFloat cachedCornerRadius;
@property(nonatomic) BOOL fastPathValid;
@property(nonatomic) BOOL updating;
@end
@implementation NPGActionGlassState
@end

static const void *NPGActionGlassKey = &NPGActionGlassKey;
static const void *NPGActionMaterialOwnerKey = &NPGActionMaterialOwnerKey;
static NSHashTable<NPGActionGlassState *> *NPGOwnedActionStates;
static NSHashTable<NPGGlassPlatterView *> *NPGOwnedActionOverlays;

static BOOL NPGActionIsClass(UIView *view, const char *name);
static UIView *NPGActionAncestor(UIView *view, const char *name);
static UIView *NPGActionReadView(UIView *view, const char *name);
static UIView *NPGActionReadIvarView(UIView *view, const char *name);
static UIView *NPGActionDirectMaterialView(UIView *control);
static BOOL NPGActionContainsForegroundGraphic(UIView *view);
static UIView *NPGActionQuickBackground(UIView *control);
static CGFloat NPGActionReadRadius(UIView *view, const char *name);
static NPGActionKind NPGActionKindForControl(UIView *control);
static UIView *NPGActionBackground(UIView *control, NPGActionKind kind);
static void NPGActionDetach(NPGActionGlassState *state);
static BOOL NPGUpdateActionGlassFast(UIView *control, NPGActionGlassState *state);
static void NPGUpdateActionGlass(UIView *control);
static void NPGActionAfterMove(UIView *control);
static void NPGActionInstallMethod(Class cls, SEL selector, IMP replacement, IMP *original);
static void NPGQuickSetSelected(id self, SEL cmd, BOOL value);
static void NPGQuickSetHighlighted(id self, SEL cmd, BOOL value);
static void NPGQuickInstallStateMethod(Class cls, SEL selector, IMP replacement, IMP *original);
static void NPGActionInstallAvailable(unsigned retries);

static BOOL NPGActionIsClass(UIView *view, const char *name) {
    return view != nil && strcmp(class_getName([view class]), name) == 0;
}

static UIView *NPGActionAncestor(UIView *view, const char *name) {
    for (UIView *node = view.superview; node != nil; node = node.superview)
        if (NPGActionIsClass(node, name)) return node;
    return nil;
}

static UIView *NPGActionReadView(UIView *view, const char *name) {
    if (!view) return nil;
    SEL sel = sel_registerName(name);
    Method method = class_getInstanceMethod(object_getClass(view), sel);
    if (!method || method_getNumberOfArguments(method) != 2) return nil;
    char result[16] = {0};
    method_getReturnType(method, result, sizeof(result));
    if (result[0] != '@') return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(view, sel);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static UIView *NPGActionReadIvarView(UIView *view, const char *name) {
    if (!view || !name) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(view), name);
    if (!ivar) return nil;
    const char *encoding = ivar_getTypeEncoding(ivar);
    if (!encoding || encoding[0] != '@') return nil;
    id value = object_getIvar(view, ivar);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static UIView *NPGActionDirectMaterialView(UIView *control) {
    UIView *match = nil;
    for (UIView *child in control.subviews) {
        if (!NPGActionIsClass(child, "MTMaterialView")) continue;
        if (match != nil) return nil; // Ambiguous layout: leave native controls untouched.
        match = child;
    }
    return match;
}

static BOOL NPGActionContainsForegroundGraphic(UIView *view) {
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:UILabel.class] || [child isKindOfClass:UIImageView.class] ||
            [child isKindOfClass:UIButton.class]) return YES;
        if (NPGActionContainsForegroundGraphic(child)) return YES;
    }
    return NO;
}

// The supplied quick-action trees have an 86pt hit target, but the actual
// circular backdrop lives in a smaller plain UIView. Never replace that wrapper
// (it also owns the glyph), and never use the hit-target frame as glass bounds.
static UIView *NPGActionQuickBackground(UIView *control) {
    UIView *match = nil;
    for (UIView *child in control.subviews) {
        NSArray<UIView *> *candidates = nil;
        if ([child isKindOfClass:UIVisualEffectView.class]) candidates = @[child];
        else if (NPGActionIsClass(child, "UIView")) candidates = child.subviews;
        for (UIView *candidate in candidates) {
            if (![candidate isKindOfClass:UIVisualEffectView.class]) continue;
            if (NPGActionContainsForegroundGraphic(candidate)) return nil;
            if (match) return nil; // Multiple effects: preserve the native layout.
            match = candidate;
        }
    }
    return match;
}

static CGFloat NPGActionReadRadius(UIView *view, const char *name) {
    SEL sel = sel_registerName(name);
    Method method = class_getInstanceMethod(object_getClass(view), sel);
    if (!method || method_getNumberOfArguments(method) != 2) return 0;
    char result[16] = {0};
    method_getReturnType(method, result, sizeof(result));
    if (strcmp(result, @encode(CGFloat)) != 0) return 0;
    return ((CGFloat (*)(id, SEL))objc_msgSend)(view, sel);
}

static NPGActionKind NPGActionKindForControl(UIView *control) {
    if (NPGActionIsClass(control, "CSQuickActionsButton")) {
        NSString *identifier = control.accessibilityIdentifier;
        BOOL namedButton = [identifier isEqualToString:@"flashlight-orb-button"] ||
                           [identifier isEqualToString:@"camera-orb-button"];
        // Pressed/selected are native foreground states, not reasons to detach
        // the glass. Its sibling placement keeps the wrapper's native animation.
        return namedButton && NPGActionAncestor(control, "CSQuickActionsView")
            ? NPGActionQuickAction : NPGActionNone;
    }
    if (NPGActionIsClass(control, "PLPlatterActionButton")) {
        UIView *buttons = NPGActionAncestor(control, "PLPlatterActionButtonsView");
        UIView *presenter = NPGActionAncestor(buttons, "PLActionButtonsPresentingView");
        return NPGActionAncestor(presenter, "NCNotificationListCell") ? NPGActionSwipe : NPGActionNone;
    }
    if (NPGActionIsClass(control, "NCClickInteractionPresentedControl")) {
        return [control.accessibilityIdentifier isEqualToString:@"clear-all-button"] ? NPGActionClearAll : NPGActionNone;
    }
    if (NPGActionIsClass(control, "NCToggleControl")) {
        UIView *pair = NPGActionAncestor(control, "NCToggleControlPair");
        UIView *group = NPGActionAncestor(pair, "NCNotificationListCoalescingControlsView");
        if (NPGActionAncestor(group, "NCNotificationListView")) return NPGActionToggle;
        UIView *section = NPGActionAncestor(control, "NCNotificationListSectionHeaderView");
        // Section-header controls are kept as private ivars on iOS 17.x;
        // neither is guaranteed to have a public Objective-C getter.
        if (section) {
            UIView *clear = NPGActionReadView(section, "clearButton");
            if (!clear) clear = NPGActionReadIvarView(section, "_clearButton");
            UIView *collapse = NPGActionReadView(section, "collapseButton");
            if (!collapse) collapse = NPGActionReadIvarView(section, "_collapseButton");
            if (clear == control || collapse == control) return NPGActionToggle;
        }
    }
    return NPGActionNone;
}

static UIView *NPGActionBackground(UIView *control, NPGActionKind kind) {
    if (kind == NPGActionNone) return nil;
    if (kind == NPGActionQuickAction) return NPGActionQuickBackground(control);
    UIView *material = NPGActionReadView(control, kind == NPGActionSwipe ? "backgroundView" : "backgroundMaterialView");
    if (material == nil && kind != NPGActionSwipe) material = NPGActionReadView(control, "_backgroundMaterialView");
    // In the observed iOS 17.2.1 NCToggleControl tree, the MTMaterialView is
    // a direct child even though the private background getter is unavailable.
    if (kind == NPGActionToggle &&
        (!NPGActionIsClass(material, "MTMaterialView") || material.superview != control))
        material = NPGActionDirectMaterialView(control);
    if (!NPGActionIsClass(material, "MTMaterialView") || material.superview != control) return nil;

    UIView *foreground = NPGActionReadView(control, kind == NPGActionClearAll ? "presentedView" : "titleLabel");
    if (foreground == nil && kind == NPGActionClearAll) foreground = NPGActionReadView(control, "_presentedView");
    UIView *glyph = kind == NPGActionToggle ? NPGActionReadView(control, "glyphView") : nil;
    if (foreground == material || [foreground isDescendantOfView:material] ||
        glyph == material || [glyph isDescendantOfView:material]) return nil;
    if (kind == NPGActionToggle) {
        // The observed NCToggleControl contains a plain UIView inside its
        // direct MTMaterialView, while its UIImageView glyph is a sibling.
        // Don't reject a valid material merely because it has that wrapper.
        if (NPGActionContainsForegroundGraphic(material)) return nil;
    } else if (foreground == nil && glyph == nil && material.subviews.count != 0) {
        return nil;
    }
    return material;
}

static void NPGActionDetach(NPGActionGlassState *state) {
    state.fastPathValid = NO;
    state.kind = NPGActionNone;
    state.cachedCornerRadius = 0;
    UIView *material = state.material;
    CALayer *layer = material.layer;
    // Never overwrite another module's replacement mask.
    if (state.transparentMask && layer.mask == state.transparentMask) layer.mask = state.originalMask;
    if (objc_getAssociatedObject(material, NPGActionMaterialOwnerKey) == state)
        objc_setAssociatedObject(material, NPGActionMaterialOwnerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NPGOwnedActionStates removeObject:state];
    if (state.glass) [NPGOwnedActionOverlays removeObject:state.glass];
    [state.glass removeFromSuperview];
    state.glass = nil;
    state.material = nil;
    state.originalMask = nil;
    state.transparentMask = nil;
}

static BOOL NPGUpdateActionGlassFast(UIView *control, NPGActionGlassState *state) {
    if (!I27NGIsEnabled() || !state || state.updating || state.kind == NPGActionNone || !state.material || !state.glass ||
        !control.window || !state.fastPathValid) return NO;
    UIView *material = state.material;
    NPGGlassPlatterView *glass = state.glass;
    UIView *parent = material.superview;
    if (!parent || glass.superview != parent) return NO;
    switch (state.kind) {
        case NPGActionSwipe:
            if (parent != control || !NPGActionIsClass(control, "PLPlatterActionButton")) return NO;
            break;
        case NPGActionQuickAction:
            if ((parent != control && parent.superview != control) || !NPGActionIsClass(control, "CSQuickActionsButton")) return NO;
            break;
        case NPGActionClearAll:
            if (parent != control || !NPGActionIsClass(control, "NCClickInteractionPresentedControl")) return NO;
            break;
        case NPGActionToggle:
            if (parent != control || !NPGActionIsClass(control, "NCToggleControl")) return NO;
            break;
        default:
            return NO;
    }
    NSArray<UIView *> *siblings = parent.subviews;
    NSUInteger nativeIndex = [siblings indexOfObjectIdenticalTo:material];
    NSUInteger glassIndex = [siblings indexOfObjectIdenticalTo:glass];
    if (nativeIndex == NSNotFound || glassIndex == NSNotFound || glassIndex + 1 != nativeIndex) return NO;
    CGRect bounds = material.bounds;
    CGFloat w = CGRectGetWidth(bounds), h = CGRectGetHeight(bounds);
    if (!isfinite(w) || !isfinite(h) || w <= 2 || h <= 2) return NO;
    CGFloat shortSide = MIN(w, h);
    CGFloat radius;
    if (state.kind == NPGActionQuickAction) {
        radius = shortSide * 0.5;
    } else {
        CGFloat liveRadius = material.layer.cornerRadius;
        CGFloat baseRadius = (liveRadius > 0 && isfinite(liveRadius)) ? liveRadius : state.cachedCornerRadius;
        radius = MIN(baseRadius, shortSide * 0.5);
    }
    if (!(radius > 0 && isfinite(radius))) return NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (fabs(glass.glassCornerRadius - radius) > 0.001) glass.glassCornerRadius = radius;
    CGRect glassBounds = CGRectMake(0, 0, w, h);
    if (!CGRectEqualToRect(glass.bounds, glassBounds)) glass.bounds = glassBounds;
    if (!CGPointEqualToPoint(glass.center, material.center)) glass.center = material.center;
    if (!CGAffineTransformEqualToTransform(glass.transform, material.transform)) glass.transform = material.transform;
    if (glass.hidden != material.hidden) glass.hidden = material.hidden;
    if (fabs(glass.alpha - material.alpha) > 0.001) glass.alpha = material.alpha;
    if (glass.layer.zPosition != material.layer.zPosition) glass.layer.zPosition = material.layer.zPosition;
    BOOL maskMatches = material.layer.mask == state.transparentMask;
    [CATransaction commit];
    return maskMatches;
}

static void NPGUpdateActionGlass(UIView *control) {
    if (!NSThread.isMainThread) return;
    NPGActionGlassState *state = objc_getAssociatedObject(control, NPGActionGlassKey);
    if (!I27NGIsEnabled()) {
        if (state) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            NPGActionDetach(state);
            [CATransaction commit];
        }
        return;
    }
    if (NPGUpdateActionGlassFast(control, state)) return;
    if (state.updating) return;
    NPGActionKind kind = control.window ? NPGActionKindForControl(control) : NPGActionNone;
    UIView *material = NPGActionBackground(control, kind);
    CGRect bounds = material != nil ? material.bounds : CGRectZero;
    CGFloat w = CGRectGetWidth(bounds), h = CGRectGetHeight(bounds);
    if (!isfinite(w) || !isfinite(h) || w <= 2 || h <= 2) material = nil;
    UIView *parent = material.superview;
    if (material == nil && state == nil) return;
    if (state == nil) {
        state = [NPGActionGlassState new];
        objc_setAssociatedObject(control, NPGActionGlassKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    state.updating = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (state.material != material || material == nil) NPGActionDetach(state);
    if (material != nil) {
        NPGActionGlassState *previousOwner = objc_getAssociatedObject(material, NPGActionMaterialOwnerKey);
        if (previousOwner && previousOwner != state) NPGActionDetach(previousOwner);
        state.material = material;
        state.kind = kind;
        if (!NPGOwnedActionStates) NPGOwnedActionStates = [NSHashTable weakObjectsHashTable];
        if (!NPGOwnedActionOverlays) NPGOwnedActionOverlays = [NSHashTable weakObjectsHashTable];
        [NPGOwnedActionStates addObject:state];
        // A live material keeps restoration state alive even if its old control
        // has gone away. The reverse link is weak, so there is no retain cycle.
        objc_setAssociatedObject(material, NPGActionMaterialOwnerKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!state.glass) {
            state.glass = [[NPGGlassPlatterView alloc] initWithFrame:CGRectZero];
            [NPGOwnedActionOverlays addObject:state.glass];
            state.glass.userInteractionEnabled = NO;
            state.glass.accessibilityElementsHidden = YES;
            state.transparentMask = [CALayer layer]; // No visible pixels; keep the system view and its layout state.
        }
        NPGGlassPlatterView *glass = state.glass;
        CGFloat shortSide = MIN(w, h);
        CGFloat radius = kind == NPGActionQuickAction ? shortSide * 0.5 : material.layer.cornerRadius;
        if (!(radius > 0 && isfinite(radius)) && kind != NPGActionClearAll)
            radius = NPGActionReadRadius(control, kind == NPGActionSwipe ? "cornerRadius" : "_cornerRadius");
        if (!(radius > 0 && isfinite(radius))) radius = control.layer.cornerRadius;
        if (!(radius > 0 && isfinite(radius))) radius = shortSide * (kind == NPGActionToggle ? 0.5 : 0.24);
        radius = MIN(radius, shortSide * 0.5);
        state.cachedCornerRadius = radius;
        if (fabs(glass.glassCornerRadius - radius) > 0.001) glass.glassCornerRadius = radius;
        CGRect glassBounds = CGRectMake(0, 0, w, h);
        if (!CGRectEqualToRect(glass.bounds, glassBounds)) glass.bounds = glassBounds;
        if (!CGPointEqualToPoint(glass.center, material.center)) glass.center = material.center;
        if (!CGAffineTransformEqualToTransform(glass.transform, material.transform)) glass.transform = material.transform;
        if (glass.hidden != material.hidden) glass.hidden = material.hidden;
        if (fabs(glass.alpha - material.alpha) > 0.001) glass.alpha = material.alpha;
        if (glass.layer.zPosition != material.layer.zPosition) glass.layer.zPosition = material.layer.zPosition;
        NSArray<UIView *> *siblings = parent.subviews;
        NSUInteger nativeIndex = [siblings indexOfObjectIdenticalTo:material];
        NSUInteger glassIndex = [siblings indexOfObjectIdenticalTo:glass];
        if (nativeIndex != NSNotFound && (glassIndex == NSNotFound || glassIndex + 1 != nativeIndex))
            [parent insertSubview:glass belowSubview:material];
        if (glass.superview == parent && material.layer.mask != state.transparentMask) {
            state.originalMask = material.layer.mask;
            material.layer.mask = state.transparentMask;
        }
        if (glass.superview == parent &&
            state.material.superview == parent &&
            material.layer.mask == state.transparentMask) state.fastPathValid = YES;
    }
    [CATransaction commit];
    state.updating = NO;
}

static void NPGActionAfterMove(UIView *control) {
    if (!NSThread.isMainThread) return;
    NPGActionGlassState *state = objc_getAssociatedObject(control, NPGActionGlassKey);
    if (!I27NGIsEnabled()) { NPGUpdateActionGlass(control); return; }
    state.fastPathValid = NO; // Revalidate notification ancestry after reuse/reparenting.
    // Don't insert subviews during UIKit's window-attachment traversal.
    if (control.window) [control setNeedsLayout];
    else NPGUpdateActionGlass(control);
}

#define NPG_DEFINE_ACTION_HOOKS(prefix) \
    static IMP prefix##OriginalLayout, prefix##OriginalMove; \
    static void prefix##Layout(id self, SEL cmd); \
    static void prefix##Move(id self, SEL cmd); \
    static void prefix##Layout(id self, SEL cmd) { \
        if (prefix##OriginalLayout) ((void (*)(id, SEL))prefix##OriginalLayout)(self, cmd); \
        NPGUpdateActionGlass(self); \
    } \
    static void prefix##Move(id self, SEL cmd) { \
        if (prefix##OriginalMove) ((void (*)(id, SEL))prefix##OriginalMove)(self, cmd); \
        NPGActionAfterMove(self); \
    }
NPG_DEFINE_ACTION_HOOKS(NPGSwipe)
NPG_DEFINE_ACTION_HOOKS(NPGToggle)
NPG_DEFINE_ACTION_HOOKS(NPGClearAll)
NPG_DEFINE_ACTION_HOOKS(NPGQuickAction)
#undef NPG_DEFINE_ACTION_HOOKS

static void NPGActionInstallMethod(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (*original) return; // Never save our own replacement when installation is retried.
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return;
    char result[8] = {0}, receiver[8] = {0}, action[8] = {0};
    method_getReturnType(method, result, sizeof(result));
    method_getArgumentType(method, 0, receiver, sizeof(receiver));
    method_getArgumentType(method, 1, action, sizeof(action));
    if (strcmp(result, "v") || strcmp(receiver, "@") || strcmp(action, ":")) return;
    IMP prior = method_getImplementation(method);
    const char *types = method_getTypeEncoding(method);
    if (!prior || prior == replacement || !types) return;
    *original = prior;
    // If inherited, install a class-local override without mutating UIControl.
    if (!class_addMethod(cls, selector, replacement, types)) *original = method_setImplementation(method, replacement);
}

static IMP NPGQuickOriginalSelected, NPGQuickOriginalHighlighted;
static void NPGQuickSetSelected(id self, SEL cmd, BOOL value) {
    ((void (*)(id, SEL, BOOL))NPGQuickOriginalSelected)(self, cmd, value);
    NPGUpdateActionGlass(self);
}
static void NPGQuickSetHighlighted(id self, SEL cmd, BOOL value) {
    ((void (*)(id, SEL, BOOL))NPGQuickOriginalHighlighted)(self, cmd, value);
    NPGUpdateActionGlass(self);
}

static void NPGQuickInstallStateMethod(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (*original) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 3) return;
    char result[8] = {0}, value[8] = {0};
    method_getReturnType(method, result, sizeof(result));
    method_getArgumentType(method, 2, value, sizeof(value));
    if (strcmp(result, "v") || strcmp(value, @encode(BOOL))) return;
    IMP prior = method_getImplementation(method);
    const char *types = method_getTypeEncoding(method);
    if (!prior || prior == replacement || !types) return;
    *original = prior;
    if (!class_addMethod(cls, selector, replacement, types))
        *original = method_setImplementation(method, replacement);
}

static void NPGActionInstallAvailable(unsigned retries) {
    if (!NSThread.isMainThread || !I27NGCanInstallHooks()) return;
    const struct {
        const char *name;
        IMP layout, move;
        IMP *originalLayout, *originalMove;
    } hooks[] = {
        {"PLPlatterActionButton", (IMP)NPGSwipeLayout, (IMP)NPGSwipeMove, &NPGSwipeOriginalLayout, &NPGSwipeOriginalMove},
        {"NCToggleControl", (IMP)NPGToggleLayout, (IMP)NPGToggleMove, &NPGToggleOriginalLayout, &NPGToggleOriginalMove},
        {"NCClickInteractionPresentedControl", (IMP)NPGClearAllLayout, (IMP)NPGClearAllMove, &NPGClearAllOriginalLayout, &NPGClearAllOriginalMove},
        {"CSQuickActionsButton", (IMP)NPGQuickActionLayout, (IMP)NPGQuickActionMove, &NPGQuickActionOriginalLayout, &NPGQuickActionOriginalMove},
    };
    BOOL missing = NO;
    for (NSUInteger i = 0; i < sizeof(hooks) / sizeof(hooks[0]); ++i) {
        Class cls = objc_lookUpClass(hooks[i].name);
        if (cls == Nil) { missing = YES; continue; }
        if (![cls isSubclassOfClass:UIControl.class]) continue;
        NPGActionInstallMethod(cls, @selector(layoutSubviews), hooks[i].layout, hooks[i].originalLayout);
        NPGActionInstallMethod(cls, @selector(didMoveToWindow), hooks[i].move, hooks[i].originalMove);
        if (strcmp(hooks[i].name, "CSQuickActionsButton") == 0) {
            NPGQuickInstallStateMethod(cls, @selector(setSelected:), (IMP)NPGQuickSetSelected, &NPGQuickOriginalSelected);
            NPGQuickInstallStateMethod(cls, @selector(setHighlighted:), (IMP)NPGQuickSetHighlighted, &NPGQuickOriginalHighlighted);
        }
    }
    if (missing && retries) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NPGActionInstallAvailable(retries - 1);
        });
    }
}

void I27NGRestoreAllActionGlass(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27NGRestoreAllActionGlass(); });
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NPGActionGlassState *state in NPGOwnedActionStates.allObjects) NPGActionDetach(state);
    // Also remove overlays whose weak native material/control has disappeared.
    for (NPGGlassPlatterView *glass in NPGOwnedActionOverlays.allObjects) [glass removeFromSuperview];
    [NPGOwnedActionStates removeAllObjects];
    [NPGOwnedActionOverlays removeAllObjects];
    [CATransaction commit];
}

void I27NGRefreshActionView(UIView *control) {
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    if (NPGActionIsClass(control, "PLPlatterActionButton") ||
        NPGActionIsClass(control, "NCToggleControl") ||
        NPGActionIsClass(control, "NCClickInteractionPresentedControl") ||
        NPGActionIsClass(control, "CSQuickActionsButton")) NPGUpdateActionGlass(control);
}

void NPGInstallActionGlassHooks(void) {
    if (!I27NGCanInstallHooks()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (NSThread.isMainThread) NPGActionInstallAvailable(12);
        else dispatch_async(dispatch_get_main_queue(), ^{ NPGActionInstallAvailable(12); });
    });
}
