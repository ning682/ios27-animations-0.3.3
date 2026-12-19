#import "Bridge.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>

static char kNGBindingKey, kNGClockReplayKey;
static NSHashTable<UISwitch *> *gNGBoundSwitches;
static NSHashTable<UISwitch *> *NGBoundSwitches(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gNGBoundSwitches = [NSHashTable weakObjectsHashTable]; });
    return gNGBoundSwitches;
}
static BOOL NGIsClock(void) {
    static BOOL isClock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        isClock = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobiletimer"];
    });
    return isClock;
}
static Class NGAlarmCellClass(void) {
    static Class cls;
    if (!cls) cls = NSClassFromString(@"MTAAlarmTableViewCell");
    return cls;
}
static Class NGSwitchComponentClass(void) {
    static Class cls;
    if (!cls) cls = NSClassFromString(@"NGTheseusSwitch");
    return cls;
}
#if NG_CLOCK_TRACE
static void NGClockTrace(UISwitch *source, UIView *overlay, NSString *event) {
    if (!NGIsClock()) return;
    NSMutableArray *ancestors = [NSMutableArray array];
    for (UIView *v = overlay.superview; v && ancestors.count < 8; v = v.superview) {
        if (v.layer.animationKeys.count) [ancestors addObject:@{ @"class": NSStringFromClass(v.class), @"keys": v.layer.animationKeys }];
    }
    NSLog(@"[TheseusClock] %@ native=%p overlay=%p on=%d nativeKeys=%@ overlayKeys=%@ ancestors=%@",
          event, source, overlay, source.isOn, source.layer.animationKeys, overlay.layer.animationKeys, ancestors);
}
#else
#define NGClockTrace(source, overlay, event) do {} while (0)
#endif
static void NGWithoutAnimation(void (^changes)(void)) {
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        @try { changes(); } @finally { [CATransaction commit]; }
    }];
}
static void NGScheduleSwitchSyncAfter(UISwitch *source, NSTimeInterval delay);
@class NGSwitchBinding;
static void NGRestoreParentClip(NGSwitchBinding *binding);
static void NGUpdateParentClip(NGSwitchBinding *binding, UIView *parent);

@interface NGSwitchBinding : NSObject
@property(nonatomic,weak) UISwitch *source;
@property(nonatomic,strong) UIView *overlay;
@property(nonatomic) CGFloat originalAlpha;
@property(nonatomic) BOOL originalAccessibility;
@property(nonatomic) BOOL forwarding;
@property(nonatomic) BOOL modifyingNative;
@property(nonatomic) BOOL syncScheduled;
@property(nonatomic) BOOL pendingAnimated;
@property(nonatomic) BOOL refreshing;
@property(nonatomic) BOOL refreshScheduled;
@property(nonatomic) BOOL enabledKnown;
@property(nonatomic) BOOL mirroredEnabled;
@property(nonatomic) NSUInteger clockResetVersion;
@property(nonatomic,weak) UIView *unclippedParent;
@property(nonatomic) BOOL unclippedParentOriginal;
@property(nonatomic) BOOL geometryKnown;
@property(nonatomic,weak) UIView *lastParent;
@property(nonatomic) CGPoint lastCenter;
@property(nonatomic) CGAffineTransform lastTransform;
@property(nonatomic) BOOL lastHidden;
- (void)commit:(BOOL)value;
@end

static void NGRestoreParentClip(NGSwitchBinding *binding) {
    UIView *parent = binding.unclippedParent;
    if (parent) {
        if (parent.clipsToBounds != binding.unclippedParentOriginal) {
            parent.clipsToBounds = binding.unclippedParentOriginal;
        }
        binding.unclippedParent = nil;
        binding.unclippedParentOriginal = NO;
    }
}

