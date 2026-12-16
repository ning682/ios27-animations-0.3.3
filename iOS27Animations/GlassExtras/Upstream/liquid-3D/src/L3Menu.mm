#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <string.h>

#import <notify.h>
#import "L3Settings.h"
static L3Config cfg;
static BOOL configLoaded;
static int stateToken = -1;
static void SettingsChanged(void);
static void EnsureConfig(void) {
    if (configLoaded) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        static int token;
        if (stateToken < 0) notify_register_check(L3_STATE,&stateToken);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { SettingsChanged(); }];
        notify_register_dispatch(L3_NOTIFY,&token,dispatch_get_main_queue(),^(int) { SettingsChanged(); });
    });
    cfg = L3Current(stateToken);
    configLoaded = YES;
}
static NSHashTable<UIView *> *liveLists;
extern "C" void L3ConfigurePlatter(void *,double,double);
extern "C" void *L3CreatePlatter(void);
static IMP radiusOrig, contentOrig, addedOrig, menuAddedOrig;
static id ReadObject(id receiver, const char *name);
static CGFloat Radius(CGRect b) {
    return CGRectIsEmpty(b) ? cfg.radius : MIN(cfg.radius, .5*MIN(b.size.width,b.size.height));
}
static CGFloat MenuRadius(UIView *v,SEL cmd) {
    EnsureConfig();
    if (!cfg.enabled || UIAccessibilityIsReduceTransparencyEnabled()) return ((CGFloat(*)(id,SEL))radiusOrig)(v,cmd);
    return Radius(v.bounds);
}
static UIView *Part(UIView *host, const char *name) {
    id obj = ReadObject(host,name);
    if (!obj && host) {
        char key[64] = "_";
        if (strlcpy(key+1,name,sizeof(key)-1) >= sizeof(key)-1) return nil;
        Ivar ivar = class_getInstanceVariable(object_getClass(host),key);
        if (ivar && ivar_getTypeEncoding(ivar) && *ivar_getTypeEncoding(ivar)=='@') obj = object_getIvar(host,ivar);
    }
    if (![obj isKindOfClass:UIView.class] || obj == host || ![obj isDescendantOfView:host]) return nil;
    return obj;
}
static Class listClass, menuClass, cellClass, cutoutClass;
// Called only on direct children of menu hosts. No glass/lifecycle prerequisite.
static NSHashTable<UIView *> *hiddenCutouts;
static BOOL HideCutout(UIView *child) {
    if (!cutoutClass || ![child isKindOfClass:cutoutClass]) return NO;
    EnsureConfig();
    if (cfg.enabled && !child.hidden) {
        child.hidden = YES;
        if (!hiddenCutouts) hiddenCutouts = [NSHashTable weakObjectsHashTable];
        [hiddenCutouts addObject:child];
    }
    return YES;
}
static char stateKey, pillKey, rowKey;
static IMP layoutOrig, windowOrig, gestureOrig, cellLayoutOrig, highlightOrig, selectedOrig, reuseOrig, onOrig, offOrig;

