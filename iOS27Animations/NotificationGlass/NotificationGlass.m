#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <math.h>
#import <string.h>
#import "NPGGlassPlatterView.h"
#import "NPGActionGlass.h"
#import "NPGStackGeometry.h"
#import "NotificationGlassIntegration.h"

@interface NPGStackRegistration : NSObject
@property(nonatomic, weak) UIView *list;
@property(nonatomic, weak) UIView *cell;
@property(nonatomic, weak) UIView *material;
@end
@implementation NPGStackRegistration
@end

@interface NPGStackListState : NSObject
@property(nonatomic, strong) NSHashTable<NPGGlassPlatterView *> *cards;
@property(nonatomic) BOOL refreshPending;
@end
@implementation NPGStackListState
@end

// Notification-list glass targets are limited to two observed iOS 17.2.1 paths:
// (1) NCNotificationListCell -> NCNotificationShortLookView -> PLPlatterView;
// (2) NCNotificationListCell -> NCNotificationListSupplementaryHostingView ->
//     PLPlatterView containing PLPlatterCustomContentView/CSActivityItemContentView.

static const void *NPGOverlayKey = &NPGOverlayKey;
static const void *NPGInstallingKey = &NPGInstallingKey;
static const void *NPGMaterialCacheKey = &NPGMaterialCacheKey;
static const void *NPGMaterialScanTimeKey = &NPGMaterialScanTimeKey;
static const void *NPGMaterialValidatedKey = &NPGMaterialValidatedKey;
static const void *NPGPlatterScanPendingKey = &NPGPlatterScanPendingKey;
static const void *NPGPlatterScanScheduleTimeKey = &NPGPlatterScanScheduleTimeKey;
static const void *NPGHostingScanTimeKey = &NPGHostingScanTimeKey;
static const CFTimeInterval NPGMaterialRescanInterval = 1.50;
static const CFTimeInterval NPGPlatterScanScheduleInterval = 1.00;
static IMP NPGOrigPlatterLayout;
static IMP NPGOrigPlatterDidMove;
static IMP NPGOrigSummaryLayout;
static IMP NPGOrigSummaryDidMove;
static IMP NPGOrigMaterialLayout;
static IMP NPGOrigHostingLayout;
static IMP NPGOrigStackListLayout;
static Class NPGStackListClass;
static const void *NPGStackListStateKey = &NPGStackListStateKey;
static const void *NPGStackRegistrationKey = &NPGStackRegistrationKey;
static const void *NPGOriginalHiddenKey = &NPGOriginalHiddenKey;
static NSHashTable<UIView *> *NPGOwnedMaterials;
static NSHashTable<NPGGlassPlatterView *> *NPGOwnedOverlays;

static UIView *NPGAncestorWithClass(UIView *view, NSString *name);
static BOOL NPGHasClassInAncestors(UIView *view, NSString *name);
static void NPGFindLiveActivityContent(UIView *root, BOOL *hasCustomContent, BOOL *hasActivityContent);
static BOOL NPGContainsLiveActivityContent(UIView *platter);
static BOOL NPGIsPotentialLiveActivityPlatter(UIView *platter);
static BOOL NPGIsSummaryPlatter(UIView *platter);
static UIView *NPGMaterialPlatterHost(UIView *material);
static BOOL NPGIsTargetPlatter(UIView *platter);
static BOOL NPGIsTargetMaterial(UIView *view);
static UIView *NPGStackListForCell(UIView *cell);
static BOOL NPGStackViewVisible(UIView *view, UIView *list);
static BOOL NPGStackCellDrawsAbove(UIView *front, UIView *rear, UIView *list);
static void NPGRefreshStackList(UIView *list, NPGStackListState *state);
static void NPGScheduleStackRefresh(UIView *list);
static void NPGUntrackStackOverlay(NPGGlassPlatterView *overlay);
static void NPGTrackStackOverlay(UIView *material, UIView *platter, NPGGlassPlatterView *overlay);
static void NPGRestoreMaterial(UIView *material);
static void NPGUpdateMaterial(UIView *material);
static void NPGCollectMaterials(UIView *root, NSHashTable<UIView *> *materials);
static void NPGVisitMaterials(UIView *root, BOOL forceScan);
static void NPGSchedulePlatterScans(UIView *platter);
static void NPGRestorePlatterCache(UIView *platter);
static void NPGPlatterLayout(id self, SEL cmd);
static void NPGPlatterDidMove(id self, SEL cmd);
static void NPGSummaryLayout(id self, SEL cmd);
static void NPGSummaryDidMove(id self, SEL cmd);
static void NPGScanHostingTree(UIView *root);
static void NPGHostingLayout(id self, SEL cmd);
static void NPGMaterialLayout(id self, SEL cmd);
static void NPGStackListLayout(id self, SEL cmd);
static BOOL NPGInstallMethod(Class cls, SEL selector, IMP replacement, IMP *original);
static void NPGInstallAvailableHooks(unsigned retries);