// Many third-party apps wrap UISwitch in a tight clipsToBounds container
// (e.g. 51x31pt) that slices off the expanded 59.3x39.7pt liquid glass lens.
// Reversibly unclip only compact non-scroll wrappers; restore on reparent/removal.
static void NGUpdateParentClip(NGSwitchBinding *binding, UIView *parent) {
    if (NGIsClock() || !parent) return;
    if (binding.unclippedParent && binding.unclippedParent != parent) {
        NGRestoreParentClip(binding);
    }
    if ([parent isKindOfClass:UIScrollView.class] || [parent isKindOfClass:UIWindow.class]) return;
    CGRect bounds = parent.bounds;
    BOOL isTightWrapper = CGRectGetWidth(bounds) < 80.0 || CGRectGetHeight(bounds) < 56.0;
    if (isTightWrapper && parent.clipsToBounds) {
        if (binding.unclippedParent != parent) {
            binding.unclippedParent = parent;
            binding.unclippedParentOriginal = YES;
        }
        parent.clipsToBounds = NO;
    } else if (!isTightWrapper && binding.unclippedParent == parent) {
        NGRestoreParentClip(binding);
    }
}

// A replay ticket belongs to a table + logical index path, never to a
// reusable cell. The real native valueChanged is still delivered immediately.
@interface NGClockReplayTicket : NSObject
@property(nonatomic,copy) NSIndexPath *path;
@property(nonatomic) BOOL value;
@property(nonatomic) NSInteger rowCount;
@property(nonatomic) NSInteger sectionCount;
@property(nonatomic) CFTimeInterval expires;
@property(nonatomic,weak) NGSwitchBinding *lastBinding;
@property(nonatomic) NSUInteger lastResetVersion;
@property(nonatomic) BOOL scheduled;
@end
@implementation NGClockReplayTicket
@end

static UITableView *NGClockTableForSource(UISwitch *source, UITableViewCell **outCell) {
    UITableViewCell *cell = nil;
    for (UIView *v = source.superview; v; v = v.superview) {
        if (!cell && [v isKindOfClass:UITableViewCell.class]) cell = (UITableViewCell *)v;
        if (cell && [v isKindOfClass:UITableView.class]) {
            if (outCell) *outCell = cell;
            return (UITableView *)v;
        }
    }
    return nil;
}

static NGSwitchBinding *NGClockFindBinding(UIView *view) {
    if ([view isKindOfClass:UISwitch.class]) return objc_getAssociatedObject(view, &kNGBindingKey);
    for (UIView *child in view.subviews) {
        NGSwitchBinding *binding = NGClockFindBinding(child);
        if (binding) return binding;
    }
    return nil;
}