// Keep UI mutations local and reversible, including reusable cells.
@interface L3Original : NSObject
@property(nonatomic,strong) UIColor *color;
@property(nonatomic,strong) NSHashTable<CALayer *> *horizontal;
@property(nonatomic,copy) CALayerCornerCurve curve;
@property(nonatomic) BOOL cleared, rounded, clipped, hiddenByUs;
@property(nonatomic) CGFloat radius, applied;
@property(nonatomic) float shadow;
@property(nonatomic) CGFloat border;
@end
@implementation L3Original
@end
typedef NSMapTable<UIView *,L3Original *> L3Changes;
static L3Original *Save(L3Changes *map, UIView *v) {
    L3Original *o = [map objectForKey:v];
    if (!o) { o = [L3Original new]; [map setObject:o forKey:v]; }
    return o;
}
static void Clear(L3Changes *map, UIView *v) {
    UIColor *c = v.backgroundColor;
    if (!c || [c isEqual:UIColor.clearColor]) return;
    L3Original *o = Save(map,v);
    o.color = c; o.cleared = YES;
    v.backgroundColor = UIColor.clearColor;
}
static void Align(L3Changes *map, UIView *v, CGFloat radius, BOOL clip) {
    L3Original *o = Save(map,v);
    CALayer *l = v.layer;
    if (!o.rounded) {
        o.rounded = YES; o.clipped = v.clipsToBounds; o.radius = l.cornerRadius;
        o.curve = l.cornerCurve; o.shadow = l.shadowOpacity; o.border = l.borderWidth;
    }
    o.applied = radius;
    if (l.shadowOpacity) l.shadowOpacity = 0;
    if (l.borderWidth) l.borderWidth = 0;
    if (l.cornerRadius != radius) l.cornerRadius = radius;
    if (![l.cornerCurve isEqual:kCACornerCurveCircular]) l.cornerCurve = kCACornerCurveCircular;
    if (v.clipsToBounds != clip) v.clipsToBounds = clip;
}
static void Undo(L3Changes *map) {
    for (UIView *v in map.keyEnumerator.allObjects) {
        L3Original *o = [map objectForKey:v];
        for (CALayer *line in o.horizontal.allObjects) line.hidden = NO;
        if (o.hiddenByUs && v.hidden) v.hidden = NO;
        if (o.cleared && [v.backgroundColor isEqual:UIColor.clearColor]) v.backgroundColor = o.color;
        if (o.rounded) {
            CALayer *l = v.layer;
            v.clipsToBounds = o.clipped;
            if (!l.shadowOpacity) l.shadowOpacity = o.shadow;
            if (!l.borderWidth) l.borderWidth = o.border;
            if (l.cornerRadius == o.applied) l.cornerRadius = o.radius;
            if ([l.cornerCurve isEqual:kCACornerCurveCircular]) l.cornerCurve = o.curve;
        }
    }
    [map removeAllObjects];
}
// Some UIKit releases draw the hairline as a standalone layer.
static void Lines(UIView *v, L3Changes *changes, CGFloat width) {
    if (width < 40 || (!cfg.hideSeparators && !cfg.pill)) return;
    for (CALayer *line in v.layer.sublayers) {
        if (line.hidden || line.delegate || line.contents || !line.backgroundColor || line.sublayers.count || line.mask ||
            ![line isMemberOfClass:CALayer.class] || line.bounds.size.width < width*.48) continue;
        CGFloat h = line.bounds.size.height;
        if (h <= 0 || h > 44) continue;
        BOOL hairline = h <= 1.5 && cfg.hideSeparators;
        BOOL groupBar = cfg.pill && h >= 12 && (v.backgroundColor || line.cornerRadius > 0 ||
            [NSStringFromClass(v.class) containsString:@"Background"] || [NSStringFromClass(v.class) containsString:@"Decoration"]);
        if (!hairline && !groupBar) continue;
        L3Original *o = Save(changes,v);
        if (!o.horizontal) o.horizontal = [NSHashTable weakObjectsHashTable];
        [o.horizontal addObject:line]; line.hidden = YES;
    }
}
static BOOL Stripe(UIView *v, CGFloat width) {
    CGFloat h = v.bounds.size.height;
    if (h <= 0 || h > 16 || v.bounds.size.width < width*.48) return NO;
    NSString *n = NSStringFromClass(v.class);
    BOOL divider = [n containsString:@"Separator"] || [n containsString:@"Divider"];
    BOOL decoration = divider || [v isMemberOfClass:UIView.class] || [v isKindOfClass:UIVisualEffectView.class] ||
        ([v isKindOfClass:UICollectionReusableView.class] && ![v isKindOfClass:UICollectionViewCell.class]);
    if (!decoration || (!cfg.hideSeparators && h <= 1.5)) return NO;
    return !v.isAccessibilityElement && ![v isKindOfClass:UIControl.class];
}
static BOOL HasForeground(UIView *v, unsigned depth) {
    if (!depth || v.isAccessibilityElement || [v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIScrollView.class] || [v isKindOfClass:UICollectionViewCell.class]) return YES;
    for (UIView *child in v.subviews) if (HasForeground(child,depth-1)) return YES;
    return NO;
}
static void Suppress(UIView *v, L3Changes *changes) {
    if (!v.hidden) { Save(changes,v).hiddenByUs = YES; v.hidden = YES; }
}
static void RowDecorations(UIView *host, UICollectionViewCell *cell, L3Changes *changes, UIView *pill, unsigned depth) {
    if (!depth) return;
    Lines(host,changes,cell.bounds.size.width);
    for (UIView *v in host.subviews) {
        if (v == pill || [v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] ||
            [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UIScrollView.class]) continue;
        NSString *name = NSStringFromClass(v.class);
        BOOL content = v == cell.contentView || [name containsString:@"CellContentView"];
        BOOL paint = v == cell.selectedBackgroundView || v == cell.backgroundView || [name containsString:@"Highlight"] ||
            [name containsString:@"Selection"] || [name containsString:@"Background"] || [v isKindOfClass:UIVisualEffectView.class] ||
            ([v isMemberOfClass:UIView.class] && v.bounds.size.width >= cell.bounds.size.width*.8 && v.bounds.size.height >= cell.bounds.size.height*.7);
        if (!content && (Stripe(v,cell.bounds.size.width) || (cfg.pill && paint)) && !HasForeground(v,7)) {
            Suppress(v,changes); continue;
        }
        if (cfg.pill && (paint || content)) Clear(changes,v);
        RowDecorations(v,cell,changes,pill,depth-1);
    }
}

