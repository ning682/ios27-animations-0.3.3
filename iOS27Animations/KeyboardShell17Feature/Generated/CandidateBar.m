#import "../KeyboardShell17Integration.h"
#import "KeyboardShell.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

@interface KSKCandidateEffect : NSObject
@property (nonatomic, weak) UIVisualEffectView *view;
@property (nonatomic, strong) UIVisualEffect *original;
@property (nonatomic, weak) UIView *content;
@property (nonatomic, strong) UIColor *originalColor;
@property (nonatomic, strong) UIColor *appliedColor;
@end
@implementation KSKCandidateEffect
- (void)dealloc {
    UIView *content = _content;
    if (content && [content.backgroundColor isEqual:_appliedColor]) content.backgroundColor = _originalColor;
    UIVisualEffectView *view = _view;
    if (view && !view.effect) view.effect = _original;
}
@end

@interface KSKCandidateForeground : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) CGFloat originalZ;
@property (nonatomic) CGFloat appliedZ;
@end
@implementation KSKCandidateForeground
- (void)dealloc {
    UIView *view = _view;
    if (view && view.layer.zPosition == _appliedZ) view.layer.zPosition = _originalZ;
}
@end

@interface KSKCandidatePlate : NSObject
@property (nonatomic, strong) UIView *surface;
@property (nonatomic, strong) NSMapTable<UIView *, KSKCandidateForeground *> *foreground;
@property (nonatomic, weak) UICollectionView *collection;
@property (nonatomic, strong) KSKSurfaceTint *tint;
@end
@implementation KSKCandidatePlate
- (void)dealloc {
    UICollectionView *collection = _collection;
    if (_surface && collection.backgroundView == _surface) collection.backgroundView = nil;
    [_surface removeFromSuperview];
}
@end

@interface KSKHiddenCandidateControl : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) CGFloat alpha;
@property (nonatomic) BOOL interactionEnabled;
@property (nonatomic) BOOL accessibilityHidden;
@property (nonatomic, strong) UIView *separatorCover;
@end
@implementation KSKHiddenCandidateControl
- (void)dealloc {
    [_separatorCover removeFromSuperview];
    UIView *view = _view;
    if (!view) return;
    if (view.alpha == 0) view.alpha = _alpha;
    if (!view.userInteractionEnabled) view.userInteractionEnabled = _interactionEnabled;
    if (view.accessibilityElementsHidden) view.accessibilityElementsHidden = _accessibilityHidden;
}
@end

@interface KS17HighlightVisibility : NSObject
@property (nonatomic) BOOL hidden;
@end
@implementation KS17HighlightVisibility
@end

static NSHashTable<UIView *> *candidateBars;
static NSHashTable<UIView *> *candidateSurfaces;
static NSHashTable<UIView *> *candidateArrows;
static NSHashTable<UIView *> *candidatePlates;
static NSHashTable<UIVisualEffectView *> *candidateEffects;
static NSHashTable<UIView *> *concealedControls;
static NSHashTable<UIView *> *highlightHosts;
static NSMapTable<UIView *, KS17HighlightVisibility *> *highlightViews;

static char candidateEffectAssociation, candidateScanAssociation, candidatePlateAssociation, concealedAssociation;
static NSMutableSet<NSString *> *candidateStyleHooks;
static Class waveformObserverClass;

static void KS17InstallCandidateHighlightHooks(void);
static void KS17RestoreHighlightViews(UIView *scope);
static void KS17PaintCandidateCell(UIView *cell);
static void KS17ApplySelectedRowHighlight(UIView *grid);

static BOOL UseCompactNativeCandidateStyle(void) {
    if (!I27KS17IsEnabled() || !NSThread.isMainThread) return NO;
    UIView *impl = Object(NSClassFromString(@"UIKeyboardImpl"), @selector(activeInstance));
    UIView *layout = Object(impl, @selector(_keyboardLayoutView));
    return !IsSecure(layout, impl);
}

static void HookCandidateStyleGetter(Class cls, SEL selector) {
    if (!cls) return;
    NSString *key = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(cls), NSStringFromSelector(selector)];
    if ([candidateStyleHooks containsObject:key]) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    IMP original = method_getImplementation(method);
    IMP replacement;
    if (type[0] == '@') {
        replacement = imp_implementationWithBlock(^id(id owner) {
            return UseCompactNativeCandidateStyle() ? nil : ((id (*)(id, SEL))original)(owner, selector);
        });
    } else if (!strcmp(type, @encode(BOOL))) {
        replacement = imp_implementationWithBlock(^BOOL(id owner) {
            return UseCompactNativeCandidateStyle() ? NO : ((BOOL (*)(id, SEL))original)(owner, selector);
        });
    } else return;
    [candidateStyleHooks addObject:key];
    Install(cls, selector, method, replacement);
}