static UIView *NPGAncestorWithClass(UIView *view, NSString *name) {
    const char *target = name.UTF8String;
    if (!target) return nil;
    for (UIView *node = view.superview; node != nil; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (cls && strcmp(cls, target) == 0) return node;
    }
    return nil;
}

static BOOL NPGHasClassInAncestors(UIView *view, NSString *name) {
    return NPGAncestorWithClass(view, name) != nil;
}

static void NPGFindLiveActivityContent(UIView *root, BOOL *hasCustomContent, BOOL *hasActivityContent) {
    if (root == nil || (*hasCustomContent && *hasActivityContent)) return;
    const char *cls = class_getName([root class]);
    if (cls) {
        if (strcmp(cls, "PLPlatterCustomContentView") == 0) *hasCustomContent = YES;
        else if (strcmp(cls, "CSActivityItemContentView") == 0) *hasActivityContent = YES;
    }
    if (*hasCustomContent && *hasActivityContent) return;
    for (UIView *child in root.subviews) {
        NPGFindLiveActivityContent(child, hasCustomContent, hasActivityContent);
        if (*hasCustomContent && *hasActivityContent) return;
    }
}

// One subtree pass finds both classes, preserving the same exact activity test.
static BOOL NPGContainsLiveActivityContent(UIView *platter) {
    BOOL hasCustomContent = NO, hasActivityContent = NO;
    NPGFindLiveActivityContent(platter, &hasCustomContent, &hasActivityContent);
    return hasCustomContent && hasActivityContent;
}