// Called after a cell has been configured and reset. UIKit may not have
// installed its new index path until the current layout transaction finishes.
void NGClockScheduleReplay(UITableView *table) {
    if (!NGIsClock() || !table || !NSThread.isMainThread) return;
    NGClockReplayTicket *ticket = objc_getAssociatedObject(table, &kNGClockReplayKey);
    if (!ticket) return;
    if (CACurrentMediaTime() > ticket.expires) {
        objc_setAssociatedObject(table, &kNGClockReplayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (ticket.scheduled) return;
    ticket.scheduled = YES;
    __weak UITableView *weakTable = table;
    dispatch_async(dispatch_get_main_queue(), ^{
        UITableView *current = weakTable;
        if (!current || objc_getAssociatedObject(current, &kNGClockReplayKey) != ticket) return;
        ticket.scheduled = NO;
        if (CACurrentMediaTime() > ticket.expires || !current.window ||
            current.numberOfSections != ticket.sectionCount ||
            ticket.path.section >= current.numberOfSections ||
            [current numberOfRowsInSection:ticket.path.section] != ticket.rowCount ||
            ticket.path.row >= ticket.rowCount || current.editing) return;
        UITableViewCell *cell = [current cellForRowAtIndexPath:ticket.path];
        Class alarmCellClass = NGAlarmCellClass();
        if (!cell.window || !alarmCellClass || ![cell isKindOfClass:alarmCellClass] ||
            ![current.indexPathsForVisibleRows containsObject:ticket.path] ||
            ![[current indexPathForCell:cell] isEqual:ticket.path]) return;
        NGSwitchBinding *binding = NGClockFindBinding(cell);
        UISwitch *source = binding.source;
        id<NGSwitchComponent> component = (id)binding.overlay;
        if (!binding || !source.window || !source.enabled || !source.userInteractionEnabled ||
            binding.overlay.hidden || !binding.overlay.window ||
            source.isOn != ticket.value || [component isOn] != ticket.value ||
            [component clockTouchActive]) return;
        // If the original animation survived, do nothing. Replay only after
        // an actual reset, or after UIKit installs a different cell at this row.
        if (ticket.lastBinding == binding && ticket.lastResetVersion == binding.clockResetVersion) return;
        ticket.lastBinding = binding;
        ticket.lastResetVersion = binding.clockResetVersion;
        NGClockTrace(source, binding.overlay, @"rowVisualReplay");
        [component replayClockTransition:ticket.value];
    });
}

static UITableView *NGClockBeginReplay(NGSwitchBinding *binding, BOOL value) {
    UITableViewCell *cell = nil;
    UITableView *table = NGClockTableForSource(binding.source, &cell);
    Class alarmCellClass = NGAlarmCellClass();
    if (!table || !alarmCellClass || ![cell isKindOfClass:alarmCellClass]) return nil;
    // Supersede an older tap before validating the new ticket.
    objc_setAssociatedObject(table, &kNGClockReplayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSIndexPath *path = [table indexPathForCell:cell];
    if (!path || table.editing || !table.window || path.section >= table.numberOfSections ||
        ![table.indexPathsForVisibleRows containsObject:path]) return nil;
    NGClockReplayTicket *ticket = [NGClockReplayTicket new];
    ticket.path = path;
    ticket.value = value;
    ticket.sectionCount = table.numberOfSections;
    ticket.rowCount = [table numberOfRowsInSection:path.section];
    ticket.expires = CACurrentMediaTime() + 0.65;
    ticket.lastBinding = binding;
    ticket.lastResetVersion = binding.clockResetVersion;
    objc_setAssociatedObject(table, &kNGClockReplayKey, ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return table;
}

@implementation NGSwitchBinding
- (void)dealloc {
    NGRestoreParentClip(self);
    [_overlay removeFromSuperview];
}
- (void)commit:(BOOL)value {
    UISwitch *source = self.source;
    if (!source || !source.enabled || !source.userInteractionEnabled || self.forwarding || self.overlay.hidden) return;
    if (source.isOn == value) return;
    NGClockTrace(source, self.overlay, @"userCommit");
    void (^commitNativeValue)(void) = ^{
        self.forwarding = YES;
        @try { [source setOn:value animated:NO]; }
        @finally { self.forwarding = NO; }
        [source sendActionsForControlEvents:UIControlEventValueChanged];
    };
    if (NGIsClock()) {
        UITableView *replayTable = NGClockBeginReplay(self, value);
        // Both directions can trigger host list updates during rapid tapping.
        BOOL animationsWereEnabled = [UIView areAnimationsEnabled];
        @try {
            [UIView setAnimationsEnabled:NO];
            NGWithoutAnimation(commitNativeValue);
        } @finally { [UIView setAnimationsEnabled:animationsWereEnabled]; }
        NGClockTrace(source, self.overlay, @"actionReturned");
        NGClockScheduleReplay(replayTable);
    } else {
        commitNativeValue();
    }
    // Reconcile any synchronous rejection or reconfiguration by the host.
    // Clock sync is immediate; other apps retain coalesced asynchronous sync.
    NGScheduleSwitchSync(source);
}
@end

static void NGApplySwitchState(UISwitch *source, NGSwitchBinding *binding) {
    if (binding.forwarding) return;
    id<NGSwitchComponent> component = (id)binding.overlay;
    BOOL displayed = [(id)component isOn];
    BOOL native = source.isOn;
    BOOL wantAnimated = binding.pendingAnimated;
    binding.pendingAnimated = NO;
    BOOL enabled = source.enabled;
    BOOL enabledDirty = !binding.enabledKnown || binding.mirroredEnabled != enabled;
    NSString *label = source.accessibilityLabel;
    BOOL labelDirty = binding.overlay.accessibilityLabel != label && ![binding.overlay.accessibilityLabel isEqualToString:label];
    BOOL alphaDirty = binding.overlay.alpha != binding.originalAlpha;
    BOOL clockDirty = NGIsClock() && (source.layer.opacity != 0 || [source.layer animationForKey:@"opacity"] != nil);
    if (displayed == native && !enabledDirty && !labelDirty && !alphaDirty && !clockDirty) return;
    if (displayed != native && wantAnimated && !NGIsClock() &&
        source.window && !source.hidden && !binding.overlay.hidden && !CGRectIsEmpty(source.bounds) &&
        [component respondsToSelector:@selector(playProgrammaticTransition:)]) {
        [component playProgrammaticTransition:native];
        displayed = native;
    }
    NGWithoutAnimation(^{
        // UIKit's animated flag describes the native control, not a user gesture
        // on our overlay. A same-value refresh must be a strict no-op.
        if (displayed != native) {
            NGClockTrace(source, binding.overlay, @"nativeValueChanged");
            [component setOn:native animated:NO];
            if (NGIsClock()) {
                binding.clockResetVersion++;
                NGClockScheduleReplay(NGClockTableForSource(source, NULL));
            }
        }
        if (enabledDirty) {
            SEL selector = @selector(setControlEnabled:);
            if ([binding.overlay respondsToSelector:selector])
                ((void(*)(id,SEL,BOOL))objc_msgSend)(binding.overlay,selector,enabled);
            binding.enabledKnown = YES;
            binding.mirroredEnabled = enabled;
        }
        if (labelDirty)
            binding.overlay.accessibilityLabel = label;
        if (alphaDirty) binding.overlay.alpha = binding.originalAlpha;
        if (clockDirty) {
            // The sibling overlay owns its visuals; never let a native opacity
            // transition briefly reveal the underlying switch during a list update.
            if (source.layer.opacity != 0) source.layer.opacity = 0;
            if ([source.layer animationForKey:@"opacity"]) [source.layer removeAnimationForKey:@"opacity"];
        }
    });
}

static void NGScheduleSwitchSyncAfter(UISwitch *source, NSTimeInterval delay) {
    if (!NSThread.isMainThread) return;
    NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
    if (!binding || binding.syncScheduled) return;
    binding.syncScheduled = YES;
    __weak UISwitch *weakSource = source;
    __weak NGSwitchBinding *weakBinding = binding;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UISwitch *current = weakSource;
        NGSwitchBinding *expected = weakBinding;
        if (!current || !expected || objc_getAssociatedObject(current, &kNGBindingKey) != expected) return;
        expected.syncScheduled = NO;
        if (expected.forwarding) { NGScheduleSwitchSync(current); return; }
        NGApplySwitchState(current, expected);
    });
}

void NGScheduleSwitchSync(UISwitch *source) {
    if (NGIsQQSwitchHost()) { NGQQSyncSwitch(source); return; }
    if (!NSThread.isMainThread) return;
    if (NGIsClock()) {
        // Clock reconfigures visible cells during the same layout transaction.
        // The native value must be reflected before the cell becomes visible.
        NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
        if (binding && !binding.forwarding) NGApplySwitchState(source, binding);
        return;
    }
    NGScheduleSwitchSyncAfter(source, 0);
}

void NGScheduleSwitchSyncAnimated(UISwitch *source, BOOL animated) {
    if (animated && !NGIsClock() && NSThread.isMainThread) {
        NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
        if (binding && !binding.forwarding) binding.pendingAnimated = YES;
    }
    NGScheduleSwitchSync(source);
}

void NGPrewarmSwitchEngine(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!NGBundleResources()) return;
        Class component = NGSwitchComponentClass();
        SEL sel = @selector(prewarmMetal);
        if (component && [component respondsToSelector:sel]) {
            ((void(*)(id, SEL))objc_msgSend)(component, sel);
        }
    });
}