static void InstallNativeCandidateStyle(void) {
    Class style = NSClassFromString(@"UIKeyboardCandidateViewStyle");
    HookCandidateStyleGetter(style, @selector(arrowButtonSeparatorImage));
    HookCandidateStyleGetter(style, @selector(rightEdgeSeparatorImage));
    Class arrow = NSClassFromString(@"TUICandidateArrowButton");
    HookCandidateStyleGetter(arrow, @selector(showsBackground));
    KS17InstallCandidateHighlightHooks();

    Class waveform = NSClassFromString(@"WTDotScopeView");
    if (waveform && waveform != waveformObserverClass) {
        SEL selector = @selector(didMoveToWindow);
        Method method = class_getInstanceMethod(waveform, selector);
        char type[16] = {0};
        if (method && method_getNumberOfArguments(method) == 2) method_getReturnType(method, type, sizeof(type));
        if (strcmp(type, @encode(void)) == 0) {
            IMP original = method_getImplementation(method);
            waveformObserverClass = waveform;
            Install(waveform, selector, method, imp_implementationWithBlock(^(UIView *view) {
                ((void (*)(id, SEL))original)(view, selector);
                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;
                if (view.window && !PreparingSnapshot(view.window)) RefreshImmediately();
                QueueRefresh();
            }));
        }
    }
}

BOOL IsCandidateBar(UIView *view) {
    return Instance(view, @"TUICandidateView") || Instance(view, @"UIKeyboardCandidateView") ||
        Matches(Name(view), @"^_?(TUICandidateView|TUICandidateBar|UIKeyboardCandidateView(_iPhone(_Bar)?|_iPad)?|UIKeyboardCandidateBar)(Accessibility)?$");
}

BOOL IsCandidateBackdrop(UIView *view) {
    return Matches(Name(view), @"^_?(TUICandidateBackdropView|UIKeyboardCandidateGridOverlayBackgroundView)(Accessibility)?$");
}

static BOOL IsCandidateSurface(UIView *view) {
    return IsCandidateBackdrop(view) || Matches(Name(view),
        @"^_?(TUICandidateGrid|TUICandidateCollectionView|UIKBCandidateCollectionView|UIKeyboardCandidateGrid|UIKeyboardCandidateGridCollectionView)(Accessibility)?$");
}

static BOOL IsCandidateArrow(UIView *view) {
    return Instance(view, @"TUICandidateArrowButton") ||
        Matches(Name(view), @"^_?(TUICandidateArrowButton|UIKeyboardCandidateToggleButton|UIKeyboardCandidateInlineFloatingToggleButton)(Accessibility)?$");
}

static UIView *CandidateBarForArrow(UIView *button) {
    for (UIView *parent = button.superview; parent; parent = parent.superview) {
        if (IsCandidateBar(parent)) return parent;
        if (Instance(parent, @"UIInputSetHostView") || parent == button.window) break;
    }
    return nil;
}

static BOOL IsCandidateToggle(UIView *view, UIView *bar) {
    if (IsCandidateArrow(view)) return YES;
    if (view == bar || ![view isKindOfClass:UIControl.class] ||
        !IsCandidateBar(bar) || Ancestor(view, @"UICollectionViewCell")) return NO;
    return Matches(view.accessibilityIdentifier,
                   @"(?i)candidate.*(arrow|toggle|expand|collapse)|(expand|collapse).*candidate") ||
        Matches(view.accessibilityLabel,
                @"(?i)^(expand candidates|collapse candidates|show more candidates|展开候选词?|收起候选词?|展開候選詞?|收起候選詞?)$");
}

void InitializeCandidates(void) {
    candidateBars = [NSHashTable weakObjectsHashTable];
    candidateSurfaces = [NSHashTable weakObjectsHashTable];
    candidateArrows = [NSHashTable weakObjectsHashTable];
    candidatePlates = [NSHashTable weakObjectsHashTable];
    candidateEffects = [NSHashTable weakObjectsHashTable];
    concealedControls = [NSHashTable weakObjectsHashTable];
    highlightHosts = [NSHashTable weakObjectsHashTable];
    highlightViews = [NSMapTable weakToStrongObjectsMapTable];
    candidateStyleHooks = [NSMutableSet set];
    InstallNativeCandidateStyle();
}

BOOL RegisterCandidateView(UIView *view) {
    if (IsCandidateBar(view)) [candidateBars addObject:view];
    else if (IsCandidateSurface(view)) [candidateSurfaces addObject:view];
    else if (IsCandidateArrow(view)) [candidateArrows addObject:view];
    else return NO;
    return YES;
}