// Live Activities and media-player notifications use a supplementary-hosting
// path rather than NCNotificationShortLookView.
static BOOL NPGIsPotentialLiveActivityPlatter(UIView *platter) {
    BOOL hasCell = NO, hasHosting = NO;
    for (UIView *node = platter.superview; node != nil; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (!cls) continue;
        if (strcmp(cls, "NCNotificationListCell") == 0) hasCell = YES;
        else if (strcmp(cls, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;
        if (hasCell && hasHosting) return YES;
    }
    return NO;
}

// Focus summaries use a separate 63pt platter inside a taller notification
// container. Match its own host, never the enclosing 104pt notification card.
static BOOL NPGIsSummaryPlatter(UIView *platter) {
    const char *selfCls = platter ? class_getName([platter class]) : NULL;
    if (!selfCls || strcmp(selfCls, "NCNotificationSummaryPlatterView") != 0) return NO;
    BOOL hasContaining = NO, hasList = NO;
    for (UIView *node = platter.superview; node != nil; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (!cls) continue;
        if (strcmp(cls, "NCNotificationSummaryPlatterContainingView") == 0) hasContaining = YES;
        else if (strcmp(cls, "NCNotificationListView") == 0) hasList = YES;
        if (hasContaining && hasList) return YES;
    }
    return NO;
}

static UIView *NPGMaterialPlatterHost(UIView *material) {
    for (UIView *node = material.superview; node; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (!cls) continue;
        if (strcmp(cls, "NCNotificationSummaryPlatterView") == 0 ||
            strcmp(cls, "PLPlatterView") == 0) return node;
    }
    return nil;
}

static BOOL NPGIsTargetPlatter(UIView *platter) {
    // Do not classify a summary as an ordinary ShortLook/Live Activity: their
    // surrounding ancestors can also be present, but stack dimming is separate.
    const char *selfCls = platter ? class_getName([platter class]) : NULL;
    if (selfCls && strcmp(selfCls, "NCNotificationSummaryPlatterView") == 0)
        return NPGIsSummaryPlatter(platter);
    BOOL hasCell = NO, hasShortLook = NO, hasHosting = NO, hasDimmable = NO;
    for (UIView *node = platter.superview; node != nil; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (!cls) continue;
        if (strcmp(cls, "NCNotificationListCell") == 0) hasCell = YES;
        else if (strcmp(cls, "NCNotificationShortLookView") == 0) hasShortLook = YES;
        else if (strcmp(cls, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;
        else if (strcmp(cls, "NCDimmableView") == 0) hasDimmable = YES;
    }
    if (hasCell && hasShortLook) return YES;
    if (hasCell && hasHosting && NPGContainsLiveActivityContent(platter)) return YES;
    return !hasCell && !hasHosting && hasDimmable && hasShortLook;
}

static BOOL NPGIsTargetMaterial(UIView *view) {
    const char *viewCls = view ? class_getName([view class]) : NULL;
    if (!viewCls || strcmp(viewCls, "MTMaterialView") != 0) return NO;
    UIView *platter = NPGMaterialPlatterHost(view);
    if (!platter) return NO;
    const char *platterCls = class_getName([platter class]);
    if (platterCls && strcmp(platterCls, "NCNotificationSummaryPlatterView") == 0)
        return platter.window && view.superview == platter && NPGIsSummaryPlatter(platter);
    BOOL hasCell = NO, hasShortLook = NO, hasHosting = NO, hasDimmable = NO;
    for (UIView *node = platter.superview; node != nil; node = node.superview) {
        const char *cls = class_getName([node class]);
        if (!cls) continue;
        if (strcmp(cls, "NCNotificationListCell") == 0) hasCell = YES;
        else if (strcmp(cls, "NCNotificationShortLookView") == 0) hasShortLook = YES;
        else if (strcmp(cls, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;
        else if (strcmp(cls, "NCDimmableView") == 0) hasDimmable = YES;
    }
    BOOL shortLook = hasCell && hasShortLook;
    BOOL banner = !hasCell && !hasHosting && hasDimmable && hasShortLook;
    BOOL liveActivity = hasCell && hasHosting && view.superview == platter && NPGContainsLiveActivityContent(platter);
    if (!liveActivity && !banner && !shortLook) return NO;
    if ((liveActivity || banner) && view.superview != platter) return NO;
    NSString *description = nil;
    @try { description = [view.layer description]; }
    @catch (__unused NSException *exception) { return NO; }
    if (![description containsString:@"MTMaterialLayer"]) return NO;
    // In the supplied Live Activity and banner trees, the full-card material
    // is a direct PLPlatterView child; leave nested content materials alone.
    if (liveActivity || banner) return YES;
    return [description containsString:@"NCNotification"] &&
           [description containsString:@"platters"];
}

static UIView *NPGStackListForCell(UIView *cell) {
    if (!NPGStackListClass) return nil;
    for (UIView *view = cell.superview; view; view = view.superview) {
        if ([view isKindOfClass:NPGStackListClass]) return view;
    }
    return nil;
}

static BOOL NPGStackViewVisible(UIView *view, UIView *list) {
    if (!list.window || view.window != list.window) return NO;
    for (UIView *node = view; node; node = node.superview) {
        if (node.hidden || node.layer.hidden || node.alpha <= 0.01 || node.layer.opacity <= 0.01) return NO;
        if (node == list) return YES;
    }
    return NO;
}

static BOOL NPGStackCellDrawsAbove(UIView *front, UIView *rear, UIView *list) {
    // Compare the sibling branches at their common ancestor, not the y coordinate
    // or the logical item index. Explicit layer z-order takes precedence.
    CALayer *scope = list.layer;
    for (CALayer *a = front.layer; a && a != scope; a = a.superlayer) {
        CALayer *parent = a.superlayer;
        if (!parent) break;
        for (CALayer *b = rear.layer; b && b != scope; b = b.superlayer) {
            if (b.superlayer != parent) continue;
            if (a == b || !isfinite(a.zPosition) || !isfinite(b.zPosition)) return NO;
            if (a.zPosition != b.zPosition) return a.zPosition > b.zPosition;
            NSArray<CALayer *> *siblings = parent.sublayers;
            NSUInteger ai = [siblings indexOfObjectIdenticalTo:a];
            NSUInteger bi = [siblings indexOfObjectIdenticalTo:b];
            return ai != NSNotFound && bi != NSNotFound && ai > bi;
        }
    }
    return NO;
}

static void NPGRefreshStackList(UIView *list, NPGStackListState *state) {
    state.refreshPending = NO;
    if (!I27NGIsEnabled()) {
        for (NPGGlassPlatterView *overlay in state.cards.allObjects) overlay.notificationStackDepth = 0;
        return;
    }
    if (!state.cards.count) return;
    NSArray<NPGGlassPlatterView *> *cards = state.cards.allObjects;
    UIWindow *window = list.window;
    CGRect visibleBounds = window ? CGRectIntersection(list.bounds, [window convertRect:window.bounds toView:list]) : CGRectNull;
    enum { kMaxVisibleStackCards = 32 };
    NPGGlassPlatterView *__strong visibleOverlays[kMaxVisibleStackCards] = {nil};
    UIView *__strong visibleCells[kMaxVisibleStackCards] = {nil};
    NPGStackRect visibleRects[kMaxVisibleStackCards];
    NSUInteger count = 0;

    for (NPGGlassPlatterView *overlay in cards) {
        NPGStackRegistration *entry = objc_getAssociatedObject(overlay, NPGStackRegistrationKey);
        if (entry.list != list) { [state.cards removeObject:overlay]; continue; }
        UIView *cell = entry.cell;
        UIView *material = entry.material;
        if (!cell || !material || !overlay.superview || overlay.superview != material.superview ||
            objc_getAssociatedObject(material, NPGOverlayKey) != overlay ||
            ![overlay isDescendantOfView:cell] || NPGStackListForCell(cell) != list) {
            [state.cards removeObject:overlay];
            objc_setAssociatedObject(overlay, NPGStackRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            overlay.notificationStackDepth = 0;
            continue;
        }
        if (!material.hidden || CGRectIsEmpty(visibleBounds) || !NPGStackViewVisible(overlay, list)) {
            overlay.notificationStackDepth = 0;
            continue;
        }
        CGRect frame = [overlay convertRect:overlay.bounds toView:list];
        NPGStackRect rect = {frame.origin.x, frame.origin.y, frame.size.width, frame.size.height};
        if (!NPGValidStackRect(rect) || !CGRectIntersectsRect(frame, visibleBounds)) {
            overlay.notificationStackDepth = 0;
            continue;
        }
        if (count == kMaxVisibleStackCards) {
            // An unusually busy list is left in the stable appearance. Never
            // run an unbounded pairwise scan or infer depth from partial data.
            for (NPGGlassPlatterView *view in cards) {
                NPGStackRegistration *owner = objc_getAssociatedObject(view, NPGStackRegistrationKey);
                if (owner.list == list) view.notificationStackDepth = 0;
            }
            return;
        }
        visibleOverlays[count] = overlay;
        visibleCells[count] = cell;
        visibleRects[count] = rect;
        ++count;
    }

    for (NSUInteger rear = 0; rear < count; ++rear) {
        NSUInteger depth = 0;
        UIView *firstCoveringCell = nil;
        for (NSUInteger front = 0; front < count; ++front) {
            UIView *frontCell = visibleCells[front];
            if (frontCell == visibleCells[rear] || frontCell == firstCoveringCell) continue;
            if (!NPGStackCoversRear(visibleRects[front], visibleRects[rear]) ||
                !NPGStackCellDrawsAbove(frontCell, visibleCells[rear], list)) continue;
            firstCoveringCell = frontCell;
            if (++depth == 2) break;
        }
        visibleOverlays[rear].notificationStackDepth = depth;
    }
}

static void NPGScheduleStackRefresh(UIView *list) {
    if (!list || !I27NGIsEnabled()) return;
    NPGStackListState *state = objc_getAssociatedObject(list, NPGStackListStateKey);
    if (!state || state.refreshPending || !state.cards.count) return;
    state.refreshPending = YES;
    __weak UIView *weakList = list;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongList = weakList;
        if (strongList) NPGRefreshStackList(strongList, state);
    });
}

static void NPGUntrackStackOverlay(NPGGlassPlatterView *overlay) {
    NPGStackRegistration *entry = objc_getAssociatedObject(overlay, NPGStackRegistrationKey);
    if (!entry) return;
    UIView *list = entry.list;
    NPGStackListState *state = list ? objc_getAssociatedObject(list, NPGStackListStateKey) : nil;
    [state.cards removeObject:overlay];
    objc_setAssociatedObject(overlay, NPGStackRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    overlay.notificationStackDepth = 0;
    NPGScheduleStackRefresh(list);
}

static void NPGTrackStackOverlay(UIView *material, UIView *platter, NPGGlassPlatterView *overlay) {
    UIView *cell = nil;
    if (NPGStackListClass && platter) {
        const char *selfCls = class_getName([platter class]);
        BOOL isSummaryClass = selfCls && strcmp(selfCls, "NCNotificationSummaryPlatterView") == 0;
        BOOL hasShortLook = NO, hasHosting = NO, hasSummaryContaining = NO, hasList = NO;
        for (UIView *node = platter.superview; node != nil; node = node.superview) {
            const char *cls = class_getName([node class]);
            if (!cls) continue;
            if (strcmp(cls, "NCNotificationListCell") == 0) { if (!cell) cell = node; }
            else if (strcmp(cls, "NCNotificationShortLookView") == 0) hasShortLook = YES;
            else if (strcmp(cls, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;
            else if (isSummaryClass && strcmp(cls, "NCNotificationSummaryPlatterContainingView") == 0) hasSummaryContaining = YES;
            else if (isSummaryClass && strcmp(cls, "NCNotificationListView") == 0) hasList = YES;
        }
        BOOL isSummary = isSummaryClass && hasSummaryContaining && hasList;
        if (isSummary || !hasShortLook || hasHosting) cell = nil;
    }
    UIView *list = NPGStackListForCell(cell);
    NPGStackRegistration *entry = objc_getAssociatedObject(overlay, NPGStackRegistrationKey);
    if (list && entry.list == list && entry.cell == cell && entry.material == material) {
        NPGScheduleStackRefresh(list);
        return;
    }
    NPGUntrackStackOverlay(overlay);
    if (!list || !overlay.window || overlay.window != list.window) return;
    NPGStackListState *state = objc_getAssociatedObject(list, NPGStackListStateKey);
    if (!state) {
        state = [NPGStackListState new];
        state.cards = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(list, NPGStackListStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    entry = [NPGStackRegistration new];
    entry.list = list;
    entry.cell = cell;
    entry.material = material;
    objc_setAssociatedObject(overlay, NPGStackRegistrationKey, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [state.cards addObject:overlay];
    NPGScheduleStackRefresh(list);
}

static void NPGRestoreMaterial(UIView *material) {
    NPGGlassPlatterView *overlay = objc_getAssociatedObject(material, NPGOverlayKey);
    NSNumber *originalHidden = objc_getAssociatedObject(material, NPGOriginalHiddenKey);
    if (overlay) {
        NPGUntrackStackOverlay(overlay);
        [overlay removeFromSuperview];
        [NPGOwnedOverlays removeObject:overlay];
    }
    // An ownership marker, not a guessed default, permits native-state restore.
    if (originalHidden && material.hidden) material.hidden = originalHidden.boolValue;
    [NPGOwnedMaterials removeObject:material];
    objc_setAssociatedObject(material, NPGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(material, NPGOriginalHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(material, NPGInstallingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(material, NPGMaterialValidatedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void NPGUpdateMaterial(UIView *material) {
    if (!NSThread.isMainThread) return;
    if (!I27NGIsEnabled()) { NPGRestoreMaterial(material); return; }
    if (CGRectIsEmpty(material.bounds)) { NPGRestoreMaterial(material); return; }
    UIView *parent = material.superview;
    if (parent == nil) { NPGRestoreMaterial(material); return; }
    NPGGlassPlatterView *overlay = objc_getAssociatedObject(material, NPGOverlayKey);
    if (overlay && overlay.superview == parent && material.hidden &&
        [objc_getAssociatedObject(material, NPGMaterialValidatedKey) boolValue]) {
        UIView *host = NPGMaterialPlatterHost(material);
        const char *hostCls = host ? class_getName([host class]) : NULL;
        BOOL confirmedFastHost = NO;
        if (hostCls && strcmp(hostCls, "NCNotificationSummaryPlatterView") == 0) {
            confirmedFastHost = host.window != nil && material.superview == host && NPGIsSummaryPlatter(host);
        } else if (hostCls && strcmp(hostCls, "PLPlatterView") == 0) {
            BOOL hasCell = NO, hasShortLook = NO, hasHosting = NO, hasDimmable = NO;
            for (UIView *node = host.superview; node != nil; node = node.superview) {
                const char *cls = class_getName([node class]);
                if (!cls) continue;
                if (strcmp(cls, "NCNotificationListCell") == 0) hasCell = YES;
                else if (strcmp(cls, "NCNotificationShortLookView") == 0) hasShortLook = YES;
                else if (strcmp(cls, "NCNotificationListSupplementaryHostingView") == 0) hasHosting = YES;
                else if (strcmp(cls, "NCDimmableView") == 0) hasDimmable = YES;
            }
            if (hasCell && hasShortLook) confirmedFastHost = YES;
            else if (!hasCell && !hasHosting && hasDimmable && hasShortLook && material.superview == host) confirmedFastHost = YES;
            else if (hasCell && hasHosting && material.superview == host && NPGContainsLiveActivityContent(host)) confirmedFastHost = YES;
        }
        if (confirmedFastHost) {
            NSArray<UIView *> *siblings = parent.subviews;
            NSUInteger materialIndex = [siblings indexOfObjectIdenticalTo:material];
            NSUInteger overlayIndex = [siblings indexOfObjectIdenticalTo:overlay];
            if (materialIndex != NSNotFound && overlayIndex != NSNotFound && overlayIndex == materialIndex + 1) {
                CGRect frame = (host == parent) ? host.bounds : [host convertRect:host.bounds toView:parent];
                CGFloat radius = host.layer.cornerRadius;
                if (radius <= 0) radius = material.layer.cornerRadius;
                if (radius <= 0) radius = MIN(frame.size.width, frame.size.height) * 0.24;
                if (!CGRectEqualToRect(overlay.frame, frame)) overlay.frame = frame;
                if (fabs(overlay.glassCornerRadius - radius) > 0.01) overlay.glassCornerRadius = radius;
                NPGTrackStackOverlay(material, host, overlay);
                return;
            }
        }
    }
    if (!NPGIsTargetMaterial(material)) {
        NPGRestoreMaterial(material);
        return;
    }
    if (overlay && overlay.superview != parent) {
        NPGUntrackStackOverlay(overlay);
        [overlay removeFromSuperview];
        [NPGOwnedOverlays removeObject:overlay];
        objc_setAssociatedObject(material, NPGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        overlay = nil;
    }
    if ([objc_getAssociatedObject(material, NPGInstallingKey) boolValue]) return;
    UIView *platterHost = NPGMaterialPlatterHost(material);
    CGRect overlayFrame = platterHost
        ? [platterHost convertRect:platterHost.bounds toView:parent]
        : [material convertRect:material.bounds toView:parent];
    CGFloat radius = platterHost.layer.cornerRadius;
    if (radius <= 0) radius = material.layer.cornerRadius;
    if (radius <= 0) radius = MIN(overlayFrame.size.width, overlayFrame.size.height) * 0.24;
    NSUInteger materialIndex = [parent.subviews indexOfObjectIdenticalTo:material];
    if (materialIndex == NSNotFound) materialIndex = 0;
    NSUInteger overlayIndex = MIN(materialIndex + 1, parent.subviews.count);
    NSUInteger currentOverlayIndex = overlay ? [parent.subviews indexOfObjectIdenticalTo:overlay] : NSNotFound;
    if (overlay != nil && overlay.superview == parent && material.hidden &&
        currentOverlayIndex == overlayIndex && CGRectEqualToRect(overlay.frame, overlayFrame) &&
        fabs(overlay.glassCornerRadius - radius) < 0.01) {
        NPGTrackStackOverlay(material, platterHost, overlay);
        return;
    }
    objc_setAssociatedObject(material, NPGInstallingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (platterHost == nil) {
        platterHost = NPGMaterialPlatterHost(material);
        if (platterHost == nil) platterHost = parent;
    }
    if (overlay == nil) {
        if (!NPGOwnedMaterials) NPGOwnedMaterials = [NSHashTable weakObjectsHashTable];
        if (!NPGOwnedOverlays) NPGOwnedOverlays = [NSHashTable weakObjectsHashTable];
        if (!objc_getAssociatedObject(material, NPGOriginalHiddenKey))
            objc_setAssociatedObject(material, NPGOriginalHiddenKey, @(material.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        overlay = [[NPGGlassPlatterView alloc] initWithFrame:CGRectZero];
        [NPGOwnedMaterials addObject:material];
        [NPGOwnedOverlays addObject:overlay];
        objc_setAssociatedObject(material, NPGOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (overlay.superview != nil && overlay.superview != parent) {
        [overlay removeFromSuperview];
    }
    if (overlay.superview != parent || [parent.subviews indexOfObjectIdenticalTo:overlay] != overlayIndex) {
        if (overlay.superview == parent) [overlay removeFromSuperview];
        materialIndex = [parent.subviews indexOfObjectIdenticalTo:material];
        if (materialIndex == NSNotFound) materialIndex = 0;
        overlayIndex = MIN(materialIndex + 1, parent.subviews.count);
        [parent insertSubview:overlay atIndex:overlayIndex];
    }
    objc_setAssociatedObject(material, NPGMaterialValidatedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!CGRectEqualToRect(overlay.frame, overlayFrame)) overlay.frame = overlayFrame;
    if (fabs(overlay.glassCornerRadius - radius) > 0.01) overlay.glassCornerRadius = radius;
    if (!material.hidden) material.hidden = YES;
    NPGTrackStackOverlay(material, platterHost, overlay);
    objc_setAssociatedObject(material, NPGInstallingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void NPGCollectMaterials(UIView *root, NSHashTable<UIView *> *materials) {
    for (UIView *child in root.subviews) {
        const char *cls = class_getName([child class]);
        if (cls && strcmp(cls, "MTMaterialView") == 0) {
            [materials addObject:child];
        } else if (![child isKindOfClass:UIVisualEffectView.class]) {
            NPGCollectMaterials(child, materials);
        }
    }
}

static void NPGVisitMaterials(UIView *root, BOOL forceScan) {
    if (!NSThread.isMainThread) return;
    if (!I27NGIsEnabled()) { NPGRestorePlatterCache(root); return; }
    NSHashTable<UIView *> *cache = objc_getAssociatedObject(root, NPGMaterialCacheKey);
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval lastScan = [objc_getAssociatedObject(root, NPGMaterialScanTimeKey) doubleValue];
    BOOL needsScan = forceScan || cache == nil || now - lastScan >= NPGMaterialRescanInterval;
    if (needsScan) {
        if (cache == nil) cache = [NSHashTable weakObjectsHashTable];
        for (UIView *material in cache.allObjects)
            objc_setAssociatedObject(material, NPGMaterialValidatedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NPGCollectMaterials(root, cache);
        objc_setAssociatedObject(root, NPGMaterialCacheKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(root, NPGMaterialScanTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *material in cache.allObjects) {
        if (material.superview == nil || ![material isDescendantOfView:root]) {
            NPGRestoreMaterial(material);
            [cache removeObject:material];
            continue;
        }
        NPGUpdateMaterial(material);
    }
}

static void NPGSchedulePlatterScans(UIView *platter) {
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval lastScheduled = [objc_getAssociatedObject(platter, NPGPlatterScanScheduleTimeKey) doubleValue];
    if (now - lastScheduled < NPGPlatterScanScheduleInterval ||
        [objc_getAssociatedObject(platter, NPGPlatterScanPendingKey) boolValue]) return;
    objc_setAssociatedObject(platter, NPGPlatterScanScheduleTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    {
        objc_setAssociatedObject(platter, NPGPlatterScanPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakPlatter = platter;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *strongPlatter = weakPlatter;
            if (!strongPlatter) return;
            if (!I27NGIsEnabled()) {
                objc_setAssociatedObject(strongPlatter, NPGPlatterScanPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return;
            }
            if (strongPlatter.window && NPGIsPotentialLiveActivityPlatter(strongPlatter))
                NPGVisitMaterials(strongPlatter, YES);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIView *finalPlatter = weakPlatter;
                if (!finalPlatter) return;
                if (I27NGIsEnabled() && finalPlatter.window && NPGIsPotentialLiveActivityPlatter(finalPlatter))
                    NPGVisitMaterials(finalPlatter, YES);
                objc_setAssociatedObject(finalPlatter, NPGPlatterScanPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            });
        });
    }
}

static void NPGRestorePlatterCache(UIView *platter) {
    NSHashTable<UIView *> *cache = objc_getAssociatedObject(platter, NPGMaterialCacheKey);
    for (UIView *material in cache.allObjects) NPGRestoreMaterial(material);
    [cache removeAllObjects];
    objc_setAssociatedObject(platter, NPGMaterialCacheKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(platter, NPGMaterialScanTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void NPGPlatterLayout(id self, SEL cmd) {
    if (NPGOrigPlatterLayout) ((void (*)(id, SEL))NPGOrigPlatterLayout)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *platter = (UIView *)self;
    if (NPGIsTargetPlatter(platter)) NPGVisitMaterials(platter, NO);
    else if (NPGIsPotentialLiveActivityPlatter(platter)) NPGSchedulePlatterScans(platter);
}

static void NPGPlatterDidMove(id self, SEL cmd) {
    if (NPGOrigPlatterDidMove) ((void (*)(id, SEL))NPGOrigPlatterDidMove)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *platter = (UIView *)self;
    if (NPGIsTargetPlatter(platter)) NPGVisitMaterials(platter, YES);
    else if (NPGHasClassInAncestors(platter, @"NCNotificationListCell")) {
        NPGVisitMaterials(platter, YES);
        if (NPGIsPotentialLiveActivityPlatter(platter)) NPGSchedulePlatterScans(platter);
    } else NPGRestorePlatterCache(platter);
}

static void NPGSummaryLayout(id self, SEL cmd) {
    if (NPGOrigSummaryLayout) ((void (*)(id, SEL))NPGOrigSummaryLayout)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *summary = (UIView *)self;
    if (summary.window && NPGIsSummaryPlatter(summary)) NPGVisitMaterials(summary, NO);
    else NPGRestorePlatterCache(summary);
}

static void NPGSummaryDidMove(id self, SEL cmd) {
    if (NPGOrigSummaryDidMove) ((void (*)(id, SEL))NPGOrigSummaryDidMove)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *summary = (UIView *)self;
    // Do not insert into UIKit's didMoveToWindow traversal. First layout owns
    // installation; leaving the window restores only this summary's material.
    if (summary.window && NPGIsSummaryPlatter(summary)) [summary setNeedsLayout];
    else NPGRestorePlatterCache(summary);
}

static void NPGScanHostingTree(UIView *root) {
    const char *cls = root ? class_getName([root class]) : NULL;
    if (cls && strcmp(cls, "PLPlatterView") == 0) {
        UIView *platter = root;
        if (NPGIsTargetPlatter(platter)) NPGVisitMaterials(platter, NO);
        else NPGRestorePlatterCache(platter);
        if (NPGIsPotentialLiveActivityPlatter(platter)) NPGSchedulePlatterScans(platter);
    }
    for (UIView *child in root.subviews) NPGScanHostingTree(child);
}

static void NPGHostingLayout(id self, SEL cmd) {
    if (NPGOrigHostingLayout) ((void (*)(id, SEL))NPGOrigHostingLayout)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *hosting = (UIView *)self;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval last = [objc_getAssociatedObject(hosting, NPGHostingScanTimeKey) doubleValue];
    if (now - last < 0.20) return;
    objc_setAssociatedObject(hosting, NPGHostingScanTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NPGScanHostingTree(hosting);
}

static void NPGMaterialLayout(id self, SEL cmd) {
    if (NPGOrigMaterialLayout) ((void (*)(id, SEL))NPGOrigMaterialLayout)(self, cmd);
    if (!NSThread.isMainThread || !I27NGIsEnabled()) return;
    UIView *material = (UIView *)self;
    UIView *platter = NPGMaterialPlatterHost(material);
    if (!platter) return;
    // Existing overlays need geometry/z-order refresh. New candidates are
    // inspected only inside a confirmed notification platter.
    if (objc_getAssociatedObject(material, NPGOverlayKey) || NPGIsTargetPlatter(platter))
        NPGUpdateMaterial(material);
}

static void NPGStackListLayout(id self, SEL cmd) {
    if (NPGOrigStackListLayout) ((void (*)(id, SEL))NPGOrigStackListLayout)(self, cmd);
    if (NSThread.isMainThread && I27NGIsEnabled()) NPGScheduleStackRefresh((UIView *)self);
}

static BOOL NPGInstallMethod(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls || !I27NGCanInstallHooks()) return NO;
    if (*original) return *original != replacement;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char result[8] = {0}, receiver[8] = {0}, action[8] = {0};
    method_getReturnType(method, result, sizeof(result));
    method_getArgumentType(method, 0, receiver, sizeof(receiver));
    method_getArgumentType(method, 1, action, sizeof(action));
    if (strcmp(result, "v") || strcmp(receiver, "@") || strcmp(action, ":")) return NO;
    const char *types = method_getTypeEncoding(method);
    IMP prior = method_getImplementation(method);
    if (!types || !prior || prior == replacement) return NO;
    // Capture before publishing; inherited methods become a class-local entry.
    // Never mutate the superclass method obtained by class_getInstanceMethod.
    *original = prior;
    if (!class_addMethod(cls, selector, replacement, types))
        *original = method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    return *original != NULL && *original != replacement;
}

void I27NGRestoreAllMaterials(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ I27NGRestoreAllMaterials(); });
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *material in NPGOwnedMaterials.allObjects) NPGRestoreMaterial(material);
    // Native materials can deallocate while their sibling overlays survive.
    for (NPGGlassPlatterView *overlay in NPGOwnedOverlays.allObjects) {
        NPGUntrackStackOverlay(overlay);
        [overlay removeFromSuperview];
    }
    [NPGOwnedMaterials removeAllObjects];
    [NPGOwnedOverlays removeAllObjects];
    [CATransaction commit];
}

void I27NGRefreshMaterialView(UIView *view) {
    const char *cls = view ? class_getName([view class]) : NULL;
    if (NSThread.isMainThread && I27NGIsEnabled() && cls && strcmp(cls, "MTMaterialView") == 0)
        NPGUpdateMaterial(view);
}

static void NPGInstallAvailableHooks(unsigned retries) {
    if (!NSThread.isMainThread || !I27NGCanInstallHooks()) return;
    BOOL missing = NO;
    Class listClass = objc_lookUpClass("NCNotificationListView");
    if (listClass && [listClass isSubclassOfClass:UIView.class]) {
        if (NPGInstallMethod(listClass, @selector(layoutSubviews), (IMP)NPGStackListLayout, &NPGOrigStackListLayout))
            NPGStackListClass = listClass;
    } else if (!listClass) missing = YES;
    Class platterClass = objc_lookUpClass("PLPlatterView");
    if (platterClass && [platterClass isSubclassOfClass:UIView.class]) {
        NPGInstallMethod(platterClass, @selector(layoutSubviews), (IMP)NPGPlatterLayout, &NPGOrigPlatterLayout);
        NPGInstallMethod(platterClass, @selector(didMoveToWindow), (IMP)NPGPlatterDidMove, &NPGOrigPlatterDidMove);
    } else if (!platterClass) missing = YES;
    Class hostingClass = objc_lookUpClass("NCNotificationListSupplementaryHostingView");
    if (hostingClass && [hostingClass isSubclassOfClass:UIView.class])
        NPGInstallMethod(hostingClass, @selector(layoutSubviews), (IMP)NPGHostingLayout, &NPGOrigHostingLayout);
    else if (!hostingClass) missing = YES;
    Class materialClass = objc_lookUpClass("MTMaterialView");
    if (materialClass && [materialClass isSubclassOfClass:UIView.class])
        NPGInstallMethod(materialClass, @selector(layoutSubviews), (IMP)NPGMaterialLayout, &NPGOrigMaterialLayout);
    else if (!materialClass) missing = YES;
    Class summaryClass = objc_lookUpClass("NCNotificationSummaryPlatterView");
    if (summaryClass && [summaryClass isSubclassOfClass:UIView.class]) {
        NPGInstallMethod(summaryClass, @selector(layoutSubviews), (IMP)NPGSummaryLayout, &NPGOrigSummaryLayout);
        NPGInstallMethod(summaryClass, @selector(didMoveToWindow), (IMP)NPGSummaryDidMove, &NPGOrigSummaryDidMove);
    } else if (!summaryClass) missing = YES;
    if (missing && retries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NPGInstallAvailableHooks(retries - 1);
    });
}

void I27NGInstallPlatterHooks(void) {
    if (!I27NGCanInstallHooks()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (NSThread.isMainThread) NPGInstallAvailableHooks(12);
        else dispatch_async(dispatch_get_main_queue(), ^{ NPGInstallAvailableHooks(12); });
    });
}