BOOL NGClockHasSwitchOverlay(UISwitch *source) {
    if (!NGIsClock()) return NO;
    NGSwitchBinding *binding = objc_getAssociatedObject(source,&kNGBindingKey);
    return binding.overlay.superview != nil;
}

void NGRemoveSwitch(UISwitch *source) {
    if (NGIsQQSwitchHost()) { NGQQRemoveSwitch(source); return; }
    [NGBoundSwitches() removeObject:source];
    NGSwitchBinding *binding = objc_getAssociatedObject(source,&kNGBindingKey);
    if (!binding) return;
    NGWithoutAnimation(^{
        NGRestoreParentClip(binding);
        [binding.overlay removeFromSuperview];
        objc_setAssociatedObject(source,&kNGBindingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        source.alpha = binding.originalAlpha;
        source.isAccessibilityElement = binding.originalAccessibility;
    });
}

void NGRemoveAllSwitches(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ NGRemoveAllSwitches(); }); return; }
    if (NGIsQQSwitchHost()) { NGQQRemoveAllSwitches(); return; }
    for (UISwitch *source in NGBoundSwitches().allObjects) NGRemoveSwitch(source);
}

// UIKit can move a view without calling its layoutSubviews (for example,
// center-only changes in a reusable list). Keep the sibling's model geometry
// in sync without touching value, gesture, replay or renderer state.
static void NGApplySwitchGeometry(UISwitch *source, NGSwitchBinding *binding, UIView *parent) {
    CGSize size = CGSizeMake(63,28);
    CGPoint center = [source convertPoint:CGPointMake(CGRectGetMidX(source.bounds),CGRectGetMidY(source.bounds)) toView:parent];
    // convertPoint already includes the affine translation. The sibling will
    // apply that same translation through its transform; do not count it twice.
    // Keep Clock's proven geometry path exactly as before.
    if (!NGIsClock()) {
        center.x -= source.transform.tx;
        center.y -= source.transform.ty;
    }
    CGRect bounds = (CGRect){CGPointZero,size};
    if (!CGRectEqualToRect(binding.overlay.bounds, bounds)) binding.overlay.bounds = bounds;
    if (!CGPointEqualToPoint(binding.overlay.center, center)) binding.overlay.center = center;
    if (!CGAffineTransformEqualToTransform(binding.overlay.transform, source.transform)) binding.overlay.transform = source.transform;
    BOOL hidden = source.hidden || CGRectIsEmpty(source.bounds);
    if (binding.overlay.hidden != hidden) binding.overlay.hidden = hidden;
}