static BOOL CompactCandidateFrame(CGRect row, CGRect keys) {
    if (CGRectIsEmpty(row) || CGRectIsEmpty(keys)) return NO;
    CGFloat width = CGRectGetWidth(keys);
    CGFloat bottom = CGRectGetMaxY(row) - CGRectGetMinY(keys);
    CGFloat overlap = MIN(CGRectGetMaxX(row), CGRectGetMaxX(keys)) - MAX(CGRectGetMinX(row), CGRectGetMinX(keys));
    return CGRectGetWidth(row) <= width + 10 && overlap >= 0.72 * width &&
        CGRectGetHeight(row) >= 14 && CGRectGetHeight(row) <= 77 && bottom >= -38 && bottom <= 12;
}

CGRect CompactCandidateBounds(UIView *plane, UIView *target) {
    UIView *strip = nil;
    CGFloat bestWidth = 0;
    for (UIView *bar in candidateBars.allObjects) {
        if (!IsCandidateBar(bar) || !Visible(bar) || !SharesKeyboardScene(plane.window, bar.window)) continue;
        CGRect frame = RectInView(bar, bar.bounds, plane);
        if (!CompactCandidateFrame(frame, plane.bounds) || CGRectGetHeight(frame) > 64) continue;
        if (CGRectGetWidth(frame) > bestWidth) {
            strip = bar;
            bestWidth = CGRectGetWidth(frame);
        }
    }
    return RectInView(strip, strip.bounds, target);
}

static KSKThemeState *CandidateState(UIView *view, KSKThemeState *onlyState) {
    if (!Visible(view) || PreparingSnapshot(view.window)) return nil;
    KSKThemeState *state = [states objectForKey:view.window];
    if (!state && onlyState && RelatedKeyboardWindows(onlyState.plane.window, view.window)) state = onlyState;
    if (!state) {
        for (KSKThemeState *candidate in states.objectEnumerator.allObjects) {
            if (!SharesKeyboardScene(candidate.plane.window, view.window) || !Current(candidate) ||
                IsSecure(candidate.layout, candidate.keyboardImpl)) continue;
            CGRect row = RectInView(view, view.bounds, candidate.plane);
            if (!CompactCandidateFrame(row, candidate.plane.bounds)) continue;
            if (state) return nil;
            state = candidate;
        }
    }
    if (!Current(state) || IsSecure(state.layout, state.keyboardImpl)) return nil;
    return state;
}

static BOOL HasCompactCandidateGray(UIColor *color) {
    CGFloat red, green, blue, alpha;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha] || alpha < 0.75) return NO;
    return fabs(red * 255 - 208) <= 9 && fabs(green * 255 - 211) <= 9 &&
        fabs(blue * 255 - 218) <= 9;
}

static BOOL CandidateForeground(UIView *branch) {
    for (UIView *view in Subviews(branch, 96)) {
        if (view.tag == ArtTag) continue;
        if (IsDictationWaveform(view) || IsCandidateArrow(view) || [view isKindOfClass:UILabel.class] ||
            [view isKindOfClass:UICollectionView.class] || [view isKindOfClass:UIControl.class] ||
            Matches(Name(view), @"Candidate(Cell|Label|Collection|GroupHeader|Mask|InlineText|SortControl)")) return YES;
    }
    return NO;
}