@interface L3MenuState : NSObject
@property(nonatomic,strong) UIView *glass;
@property(nonatomic) CGFloat appliedRadius, appliedTransparency;
@property(nonatomic,strong) NSHashTable<UIView *> *muted;
@property(nonatomic,strong) L3Changes *changes;
@property(nonatomic,weak) UIView *list, *litCell;
@property(nonatomic,weak) UIGestureRecognizer *tracker;
@property(nonatomic,strong) NSHashTable<UIGestureRecognizer *> *watched;
@property(nonatomic,strong) NSHashTable<UICollectionViewCell *> *rows;
- (void)track:(UIGestureRecognizer *)gesture;
@property(nonatomic,strong) UIView *light;
@property(nonatomic,strong) CAGradientLayer *spot;
@property(nonatomic,strong) NSHashTable<UIView *> *pills;
@property(nonatomic,weak) UIView *active;
@property(nonatomic) BOOL busy;
@end
static void Observe(L3MenuState *s,UIView *v);
static void SyncCell(UICollectionViewCell *cell);
static void ResetRow(UICollectionViewCell *cell) {
    Undo(objc_getAssociatedObject(cell,&rowKey));
    objc_setAssociatedObject(cell,&rowKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static L3MenuState *State(UIView *list) {
    return objc_getAssociatedObject(list, &stateKey);
}
static UIView *Decoration(void) {
    UIView *v = [UIView new];
    v.userInteractionEnabled = NO;
    v.accessibilityElementsHidden = YES;
    v.alpha = 0;
    return v;
}
static void Fade(UIView *v, BOOL show, double inTime, double outTime) {
    CGFloat alpha = show ? 1 : 0;
    if (!v || v.alpha == alpha) return;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : (show ? inTime : outTime)
                          delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ v.alpha = alpha; } completion:nil];
}
// Walk only the active menu; never hide a branch containing real controls.
static void Collect(UIView *v, UIView *list, L3MenuState *s, UIView *bg, UIView *obscuring,
                    NSMutableSet<UIView *> *found, unsigned depth) {
    if (!depth || v == s.glass || v == s.light || [v isKindOfClass:listClass] ||
        [v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) return;
    if ([v isKindOfClass:UICollectionViewCell.class]) {
        // Once registered, cell layout/highlight/selection hooks own its decoration.
        if ([v isKindOfClass:cellClass] && (!cellLayoutOrig || ![s.rows containsObject:(UICollectionViewCell *)v]))
            SyncCell((UICollectionViewCell *)v);
        return;
    }
    if (Stripe(v,list.bounds.size.width) && !HasForeground(v,8)) { [found addObject:v]; return; }
    NSString *name = NSStringFromClass(v.class);
    BOOL named = v == bg || v == obscuring;
    BOOL effect = [v isKindOfClass:UIVisualEffectView.class] || [name isEqualToString:@"_UIVisualEffectBackdropView"] ||
        [name containsString:@"MaterialView"] || [name containsString:@"BackgroundView"];
    CGRect r = [v convertRect:v.bounds toView:list];
    CGRect b = list.bounds;
    BOOL fills = fabs(r.origin.x-b.origin.x)<1 && fabs(r.origin.y-b.origin.y)<1 &&
        fabs(r.size.width-b.size.width)<1 && fabs(r.size.height-b.size.height)<1;
    if ((named || effect || fills) && !HasForeground(v,10)) { [found addObject:v]; return; }
    if (fills || named || [v isKindOfClass:UICollectionView.class]) {
        Clear(s.changes,v);
        if (fills) Align(s.changes,v,Radius(b),YES);
    }
    Lines(v,s.changes,b.size.width);
    if ([v isKindOfClass:UICollectionView.class]) Observe(s,v);
    for (UIView *child in v.subviews) Collect(child,list,s,bg,obscuring,found,depth-1);
}
static void Reconcile(L3MenuState *s, NSSet<UIView *> *found) {
    for (UIView *old in s.muted.allObjects) {
        if ([found containsObject:old]) continue;
        if (old.hidden) old.hidden = NO;
        [s.muted removeObject:old];
    }
    for (UIView *v in found) {
        if (v.hidden) continue;
        [s.muted addObject:v]; v.hidden = YES;
    }
}
static void Restore(L3MenuState *s) {
    Reconcile(s,nil);
    Undo(s.changes);
    [s.glass removeFromSuperview]; s.glass = nil;
}
static void Detach(UIView *list,L3MenuState *s) {
    if (!s) return;
    s.busy = YES;
    for (UIGestureRecognizer *g in s.watched.allObjects) [g removeTarget:s action:@selector(track:)];
    Restore(s);
    for (UICollectionViewCell *cell in s.rows.allObjects) {
        ResetRow(cell);
        objc_setAssociatedObject(cell,&pillKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (list.window) { [cell setNeedsLayout]; [cell.contentView setNeedsLayout]; }
    }
    [s.light removeFromSuperview]; s.light = nil; s.spot = nil;
    for (UIView *pill in s.pills.allObjects) {
        [pill.layer removeAllAnimations]; pill.alpha = 0; [pill removeFromSuperview];
    }
    objc_setAssociatedObject(list,&stateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void SettingsChanged(void) {
    L3Config before = cfg;
    configLoaded = NO;
    if (!liveLists.count && !hiddenCutouts.count) return;
    EnsureConfig();
    if (before.enabled && !cfg.enabled) {
        for (UIView *v in hiddenCutouts.allObjects) v.hidden = NO;
        hiddenCutouts = nil;
    }
    BOOL reset = before.enabled != cfg.enabled || before.hideSeparators != cfg.hideSeparators ||
                 before.glow != cfg.glow || before.pill != cfg.pill;
    if (!reset && (!cfg.enabled || (before.radius == cfg.radius && before.transparency == cfg.transparency))) return;
    for (UIView *list in liveLists.allObjects) {
        if (reset) Detach(list,State(list));
        [list setNeedsLayout];
    }
}
static void Refresh(UIView *list) {
    if (!NSThread.isMainThread) return;
    L3MenuState *s = State(list);
    if (s.busy) return;
    if (list.window) EnsureConfig();
    if (list.window && !s && ![liveLists containsObject:list]) {
        if (!liveLists) liveLists = [NSHashTable weakObjectsHashTable];
        [liveLists addObject:list];
    }
    if (!list.window || !cfg.enabled) {
        Detach(list,s);
        if (!list.window) [liveLists removeObject:list];
        return;
    }
    if (!s) {
        // Also handles a menu already open when the user turns the tweak on.
        for (UIView *v in list.subviews) HideCutout(v);
        if ([list.superview isKindOfClass:menuClass])
            for (UIView *v in list.superview.subviews) HideCutout(v);
        s = [L3MenuState new];
        s.list = list;
        s.changes = [NSMapTable weakToStrongObjectsMapTable];
        s.rows = [NSHashTable weakObjectsHashTable];
        s.muted = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(list,&stateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    s.busy = YES;
    Observe(s,list);
    UIView *menu = list.superview;
    while (menu && ![menu isKindOfClass:menuClass]) {
        if (cfg.glow && [NSStringFromClass(menu.class) containsString:@"ContextMenu"]) Observe(s,menu);
        menu = menu.superview;
    }
    if (menu) Observe(s,menu);
    CGRect b = list.bounds;
    if (s.light) {
        if (!CGRectEqualToRect(s.light.frame,b)) s.light.frame = b;
        if (s.light.layer.cornerRadius != Radius(b)) s.light.layer.cornerRadius = Radius(b);
    }
    BOOL reduced = UIAccessibilityIsReduceTransparencyEnabled();
    if (!reduced && b.size.width > 2 && b.size.height > 2 && b.size.width <= 1500 && b.size.height <= 2048 &&
        isfinite(b.origin.x) && isfinite(b.origin.y)) {
        BOOL fresh = !s.glass;
        if (fresh) s.glass = (__bridge_transfer UIView *)L3CreatePlatter();
        UIView *glass = s.glass;
        if (glass) {
            BOOL moved = glass.superview != list;
            if (moved) [list insertSubview:glass atIndex:0];
            else if (list.subviews.firstObject != glass) [list sendSubviewToBack:glass];
            BOOL resized = !CGRectEqualToRect(glass.frame,b);
            if (resized) glass.frame = b;
            BOOL configure = fresh || s.appliedRadius != Radius(b) || s.appliedTransparency != cfg.transparency;
            if (configure) {
                s.appliedRadius = Radius(b); s.appliedTransparency = cfg.transparency;
                L3ConfigurePlatter((__bridge void *)glass,Radius(b),cfg.transparency);
            }
            if (moved || resized || configure) [glass layoutIfNeeded];
            Clear(s.changes,list);
            Align(s.changes,list,Radius(b),NO);
            UIView *bg = Part(list,"bgView"), *obscuring = Part(list,"obscuringMaterialView");
            NSMutableSet *found = [NSMutableSet set];
            if (menu) {
                for (UIView *v in menu.subviews) {
                    if (v == list || HideCutout(v) || [v isKindOfClass:listClass] || [list isDescendantOfView:v]) continue;
                    // Preserve system controls and any user-added views in the menu host.
                    if (v.bounds.size.width > b.size.width * 1.6 && v.bounds.size.height > b.size.height * 1.6) continue;
                    NSString *name = NSStringFromClass(v.class);
                    BOOL outerMat = [v isKindOfClass:UIVisualEffectView.class] || v == obscuring ||
                        [name containsString:@"Material"] || [name containsString:@"Background"] || [name containsString:@"Backdrop"] ||
                        [name containsString:@"Platter"];
                    if (!outerMat || HasForeground(v,10)) continue;
                    CGRect r = [v convertRect:v.bounds toView:list];
                    // Do not hide sibling overlays or input views belonging to another menu.
                    if (![v isDescendantOfView:menu.superview] || [v isKindOfClass:UIControl.class]) continue;
                    CGRect expanded = CGRectInset(r,-32,-32);
                    if (CGRectIntersectsRect(expanded,b)) [found addObject:v];
                }
            }
            Lines(list,s.changes,b.size.width);
            for (UIView *v in list.subviews) {
                if (!HideCutout(v)) Collect(v,list,s,bg,obscuring,found,10);
            }
            Reconcile(s,found);
        }
    } else if (reduced && s.glass) Restore(s);
    if (s.light && list.subviews.lastObject != s.light) [list bringSubviewToFront:s.light];
    s.busy = NO;
}
static void MenuAdded(UIView *menu, SEL cmd, UIView *child) {
    ((void(*)(id,SEL,id))menuAddedOrig)(menu,cmd,child);
    HideCutout(child);
}
static void Added(UIView *list,SEL cmd,UIView *child) {
    ((void(*)(id,SEL,id))addedOrig)(list,cmd,child);
    if (HideCutout(child)) return;
    L3MenuState *s = State(list);
    if (!s || s.busy || child == s.light || child == s.glass || !list.window) return;
    // UIKit coalesces layout invalidations before display, without retaining menu state.
    [list setNeedsLayout];
}
static void Layout(UIView *v, SEL cmd) {
    ((void(*)(id,SEL))layoutOrig)(v,cmd); Refresh(v);
}
static void Window(UIView *v, SEL cmd) {
    ((void(*)(id,SEL))windowOrig)(v,cmd);
    if (v.window && configLoaded && !State(v)) SettingsChanged();
    Refresh(v);
}

static id ReadObject(id receiver, const char *name) {
    if (!receiver) return nil;
    SEL sel = sel_registerName(name);
    Method m = class_getInstanceMethod(object_getClass(receiver),sel);
    if (!m || method_getNumberOfArguments(m) != 2 || method_getTypeEncoding(m)[0] != '@') return nil;
    return ((id(*)(id,SEL))objc_msgSend)(receiver,sel);
}
static void Spot(L3MenuState *s, CGPoint p) {
    UIView *list = s.list;
    if (!cfg.glow || !list.window || !isfinite(p.x) || !isfinite(p.y) || !CGRectContainsPoint(CGRectInset(list.bounds,-20,-20),p)) {
        Fade(s.light,NO,.12,.28); return;
    }
    if (!s.light) {
        UIView *v = Decoration(); v.frame = list.bounds; v.clipsToBounds = YES;
        v.layer.cornerRadius = Radius(list.bounds); v.layer.cornerCurve = kCACornerCurveCircular;
        CAGradientLayer *spot = [CAGradientLayer layer];
        spot.type = kCAGradientLayerRadial;
        spot.actions = @{@"position":NSNull.null};
        spot.bounds = CGRectMake(0,0,230,230);
        spot.startPoint = CGPointMake(.5,.5); spot.endPoint = CGPointMake(1,1);
        spot.colors = @[(id)[UIColor colorWithWhite:1 alpha:.34].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        [v.layer addSublayer:spot];
        s.light = v; s.spot = spot;
        [list addSubview:v];
    }
    CGPoint next = [list convertPoint:p toView:s.light];
    if (!CGPointEqualToPoint(s.spot.position,next)) s.spot.position = next;
    Fade(s.light,YES,.12,.28);
}
@implementation L3MenuState
- (void)track:(UIGestureRecognizer *)g {
    UIView *list = self.list;
    if (!list || State(list) != self || !cfg.glow) return;
    if (g.state != UIGestureRecognizerStateBegan && g.state != UIGestureRecognizerStateChanged) {
        if (self.tracker == g) { self.tracker = nil; Fade(self.light,NO,.12,.28); }
        return;
    }
    if (list.hidden || list.alpha < .01 || !list.window) return;
    CGPoint p = [g locationInView:list];
    self.tracker = g;
    Spot(self,p);
}
@end
// Observe only recognizers already attached to the menu. Never compete for input.
static void Observe(L3MenuState *s, UIView *view) {
    if (!cfg.glow) return;
    for (UIGestureRecognizer *g in view.gestureRecognizers) {
        if ([s.watched containsObject:g]) continue;
        if (![g isKindOfClass:UIPanGestureRecognizer.class] && ![g isKindOfClass:UILongPressGestureRecognizer.class] &&
            ![NSStringFromClass(g.class) containsString:@"Selection"]) continue;
        if (!s.watched) s.watched = [NSHashTable weakObjectsHashTable];
        [s.watched addObject:g];
        [g addTarget:s action:@selector(track:)];
    }
}
static void Gesture(UIView *menu, SEL cmd, UIGestureRecognizer *g) {
    ((void(*)(id,SEL,id))gestureOrig)(menu,cmd,g);
    if (!cfg.enabled || !cfg.glow || ![g isKindOfClass:UIGestureRecognizer.class]) return;
    UIView *list = Part(menu,"currentListView");
    if ([list isKindOfClass:listClass]) { [State(list) track:g]; return; }
    for (UIView *candidate in liveLists)
        if ([candidate isDescendantOfView:menu]) [State(candidate) track:g];
}
static void CellGlow(L3MenuState *s, UIView *cell, BOOL on) {
    if (!cfg.glow || !s || s.tracker) return;
    if (on) {
        s.litCell = cell;
        Spot(s,[cell convertPoint:CGPointMake(CGRectGetMidX(cell.bounds),CGRectGetMidY(cell.bounds)) toView:s.list]);
    } else if (cell == s.litCell) {
        s.litCell = nil; Fade(s.light,NO,.12,.28);
    }
}

static L3MenuState *Owner(UIView *cell) {
    for (UIView *v=cell.superview; v; v=v.superview)
        if ([v isKindOfClass:listClass]) return State(v);
    return nil;
}
static BOOL Visible(UIView *v) {
    return v && !v.hidden && v.alpha > .01 && !CGRectIsEmpty(v.bounds);
}
static UIImageView *FindImageCarrier(UIView *host, unsigned depth) {
    if (!host || !depth) return nil;
    if ([host isKindOfClass:UIImageView.class] && ((UIImageView *)host).image) return (UIImageView *)host;
    for (UIView *child in host.subviews) {
        UIImageView *found = FindImageCarrier(child, depth - 1);
        if (found) return found;
    }
    return nil;
}
static void ContentLayout(UIView *row,SEL cmd) {
    ((void(*)(id,SEL))contentOrig)(row,cmd);
    if (!cfg.enabled || !row.window || !Owner(row)) return;
    UIView *icon = Part(row,"iconView");
    if (!Visible(icon)) icon = Part(row,"iconImageView");
    UIView *title = Part(row,"labelStackView");
    if (!Visible(title)) title = Part(row,"titleLabel");
    if (!Visible(icon)) {
        UIView *secureSlot = Part(row,"securePasteButtonSlotView");
        icon = FindImageCarrier(secureSlot, 6);
    }
    if (!Visible(icon)) {
        UIView *candidate = Part(row,"trailingImageView");
        if (![candidate isKindOfClass:UIImageView.class] || !((UIImageView *)candidate).image ||
            candidate.bounds.size.width < 14 || candidate.bounds.size.width > 48 ||
            candidate.bounds.size.height < 14 || candidate.bounds.size.height > 48 ||
            Visible(Part(row,"accessoryButton"))) return;
        icon = candidate;
    }
    if (!Visible(title) || ([title isKindOfClass:UILabel.class] && (((UILabel *)title).attributedText.length &&
        [((UILabel *)title).attributedText attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:NULL]))) return;
    if (!Visible(icon) || icon == title || [icon isDescendantOfView:title] ||
        [title isDescendantOfView:icon] || [icon isKindOfClass:UIControl.class] ||
        !CGAffineTransformIsIdentity(icon.transform) || !CGAffineTransformIsIdentity(title.transform)) return;
    if ([icon isKindOfClass:UIImageView.class] && !((UIImageView *)icon).image) return;
    CGRect b=row.bounds, i=[icon convertRect:icon.bounds toView:row], t=[title convertRect:title.bounds toView:row];
    if (i.size.width > 48 || i.size.height > 48 || CGRectIsEmpty(b)) return;
    CGFloat left=CGRectGetMinX(b)+16, right=CGRectGetMaxX(b)-16;
    const char *parts[]={"leadingImageView","decorationImageView","trailingView","accessoryButton","trailingImageView"};
    for (auto name : parts) {
        UIView *v=Part(row,name);
        if (!Visible(v) || v==icon || v==title || [v isDescendantOfView:icon] || [icon isDescendantOfView:v] || [v isDescendantOfView:title]) continue;
        if ([v isKindOfClass:UIImageView.class] && !((UIImageView *)v).image) continue;
        CGRect r=[v convertRect:v.bounds toView:row];
        if (CGRectGetMidX(r) < CGRectGetMidX(b)) left=MAX(left,CGRectGetMaxX(r)+6);
        else right=MIN(right,CGRectGetMinX(r)-6);
    }
    i.origin.x = left;
    t.origin.x = CGRectGetMaxX(i)+12;
    t.size.width = right-t.origin.x;
    if (t.size.width < 36 || !isfinite(t.size.width)) return;
    CGRect a=[row convertRect:i toView:icon.superview], d=[row convertRect:t toView:title.superview];
    if ((icon.superview.clipsToBounds && !CGRectContainsRect(icon.superview.bounds,a)) ||
        (title.superview.clipsToBounds && !CGRectContainsRect(title.superview.bounds,d))) return;
    if (!CGRectEqualToRect(icon.frame,a)) icon.frame=a;
    if (!CGRectEqualToRect(title.frame,d)) title.frame=d;
}
static void Pill(L3MenuState *s, UICollectionViewCell *cell, BOOL show) {
    if (!cell || !s) return;
    UIView *pill = objc_getAssociatedObject(cell,&pillKey);
    if (cell.window && s.list.window) {
        L3Changes *map = objc_getAssociatedObject(cell,&rowKey);
        if (!map) {
            [s.rows addObject:cell];
            map = [NSMapTable weakToStrongObjectsMapTable];
            objc_setAssociatedObject(cell,&rowKey,map,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (cfg.pill) Clear(map,cell);
        RowDecorations(cell,cell,map,pill,7);
        CellGlow(s,cell,show);
    }
    if (!cfg.pill || !cell.window || !show) {
        Fade(pill, NO, .08, .20); return;
    }
    UIView *host = cell.contentView;
    if (!host) return;
    if (host.bounds.size.width <= 12 || host.bounds.size.height <= 5) return;
    if (!pill) {
        pill = Decoration(); pill.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:.14];
        objc_setAssociatedObject(cell,&pillKey,pill,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (pill.superview != host) {
        if (!s.pills) s.pills = [NSHashTable weakObjectsHashTable];
        [s.pills addObject:pill]; [host insertSubview:pill atIndex:0];
    }
    CGRect frame = CGRectInset(host.bounds,6,2.5);
    if (!CGRectEqualToRect(pill.frame,frame)) pill.frame = frame;
    CGFloat corner = MIN(frame.size.height,frame.size.width)*.5;
    if (pill.layer.cornerRadius != corner) pill.layer.cornerRadius = corner;
    Fade(pill, YES, .08, .20);
}
static void SyncCell(UICollectionViewCell *cell) {
    if (!cfg.enabled) return;
    L3MenuState *s = Owner(cell);
    if (s) Pill(s,cell,cell.highlighted || cell.selected || s.active == cell);
}
static void CellLayout(UICollectionViewCell *cell,SEL cmd) {
    ((void(*)(id,SEL))cellLayoutOrig)(cell,cmd); SyncCell(cell);
}
static void Highlight(UICollectionViewCell *cell,SEL cmd,BOOL value) {
    ((void(*)(id,SEL,BOOL))highlightOrig)(cell,cmd,value); SyncCell(cell);
}
static void SelectCell(UICollectionViewCell *cell,SEL cmd,BOOL value) {
    ((void(*)(id,SEL,BOOL))selectedOrig)(cell,cmd,value); SyncCell(cell);
}
static void Reuse(UICollectionViewCell *cell, SEL cmd) {
    L3MenuState *s = Owner(cell);
    if (s.active == cell) s.active = nil;
    CellGlow(s,cell,NO); ResetRow(cell);
    [s.rows removeObject:cell];
    ((void(*)(id,SEL))reuseOrig)(cell,cmd);
    UIView *pill = objc_getAssociatedObject(cell,&pillKey);
    [pill.layer removeAllAnimations]; [pill removeFromSuperview];
    objc_setAssociatedObject(cell,&pillKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void RowEvent(UIView *list, SEL cmd, NSIndexPath *path, BOOL on) {
    ((void(*)(id,SEL,id))(on ? onOrig : offOrig))(list,cmd,path);
    L3MenuState *s = State(list);
    if (!s || ![path isKindOfClass:NSIndexPath.class] || path.length != 2) return;
    UICollectionView *cv = ReadObject(list,"collectionView");
    if (![cv isKindOfClass:UICollectionView.class] || ![cv isDescendantOfView:list]) return;
    UICollectionViewCell *cell = [cv cellForItemAtIndexPath:path];
    if (![cell isKindOfClass:cellClass] || Owner(cell) != s) return;
    if (on) {
        if (s.active != cell) Pill(s,(UICollectionViewCell *)s.active, NO);
        s.active = cell;
    } else if (s.active == cell) s.active = nil;
    Pill(s,cell,on);
}
static void StartRow(UIView *v,SEL cmd,NSIndexPath *p) { RowEvent(v,cmd,p,YES); }
static void EndRow(UIView *v,SEL cmd,NSIndexPath *p) { RowEvent(v,cmd,p,NO); }

// Install only on the named menu classes, never on an inherited method's owner.
static bool Matches(Class cls, SEL sel, char argument) {
    Method m = cls ? class_getInstanceMethod(cls,sel) : nullptr;
    if (!m || method_getNumberOfArguments(m) != (argument ? 3u : 2u)) return false;
    char code[16] = {};
    method_getReturnType(m,code,sizeof(code));
    if (code[0] != 'v') return false;
    if (!argument) return true;
    method_getArgumentType(m,2,code,sizeof(code));
    return code[0] == argument;
}
static void Install(Class cls,SEL sel,char argument,IMP next,IMP *saved) {
    if (*saved || !Matches(cls,sel,argument)) return;
    Method m = class_getInstanceMethod(cls,sel);
    IMP previous = method_getImplementation(m);
    if (!previous || previous == next) return;
    *saved = previous;
    class_replaceMethod(cls,sel,next,method_getTypeEncoding(m));
}
static void Setup(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Keep the state name registered across app exits. Seed it from the global domain only here.
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] &&
            notify_register_check(L3_STATE,&stateToken) == NOTIFY_STATUS_OK) {
            NSDictionary *values = L3Preferences();
            if (values) L3Publish(stateToken,L3ConfigFromValues(values));
        }
        listClass = NSClassFromString(@"_UIContextMenuListView");
        menuClass = NSClassFromString(@"_UIContextMenuView");
        cellClass = NSClassFromString(@"_UIContextMenuCell");
        cutoutClass = NSClassFromString(@"_UICutoutShadowView");
        if (![listClass isSubclassOfClass:UIView.class] || !Matches(listClass,@selector(layoutSubviews),0)
            || !Matches(listClass,@selector(didMoveToWindow),0)) return;
        Install(listClass,@selector(layoutSubviews),0,(IMP)Layout,&layoutOrig);
        Install(listClass,@selector(didMoveToWindow),0,(IMP)Window,&windowOrig);
        Install(listClass,@selector(didAddSubview:),'@',(IMP)Added,&addedOrig);
        SEL radius = sel_registerName("_clampedCornerRadius");
        Method method = class_getInstanceMethod(listClass,radius);
        if (method && method_getNumberOfArguments(method)==2 && method_getTypeEncoding(method)[0]==@encode(CGFloat)[0] && !radiusOrig) {
            radiusOrig = method_getImplementation(method);
            if (radiusOrig && radiusOrig != (IMP)MenuRadius)
                class_replaceMethod(listClass,radius,(IMP)MenuRadius,method_getTypeEncoding(method));
        }
        Class content = NSClassFromString(@"_UIContextMenuCellContentView");
        if ([content isSubclassOfClass:UIView.class])
            Install(content,@selector(layoutSubviews),0,(IMP)ContentLayout,&contentOrig);
        Class menu = menuClass;
        if ([menu isSubclassOfClass:UIView.class]) {
            Install(menu,@selector(didAddSubview:),'@',(IMP)MenuAdded,&menuAddedOrig);
            Install(menu,sel_registerName("_handleSelectionGesture:"),'@',(IMP)Gesture,&gestureOrig);
        }
        Class cell = cellClass;
        if (![cell isSubclassOfClass:UICollectionViewCell.class]) return;
        Install(cell,@selector(prepareForReuse),0,(IMP)Reuse,&reuseOrig);
        if (!reuseOrig) return;
        Install(cell,@selector(layoutSubviews),0,(IMP)CellLayout,&cellLayoutOrig);
        Install(cell,@selector(setHighlighted:),@encode(BOOL)[0],(IMP)Highlight,&highlightOrig);
        Install(cell,@selector(setSelected:),@encode(BOOL)[0],(IMP)SelectCell,&selectedOrig);
        SEL on = sel_registerName("highlightItemAtIndexPath:");
        SEL off = sel_registerName("unHighlightItemAtIndexPath:");
        if (Matches(listClass,on,'@') && Matches(listClass,off,'@')) {
            Install(listClass,on,'@',(IMP)StartRow,&onOrig);
            Install(listClass,off,'@',(IMP)EndRow,&offOrig);
        }
    });
}
__attribute__((constructor)) static void L3Initialize(void) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        if (![bundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] &&
            ![bundle.bundlePath.pathExtension isEqualToString:@"app"]) return;
        dispatch_async(dispatch_get_main_queue(), ^{ Setup(); });
    }
}