static void NGPerformRefresh(UISwitch *source);

// Never mutate the host's view tree from inside a UIKit layout pass: a
// specifier reload can lay out the same switch many times per turn, and
// inserting or re-framing a sibling there feeds the layout engine back into
// itself. Coalesce to one refresh per runloop turn instead.
static void NGScheduleRefresh(UISwitch *source) {
    NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
    if (!binding || binding.refreshScheduled) return;
    binding.refreshScheduled = YES;
    __weak UISwitch *weakSource = source;
    __weak NGSwitchBinding *weakBinding = binding;
    dispatch_async(dispatch_get_main_queue(), ^{
        NGSwitchBinding *expected = weakBinding;
        if (expected) expected.refreshScheduled = NO;
        UISwitch *current = weakSource;
        if (!current || !expected || objc_getAssociatedObject(current, &kNGBindingKey) != expected) return;
        NGPerformRefresh(current);
    });
}

void NGSyncSwitchGeometry(UISwitch *source) {
    if (NGIsQQSwitchHost()) { NGQQRefreshSwitch(source); return; }
    // Clock already has transaction-specific layout and replay handling.
    // Leave that proven path unchanged in this targeted fix.
    if (!NSThread.isMainThread || NGIsClock() || !NGSwitchFeatureEnabled()) return;
    if (!source.window) return;
    NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
    if (!binding) { NGRefreshSwitch(source); return; }
    UIView *parent = source.superview;
    if (binding.geometryKnown && parent && binding.lastParent == parent &&
        binding.overlay.superview == parent && source.alpha == 0 && !source.isAccessibilityElement) {
        BOOL hidden = source.hidden || CGRectIsEmpty(source.bounds);
        CGPoint center = [source convertPoint:CGPointMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds)) toView:parent];
        center.x -= source.transform.tx;
        center.y -= source.transform.ty;
        if (binding.lastHidden == hidden &&
            CGPointEqualToPoint(binding.lastCenter, center) &&
            CGAffineTransformEqualToTransform(binding.lastTransform, source.transform) &&
            binding.overlay.userInteractionEnabled == source.userInteractionEnabled) {
            return;
        }
    }
    NGScheduleRefresh(source);
}