void DiscoverLiveCandidates(KSKThemeState *state) {
    if (!Current(state) || IsSecure(state.layout, state.keyboardImpl)) return;
    UIView *root = state.keyboardImpl ?: state.layout;
    if (!root) return;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *last = objc_getAssociatedObject(root, &candidateScanAssociation);
    if (last && now - last.doubleValue < 0.12) return;
    objc_setAssociatedObject(root, &candidateScanAssociation, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    InstallNativeCandidateStyle();

    UIView *host = Ancestor(root, @"UIInputSetHostView") ?: root;
    for (UIView *view in Subviews(host, 280)) {
        RegisterCandidateView(view);
    }

    // An arrow can live in a wrapper whose class differs between keyboards.
    // Work upwards only across the compact row next to this keyplane.
    for (UIView *arrow in candidateArrows.allObjects) {
        if (![arrow isDescendantOfView:host] || arrow.hidden || !Visible(arrow.superview)) continue;
        for (UIView *view = arrow.superview; view && view != host; view = view.superview) {
            CGRect row = RectInView(view, view.bounds, state.plane);
            if (!CompactCandidateFrame(row, state.plane.bounds)) continue;
            for (UIView *child in Subviews(view, 70)) {
                if (IsCandidateSurface(child) || Matches(Name(child), @"Candidate(Cell|Label|Line)")) {
                    [candidateBars addObject:view];
                    break;
                }
            }
        }
    }
}

static KSKCandidatePlate *CandidatePlate(UIView *host) {
    KSKCandidatePlate *plate = objc_getAssociatedObject(host, &candidatePlateAssociation);
    if (plate) return plate;
    plate = [KSKCandidatePlate new];
    plate.foreground = [NSMapTable weakToStrongObjectsMapTable];
    objc_setAssociatedObject(host, &candidatePlateAssociation, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [candidatePlates addObject:host];
    NSLog(@"[KeyboardShell17] 0.9.8 candidate fill %@", Name(host));
    return plate;
}

static void ClearCandidatePlate(UIView *host) {
    objc_setAssociatedObject(host, &candidatePlateAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [candidatePlates removeObject:host];
}

static void ReplaceCandidateEffect(UIVisualEffectView *effectView, UIColor *fill, BOOL translucent,
                                   NSMutableSet<UIVisualEffectView *> *seen) {
    if ([seen containsObject:effectView]) return;
    [seen addObject:effectView];
    KSKCandidateEffect *entry = objc_getAssociatedObject(effectView, &candidateEffectAssociation);
    UIView *content = effectView.contentView;
    if (entry && entry.content != content) {
        objc_setAssociatedObject(effectView, &candidateEffectAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        entry = nil;
    }
    if (!entry) {
        entry = [KSKCandidateEffect new];
        entry.view = effectView;
        entry.content = content;
        objc_setAssociatedObject(effectView, &candidateEffectAssociation, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [candidateEffects addObject:effectView];
    }
    if (translucent) {
        if (!effectView.effect && entry.original) effectView.effect = entry.original;
    } else if (effectView.effect) {
        entry.original = effectView.effect;
        effectView.effect = nil;
    }
    if (![content.backgroundColor isEqual:entry.appliedColor]) entry.originalColor = content.backgroundColor;
    entry.appliedColor = fill;
    if (![content.backgroundColor isEqual:fill]) content.backgroundColor = fill;
}

static void PaintCandidatePlate(UIView *host, KSKPalette palette, BOOL backgroundOnly,
                                NSMutableSet<UIView *> *seen) {
    if (!Visible(host) || CGRectIsEmpty(host.bounds)) return;
    if ([seen containsObject:host] || [host isKindOfClass:UIVisualEffectView.class]) return;
    [seen addObject:host];
    KSKCandidatePlate *plate = CandidatePlate(host);
    UIColor *fill = Color(palette.base, palette.baseAlpha);
    if (!plate.tint) {
        plate.tint = [KSKSurfaceTint new];
        plate.tint.view = host;
    }
    if (!plate.tint.appliedColor || ![host.backgroundColor isEqual:plate.tint.appliedColor])
        plate.tint.originalColor = host.backgroundColor;
    plate.tint.appliedColor = fill;
    if (![host.backgroundColor isEqual:fill]) host.backgroundColor = fill;

    if ([host isKindOfClass:UICollectionView.class]) {
        UICollectionView *collection = (UICollectionView *)host;
        if (!collection.backgroundView || collection.backgroundView == plate.surface) {
            if (!plate.surface) plate.surface = Artwork(host.bounds);
            if (![plate.surface.backgroundColor isEqual:fill]) plate.surface.backgroundColor = fill;
            plate.collection = collection;
            if (!collection.backgroundView) collection.backgroundView = plate.surface;
        }
        return;
    }

    NSMutableSet<UIView *> *front = [NSMutableSet set];
    CGFloat highestBackground = 0;
    CGFloat lowestForeground = CGFLOAT_MAX;
    for (UIView *child in host.subviews) {
        if (child.tag == ArtTag || (!Visible(child) && !IsDictationWaveform(child))) continue;
        if (CandidateForeground(child)) {
            [front addObject:child];
            KSKCandidateForeground *entry = [plate.foreground objectForKey:child];
            CGFloat originalZ = entry && entry.appliedZ == child.layer.zPosition ? entry.originalZ : child.layer.zPosition;
            lowestForeground = MIN(lowestForeground, originalZ);
        } else {
            highestBackground = MAX(highestBackground, child.layer.zPosition);
        }
    }
    for (UIView *child in plate.foreground.keyEnumerator.allObjects)
        if (![front containsObject:child]) [plate.foreground removeObjectForKey:child];
    if (!front.count && !backgroundOnly) {
        [plate.surface removeFromSuperview];
        return;
    }

    CGRect bounds = host.bounds;
    if (!plate.surface) plate.surface = Artwork(bounds);
    if (!CGRectEqualToRect(plate.surface.frame, bounds)) plate.surface.frame = bounds;
    if (![plate.surface.backgroundColor isEqual:fill]) plate.surface.backgroundColor = fill;
    CGFloat fillZ = highestBackground + 1;
    plate.surface.layer.zPosition = fillZ;
    if (plate.surface.superview != host) [host insertSubview:plate.surface atIndex:0];

    CGFloat offset = MAX(0, fillZ + 1 - lowestForeground);
    for (UIView *child in front) {
        KSKCandidateForeground *entry = [plate.foreground objectForKey:child];
        if (entry && child.layer.zPosition != entry.appliedZ) {
            [plate.foreground removeObjectForKey:child];
            entry = nil;
        }
        if (offset == 0) {
            [plate.foreground removeObjectForKey:child];
            continue;
        }
        if (!entry) {
            entry = [KSKCandidateForeground new];
            entry.view = child;
            entry.originalZ = child.layer.zPosition;
            [plate.foreground setObject:entry forKey:child];
        }
        entry.appliedZ = entry.originalZ + offset;
        if (child.layer.zPosition != entry.appliedZ) child.layer.zPosition = entry.appliedZ;
    }
}

static void PaintCandidateSurfaces(UIView *bar, KSKThemeState *state, NSMutableSet<UIView *> *seenPlates,
                                   NSMutableSet<UIVisualEffectView *> *seenEffects) {
    if (!state) return;
    BOOL translucent = state.palette.baseAlpha < 0.999;
    UIColor *fill = Color(state.palette.base, state.palette.baseAlpha);
    CGRect strip = CompactCandidateBounds(state.plane, state.plane);
    for (UIView *view in Subviews(bar, 160)) {
        if (IsCandidateToggle(view, bar)) {
            [candidateArrows addObject:view];
            continue;
        }
        if (!Visible(view) || IsDictationWaveform(view) || Ancestor(view, @"WTDotScopeView")) continue;
        CGRect frame = RectInView(view, view.bounds, state.plane);
        if (CGRectIsEmpty(frame) || (!CGRectIsEmpty(strip) && CGRectGetMinY(frame) < CGRectGetMinY(strip) - 2)) continue;
        if (Ancestor(view, @"UICollectionViewCell")) continue;
        CGRect bounds = view.bounds;
        if (CGRectGetWidth(bounds) < 90 || CGRectGetWidth(bounds) > 485 ||
            CGRectGetHeight(bounds) < 12 || CGRectGetHeight(bounds) > 465) continue;

        BOOL wide = CGRectGetWidth(bounds) >= CGRectGetWidth(bar.bounds) * 0.75 &&
            CGRectGetHeight(bounds) >= CGRectGetHeight(bar.bounds) * 0.6;
        BOOL material = [view isKindOfClass:UIVisualEffectView.class];
        if (material && (wide || IsCandidateSurface(view))) {
            ReplaceCandidateEffect((UIVisualEffectView *)view, fill, translucent, seenEffects);
            continue;
        }
        BOOL candidate = view == bar || IsCandidateSurface(view);
        BOOL container = wide && ![view isKindOfClass:UIControl.class] &&
            ![view isKindOfClass:UILabel.class] && ![view isKindOfClass:UIImageView.class] && !material;
        KSKCandidatePlate *plate = objc_getAssociatedObject(view, &candidatePlateAssociation);
        BOOL solid = container && (HasCompactCandidateGray(view.backgroundColor) ||
            HasCompactCandidateGray(plate.tint.originalColor));
        if (!candidate && !solid && !(container && CandidateForeground(view))) continue;

        if ([view isKindOfClass:UICollectionView.class]) {
            UIView *background = ((UICollectionView *)view).backgroundView;
            if (background && background.tag != ArtTag && Visible(background)) {
                if ([background isKindOfClass:UIVisualEffectView.class]) {
                    ReplaceCandidateEffect((UIVisualEffectView *)background, fill, translucent, seenEffects);
                } else {
                    PaintCandidatePlate(background, state.palette, YES, seenPlates);
                }
            }
        }
        PaintCandidatePlate(view, state.palette, IsCandidateBackdrop(view) || solid, seenPlates);
    }
}

static BOOL CandidateArrowAtEdge(CGRect arrow, CGRect row) {
    if (CGRectIsEmpty(arrow) || CGRectIsEmpty(row)) return NO;
    CGFloat width = CGRectGetWidth(arrow);
    CGFloat left = fabs(CGRectGetMinX(arrow) - CGRectGetMinX(row));
    CGFloat right = fabs(CGRectGetMaxX(arrow) - CGRectGetMaxX(row));
    return width >= 15 && width <= MIN(80, CGRectGetWidth(row) * 0.35) && MIN(left, right) <= 24 &&
        fabs(CGRectGetMidY(arrow) - CGRectGetMidY(row)) <= CGRectGetHeight(row) * 0.36;
}

static CGFloat CandidateArrowInnerX(CGRect arrow, CGRect row) {
    return CGRectGetMidX(arrow) >= CGRectGetMidX(row) ? CGRectGetMinX(arrow) : CGRectGetMaxX(arrow);
}

static BOOL CandidateSeparatorAtEdge(CGRect separator, CGRect arrow, CGRect row) {
    if (CGRectIsEmpty(separator)) return NO;
    CGFloat width = CGRectGetWidth(separator), height = CGRectGetHeight(separator);
    return width <= 3 && height >= MAX(10, CGRectGetHeight(arrow) * 0.33) &&
        height <= CGRectGetHeight(row) + 3 &&
        fabs(CGRectGetMidY(separator) - CGRectGetMidY(arrow)) <= 10 &&
        fabs(CGRectGetMidX(separator) - CandidateArrowInnerX(arrow, row)) <= 12;
}

static KSKHiddenCandidateControl *ConcealCandidateControl(UIView *view, NSMutableSet<UIView *> *seen) {
    [seen addObject:view];
    KSKHiddenCandidateControl *control = objc_getAssociatedObject(view, &concealedAssociation);
    if (!control) {
        control = [KSKHiddenCandidateControl new];
        control.view = view;
        control.alpha = view.alpha;
        control.interactionEnabled = view.userInteractionEnabled;
        control.accessibilityHidden = view.accessibilityElementsHidden;
        objc_setAssociatedObject(view, &concealedAssociation, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [concealedControls addObject:view];
    } else if (view.alpha > 0) {
        control.alpha = view.alpha;
    }
    if (view.alpha != 0) view.alpha = 0;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    if (!view.accessibilityElementsHidden) view.accessibilityElementsHidden = YES;
    return control;
}

static BOOL IsCandidateLineView(UIView *view) {
    if (!view || view.tag == ArtTag) return NO;
    if (Instance(view, @"TUICandidateLine") ||
        Matches(Name(view), @"CandidateLine|SlottedSeparator|ArrowButtonSeparator")) return YES;
    if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UILabel.class]) return NO;
    CGFloat w = CGRectGetWidth(view.bounds), h = CGRectGetHeight(view.bounds);
    return w > 0 && w <= 3.5 && h >= 10 && h <= 90;
}

static void ConcealCandidateSeparatorsInContainer(UIView *container, NSMutableSet<UIView *> *seen) {
    if (!container || !Visible(container)) return;
    for (UIView *view in Subviews(container, 180)) {
        if (view == container || view.tag == ArtTag || Ancestor(view, @"UICollectionViewCell")) continue;
        if (IsCandidateLineView(view)) {
            ConcealCandidateControl(view, seen);
        }
    }
}

static void ConcealCandidateArrowSeparators(UIView *arrow, KSKThemeState *onlyState, NSMutableSet<UIView *> *seen) {
    if (arrow.hidden || !Visible(arrow.superview)) return;
    UIView *bar = CandidateBarForArrow(arrow);
    KSKThemeState *state = CandidateState(bar ?: arrow.superview, onlyState);
    if (!Current(state)) return;

    // Keep the expand arrow button itself visible and interactive; hide only divider lines.
    for (UIView *child in Subviews(arrow, 32)) {
        if (child == arrow || child.tag == ArtTag) continue;
        if (IsCandidateLineView(child)) {
            ConcealCandidateControl(child, seen);
        }
    }

    for (UIView *row = arrow.superview; row && row != arrow.window; row = row.superview) {
        if (!CompactCandidateFrame(RectInView(row, row.bounds, state.plane), state.plane.bounds)) continue;
        CGRect arrowFrame = RectInView(arrow, arrow.bounds, row);
        if (!CandidateArrowAtEdge(arrowFrame, row.bounds)) continue;
        for (UIView *view in Subviews(row, 160)) {
            if (view == row || view == arrow || view.tag == ArtTag ||
                [view isKindOfClass:UIControl.class] || [view isKindOfClass:UILabel.class] ||
                Ancestor(view, @"UICollectionViewCell")) continue;
            if (IsCandidateLineView(view) ||
                CandidateSeparatorAtEdge(RectInView(view, view.bounds, row), arrowFrame, row.bounds)) {
                ConcealCandidateControl(view, seen);
            }
        }
        return;
    }
}

static BOOL KS17IsCandidateCell(id cell) {
    static Class cls;
    if (!cls) cls = NSClassFromString(@"TUICandidateCell");
    return cls && [cell isKindOfClass:cls];
}

static BOOL KS17HasVoidMethod(Class cls, SEL selector) {
    Method m = class_getInstanceMethod(cls, selector);
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    char type[8] = {0};
    method_getReturnType(m, type, sizeof(type));
    return strcmp(type, "v") == 0;
}

static BOOL KS17ObjectGetter(Class cls, SEL selector) {
    Method m = class_getInstanceMethod(cls, selector);
    if (!m || method_getNumberOfArguments(m) != 2) return NO;
    char type[8] = {0};
    method_getReturnType(m, type, sizeof(type));
    return type[0] == '@';
}

static BOOL KS17BackgroundSetter(Class cls, SEL selector) {
    Method m = class_getInstanceMethod(cls, selector);
    if (!m || method_getNumberOfArguments(m) != 4) return NO;
    char ret[8] = {0}, a[8] = {0}, b[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    method_getArgumentType(m, 2, a, sizeof(a));
    method_getArgumentType(m, 3, b, sizeof(b));
    return strcmp(ret, "v") == 0 && a[0] == '@' && b[0] == '@';
}

static void KS17RestoreHighlightViews(UIView *scope) {
    for (UIView *view in highlightViews.keyEnumerator.allObjects) {
        if (scope && view != scope && ![view isDescendantOfView:scope]) continue;
        view.hidden = [highlightViews objectForKey:view].hidden;
        [highlightViews removeObjectForKey:view];
    }
}

static void KS17PaintCandidateCell(UIView *cell) {
    if (!KS17HideCandidateHighlightEnabled() || !KS17IsCandidateCell(cell)) return;
    static SEL selector;
    if (!selector) selector = NSSelectorFromString(@"updateBackground:color:");
    if (KS17BackgroundSetter(object_getClass(cell), selector)) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(cell, selector, nil, UIColor.clearColor);
    }
}

static void KS17ApplySelectedRowHighlight(UIView *grid) {
    if (!KS17HideCandidateHighlightEnabled() || !grid.window) return;
    static SEL getter;
    if (!getter) getter = NSSelectorFromString(@"selectedRowHighlightView");
    if (!KS17ObjectGetter(object_getClass(grid), getter)) return;
    id view = ((id (*)(id, SEL))objc_msgSend)(grid, getter);
    if (![view isKindOfClass:UIView.class] || view == grid || ![view isDescendantOfView:grid]) return;
    if (![highlightViews objectForKey:view]) {
        KS17HighlightVisibility *st = [KS17HighlightVisibility new];
        st.hidden = [view isHidden];
        [highlightViews setObject:st forKey:view];
    }
    [view setHidden:YES];
}

static void KS17InstallCandidateHighlightHooks(void) {
    static BOOL baseDone = NO, cellDone = NO, gridDone = NO, updateDone = NO;
    if (baseDone && cellDone && gridDone && updateDone) return;
    Class base = NSClassFromString(@"TUICandidateBaseCell");
    Class cell = NSClassFromString(@"TUICandidateCell");
    Class grid = NSClassFromString(@"TUICandidateGrid");
    SEL paint = NSSelectorFromString(@"updateBackground:color:");
    SEL layout = @selector(layoutSubviews);
    SEL update = NSSelectorFromString(@"updateSelectedRowHighlightView");

    if (!baseDone && base && [base isSubclassOfClass:UICollectionViewCell.class] && KS17BackgroundSetter(base, paint)) {
        Method m = class_getInstanceMethod(base, paint);
        IMP orig = method_getImplementation(m);
        baseDone = YES;
        Install(base, paint, m, imp_implementationWithBlock(^(id selfObj, id image, id color) {
            if (I27KS17IsEnabled() && NSThread.isMainThread && KS17IsCandidateCell(selfObj)) {
                [highlightHosts addObject:selfObj];
                if (KS17HideCandidateHighlightEnabled()) {
                    image = nil;
                    color = UIColor.clearColor;
                }
            }
            ((void (*)(id, SEL, id, id))orig)(selfObj, paint, image, color);
        }));
    }
    if (!cellDone && cell && [cell isSubclassOfClass:UICollectionViewCell.class] && KS17HasVoidMethod(cell, layout)) {
        Method m = class_getInstanceMethod(cell, layout);
        IMP orig = method_getImplementation(m);
        cellDone = YES;
        Install(cell, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {
            ((void (*)(id, SEL))orig)(selfObj, layout);
            if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;
            [highlightHosts addObject:selfObj];
            KS17PaintCandidateCell(selfObj);
        }));
    }
    if (grid && [grid isSubclassOfClass:UIView.class] && KS17ObjectGetter(grid, NSSelectorFromString(@"selectedRowHighlightView"))) {
        if (!gridDone && KS17HasVoidMethod(grid, layout)) {
            Method m = class_getInstanceMethod(grid, layout);
            IMP orig = method_getImplementation(m);
            gridDone = YES;
            Install(grid, layout, m, imp_implementationWithBlock(^(UIView *selfObj) {
                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);
                ((void (*)(id, SEL))orig)(selfObj, layout);
                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;
                [highlightHosts addObject:selfObj];
                KS17ApplySelectedRowHighlight(selfObj);
            }));
        }
        if (!updateDone && KS17HasVoidMethod(grid, update)) {
            Method m = class_getInstanceMethod(grid, update);
            IMP orig = method_getImplementation(m);
            updateDone = YES;
            Install(grid, update, m, imp_implementationWithBlock(^(UIView *selfObj) {
                if (NSThread.isMainThread) KS17RestoreHighlightViews(selfObj);
                ((void (*)(id, SEL))orig)(selfObj, update);
                if (!I27KS17IsEnabled() || !NSThread.isMainThread) return;
                [highlightHosts addObject:selfObj];
                KS17ApplySelectedRowHighlight(selfObj);
            }));
        }
    }
}

void KS17RefreshCandidateHighlight(void) {
    if (!NSThread.isMainThread) return;
    KS17RestoreHighlightViews(nil);
    Class grid = NSClassFromString(@"TUICandidateGrid");
    for (UIView *view in highlightHosts.allObjects) {
        if (KS17IsCandidateCell(view)) {
            SEL colors = NSSelectorFromString(@"updateColors");
            if (KS17HasVoidMethod(object_getClass(view), colors)) {
                ((void (*)(id, SEL))objc_msgSend)(view, colors);
            }
            KS17PaintCandidateCell(view);
        } else if (grid && [view isKindOfClass:grid]) {
            KS17ApplySelectedRowHighlight(view);
        }
        [view setNeedsLayout];
    }
}

void RefreshCandidateBars(KSKThemeState *onlyState) {
    InstallNativeCandidateStyle();
    NSMutableSet<UIView *> *seenCandidatePlates = [NSMutableSet set];
    NSMutableSet<UIVisualEffectView *> *seenCandidateEffects = [NSMutableSet set];
    NSMutableSet<UIView *> *seenControls = [NSMutableSet set];
    for (UIView *bar in candidateBars.allObjects) {
        if (PreparingSnapshot(bar.window)) continue;
        KSKThemeState *state = CandidateState(bar, onlyState);
        PaintCandidateSurfaces(bar, state, seenCandidatePlates, seenCandidateEffects);
        if (state) ConcealCandidateSeparatorsInContainer(bar, seenControls);
    }
    for (UIView *pane in candidateSurfaces.allObjects) {
        if (PreparingSnapshot(pane.window)) continue;
        // Expanded grids may be siblings of the compact candidate row.
        BOOL inCandidateBar = NO;
        for (UIView *ancestor = pane.superview; ancestor; ancestor = ancestor.superview) {
            if ([candidateBars containsObject:ancestor]) { inCandidateBar = YES; break; }
        }
        if (!inCandidateBar) {
            KSKThemeState *state = CandidateState(pane, onlyState);
            PaintCandidateSurfaces(pane, state, seenCandidatePlates, seenCandidateEffects);
            if (state) ConcealCandidateSeparatorsInContainer(pane, seenControls);
        }
    }
    for (UIView *arrow in candidateArrows.allObjects) {
        if (!PreparingSnapshot(arrow.window)) ConcealCandidateArrowSeparators(arrow, onlyState, seenControls);
    }
    for (UIView *view in concealedControls.allObjects) {
        if ([seenControls containsObject:view] || PreparingSnapshot(view.window)) continue;
        objc_setAssociatedObject(view, &concealedAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [concealedControls removeObject:view];
    }
    for (UIView *host in candidatePlates.allObjects) {
        if (![seenCandidatePlates containsObject:host] && !PreparingSnapshot(host.window))
            ClearCandidatePlate(host);
    }
    for (UIVisualEffectView *view in candidateEffects.allObjects) {
        if ([seenCandidateEffects containsObject:view] || PreparingSnapshot(view.window)) continue;
        objc_setAssociatedObject(view, &candidateEffectAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [candidateEffects removeObject:view];
    }
}