void NGRefreshSwitch(UISwitch *source) {
    if (NGIsQQSwitchHost()) { NGQQRefreshSwitch(source); return; }
    if (!NSThread.isMainThread || ![source isKindOfClass:UISwitch.class]) return;
    if (!NGSwitchFeatureEnabled()) { NGRemoveSwitch(source); return; }
    NGSwitchBinding *binding = objc_getAssociatedObject(source,&kNGBindingKey);
    if (!source.superview || !source.window || CGRectIsEmpty(source.bounds)) {
        if (NGIsClock()) { NGRemoveSwitch(source); return; }
        if (binding) {
            // Keep the lightweight overlay shell across off-screen cell reuse /
            // transient layout passes instead of tearing down and reallocating.
            // TheseusSwitch.didMoveToWindow already releases all Metal resources.
            binding.geometryKnown = NO;
            if (binding.overlay && !binding.overlay.hidden) {
                NGWithoutAnimation(^{ binding.overlay.hidden = YES; });
            }
            if (!source.superview) NGRestoreParentClip(binding);
        }
        return;
    }
    BOOL newlyBound = !binding;
    if (!binding) {
        if (!NGBundleResources()) return; // Do not hide a working native control if resources are missing.
        NGPrewarmSwitchEngine();
        binding = [NGSwitchBinding new]; binding.source = source;
        binding.originalAlpha = source.alpha; binding.originalAccessibility = source.isAccessibilityElement;
        Class component = NGSwitchComponentClass(); if (!component) return;
        binding.overlay = [[component alloc] initWithFrame:CGRectMake(0,0,63,28)];
        __weak NGSwitchBinding *weak = binding;
        [(id<NGSwitchComponent>)binding.overlay setOnChanged:^(BOOL value) { [weak commit:value]; }];
        binding.overlay.accessibilityIdentifier = @"NGSwitchOverlay";
        binding.overlay.clipsToBounds = NO;
        objc_setAssociatedObject(source,&kNGBindingKey,binding,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [NGBoundSwitches() addObject:source];
    }
    if (!NGIsClock()) {
        // First binding also goes through the coalesced path so nothing is
        // inserted while the host is mid-layout.
        NGScheduleRefresh(source);
        return;
    }
    if (binding.refreshing) return;
    binding.refreshing = YES;
    UIView *parent = source.superview;
    BOOL parentChanged = binding.overlay.superview != parent;
    if (parentChanged && NGIsClock()) {
        binding.clockResetVersion++;
        [(id<NGSwitchComponent>)binding.overlay resetForClockReuse:source.isOn];
    }
    @try {
        NGWithoutAnimation(^{
        if (binding.overlay.superview != parent) { [binding.overlay removeFromSuperview]; [parent insertSubview:binding.overlay aboveSubview:source]; }
        // Preserve the original Theseus 63 x 28 track and Layout defaults.
        NGApplySwitchGeometry(source, binding, parent);
        if (binding.overlay.userInteractionEnabled != source.userInteractionEnabled) binding.overlay.userInteractionEnabled = source.userInteractionEnabled;
        binding.modifyingNative = YES;
        if (source.alpha != 0) source.alpha = 0;
        if (source.isAccessibilityElement) source.isAccessibilityElement = NO;
        binding.modifyingNative = NO;
        if (NGIsClock()) {
            if (source.layer.opacity != 0) source.layer.opacity = 0;
            if ([source.layer animationForKey:@"opacity"]) [source.layer removeAnimationForKey:@"opacity"];
            NGClockTrace(source, binding.overlay, @"layout");
        }
        });
    } @finally { binding.refreshing = NO; binding.modifyingNative = NO; }
    if (newlyBound || (NGIsClock() && parentChanged)) NGApplySwitchState(source, binding);
    else NGScheduleSwitchSync(source);
}

// The deferred, non-Clock half of a refresh. Runs after the host's layout
// transaction has finished, so touching overlay geometry cannot re-enter it.
static void NGPerformRefresh(UISwitch *source) {
    if (!NSThread.isMainThread || !NGSwitchFeatureEnabled()) { NGRemoveSwitch(source); return; }
    NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
    if (!binding || binding.refreshing) return;
    if (!binding.overlay) { NGRemoveSwitch(source); return; }
    if (!source.superview || !source.window || CGRectIsEmpty(source.bounds)) {
        binding.geometryKnown = NO;
        if (!binding.overlay.hidden) {
            NGWithoutAnimation(^{ binding.overlay.hidden = YES; });
        }
        if (!source.superview) NGRestoreParentClip(binding);
        return;
    }
    binding.refreshing = YES;
    UIView *parent = source.superview;
    // Do not call NGPerformRefresh transaction if nothing changed.
    CGSize size = CGSizeMake(63, 28);
    CGPoint center = [source convertPoint:CGPointMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds)) toView:parent];
    center.x -= source.transform.tx;
    center.y -= source.transform.ty;
    BOOL hidden = source.hidden || CGRectIsEmpty(source.bounds);
    BOOL dirty = binding.overlay.superview != parent ||
                 !CGRectEqualToRect(binding.overlay.bounds, (CGRect){CGPointZero, size}) ||
                 !CGPointEqualToPoint(binding.overlay.center, center) ||
                 !CGAffineTransformEqualToTransform(binding.overlay.transform, source.transform) ||
                 binding.overlay.hidden != hidden ||
                 binding.overlay.userInteractionEnabled != source.userInteractionEnabled ||
                 source.alpha != 0 || source.isAccessibilityElement;
    if (dirty) {
        @try {
            NGWithoutAnimation(^{
                if (binding.overlay.superview != parent) { [binding.overlay removeFromSuperview]; [parent insertSubview:binding.overlay aboveSubview:source]; }
                NGUpdateParentClip(binding, parent);
                NGApplySwitchGeometry(source, binding, parent);
                if (binding.overlay.userInteractionEnabled != source.userInteractionEnabled) binding.overlay.userInteractionEnabled = source.userInteractionEnabled;
                binding.modifyingNative = YES;
                if (source.alpha != 0) source.alpha = 0;
                if (source.isAccessibilityElement) source.isAccessibilityElement = NO;
                binding.modifyingNative = NO;
            });
        } @finally { binding.refreshing = NO; binding.modifyingNative = NO; }
    } else {
        NGUpdateParentClip(binding, parent);
        binding.refreshing = NO;
    }
    binding.geometryKnown = YES;
    binding.lastParent = parent;
    binding.lastCenter = center;
    binding.lastTransform = source.transform;
    binding.lastHidden = hidden;
    NGApplySwitchState(source, binding);
}

BOOL NGHandleSwitchAlpha(UISwitch *source, CGFloat alpha) {
    if (NGIsQQSwitchHost()) return NO;
    if (!NGSwitchFeatureEnabled()) return NO;
    NGSwitchBinding *binding = objc_getAssociatedObject(source,&kNGBindingKey);
    if (!binding || binding.modifyingNative) return NO;
    binding.originalAlpha = alpha;
    NGScheduleSwitchSync(source);
    return YES;
}

// UITableView may reuse the very same UISwitch, superview and binding for
// another alarm. Reset at cell lifecycle boundaries even if isOn is unchanged.
void NGClockResetAlarmCell(UIView *view) {
    if (!NGIsClock() || !NSThread.isMainThread || !view) return;
    if ([view isKindOfClass:UISwitch.class]) {
        UISwitch *source = (UISwitch *)view;
        NGSwitchBinding *binding = objc_getAssociatedObject(source, &kNGBindingKey);
        if (binding) {
            binding.clockResetVersion++;
            NGWithoutAnimation(^{
                [(id<NGSwitchComponent>)binding.overlay resetForClockReuse:source.isOn];
                NGClockTrace(source, binding.overlay, @"cellReuseReset");
            });
        }
        return;
    }
    for (UIView *child in [view.subviews copy]) NGClockResetAlarmCell(child);
}
