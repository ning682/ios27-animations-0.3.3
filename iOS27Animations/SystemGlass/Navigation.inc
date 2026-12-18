// Navigation bar (global across all apps — welded synchronously, zero delay, zero fallback):
// 1. Weld full-width GlassPlatter onto _UIBarBackground (with FlexibleWidth|FlexibleHeight).
// 2. Place all nav button GlassPlatter pills/circles inside a dedicated GSUNavPillsHost
//    inserted in UINavigationBar strictly BETWEEN _UIBarBackground and _UINavigationBarContentView,
//    so button text/icons are physically always above glass and can NEVER be covered.
// 3. During push/pop/interactive transitions, run a short-lived CADisplayLink (invalidated as
//    soon as the transition settles, 0 idle overhead) that tracks each button's live
//    presentationLayer geometry & foreground content opacity, and guards against large-title
//    morph spillover — eliminating both ghost empty pills on pop and misplaced pills on push.
// 4. Plan 1: Lock navigation bar & button tint/title/text color to adaptive UIColor.labelColor
//    (pure black in light mode, pure white in dark mode) at both layout and setter level
//    so UIKit system blue never flashes back.
@class GSUNavMaterial;
@class GSUNavState;
static void navGS(UIView *view);
static void toolbarGS(UIView *view);
static void navTransitionKickGS(UIView *view);
static void navButtonWillMoveGS(UIView *btn,UIView *newSuperview);
static void navButtonStateChangedGS(UIView *btn);
static void releaseNavMaterialGS(GSUNavMaterial *material);
static void syncNavTransitionFrameGS(GSUNavState *state);

@interface UIVisualEffectView (GSUBackgroundEffects)
@property(nonatomic,copy) NSArray<UIVisualEffect *> *backgroundEffects;
@end

@interface GSUNavMaterial : NSObject
@property(nonatomic,weak) UIView *owner;
@property(nonatomic,weak) UIView *host;
@property(nonatomic,weak) UIVisualEffectView *view;
@property(nonatomic,strong) UIVisualEffect *originalEffect;
@property(nonatomic,copy) NSArray<UIVisualEffect *> *originalBgEffects;
@property(nonatomic) BOOL usedBgEffects;
@property(nonatomic) BOOL active;
@end
@implementation GSUNavMaterial
@end

@interface GSUNavPillsHost : UIView
@end
@implementation GSUNavPillsHost
- (UIView *)hitTest:(__unused CGPoint)point withEvent:(__unused UIEvent *)event { return nil; }
@end

@interface GSUNavButtonPlatter : NSObject
@property(nonatomic,weak) UIView *button;
@property(nonatomic,strong) UIView *pill;
@property(nonatomic) BOOL tinted;
@property(nonatomic) BOOL inBarHost;
@end
@implementation GSUNavButtonPlatter
@end

@interface GSUNavLinkProxy : NSObject
@property(nonatomic,weak) GSUNavState *state;
- (void)tick:(CADisplayLink *)link;
@end

@interface GSUNavState : NSObject
@property(nonatomic,weak) UIView *owner;
@property(nonatomic,weak) UIView *barBgHost;
@property(nonatomic,strong) GSUNavPillsHost *pillsHost;
@property(nonatomic,strong) NSMutableArray<GSUNavMaterial *> *materials;
@property(nonatomic,strong) NSMutableArray<GSUNavButtonPlatter *> *buttons;
@property(nonatomic,strong) CADisplayLink *displayLink;
@property(nonatomic) CFTimeInterval linkDeadline;
@property(nonatomic) NSInteger calmFrames;
@property(nonatomic) BOOL toolbarSettleQueued;
- (void)stopDisplayLink;
@end

@implementation GSUNavLinkProxy
- (void)tick:(CADisplayLink *)link {
    GSUNavState *st=self.state;
    if(!st){[link invalidate];return;}
    syncNavTransitionFrameGS(st);
}
@end

@implementation GSUNavState
- (void)stopDisplayLink {
    if(_displayLink){
        [_displayLink invalidate];
        _displayLink=nil;
    }
    _calmFrames=0;
}
- (void)dealloc {
    CADisplayLink *dl=_displayLink;
    _displayLink=nil;
    NSArray<GSUNavMaterial *> *mlist=[_materials copy];
    NSArray<GSUNavButtonPlatter *> *blist=[_buttons copy];
    UIView *bg=_barBgHost;
    UIView *ph=_pillsHost;
    void (^cleanup)(void)=^{
        if(dl)[dl invalidate];
        for(GSUNavMaterial *m in mlist)releaseNavMaterialGS(m);
        for(GSUNavButtonPlatter *b in blist){
            if(b.pill)[b.pill removeFromSuperview];
            if(!b.inBarHost && b.button)GSPlatterRemove(b.button);
        }
        if(ph)[ph removeFromSuperview];
        if(bg)GSPlatterRemove(bg);
    };
    if(NSThread.isMainThread)cleanup();
    else if(dl || mlist.count || blist.count || bg || ph)dispatch_async(dispatch_get_main_queue(),cleanup);
}
@end

static char navStateKey,navMaterialKey,navBreakerKey;
static BOOL gNavRestoringColor=NO;
static BOOL gNavBypassVevHook=NO;
static NSHashTable<UIView *> *navManagedGS(void){
    static NSHashTable<UIView *> *owners;static dispatch_once_t once;
    dispatch_once(&once,^{owners=[NSHashTable weakObjectsHashTable];});
    return owners;
}
static void navSettingsChangedGS(void){
    for(UIView *owner in navManagedGS().allObjects){
        if([owner isKindOfClass:UIToolbar.class])toolbarGS(owner);
        else navGS(owner);
    }
}
static BOOL navRectGS(CGRect r){
    return !CGRectIsNull(r) && !CGRectIsInfinite(r) && !CGRectIsEmpty(r) &&
        isfinite(r.origin.x) && isfinite(r.origin.y) && isfinite(r.size.width) && isfinite(r.size.height);
}
static UINavigationController *navControllerForBarGS(UINavigationBar *bar){
    NSInteger budget=12;
    for(UIResponder *r=bar;r && budget-->0;r=r.nextResponder){
        if([r isKindOfClass:UINavigationController.class])return (UINavigationController *)r;
        if([r isKindOfClass:UIWindow.class])break;
    }
    return nil;
}
static BOOL navBarInTransitionGS(UINavigationBar *bar){
    if(!bar)return NO;
    UINavigationController *nc=navControllerForBarGS(bar);
    if(nc && nc.transitionCoordinator)return YES;
    if(bar.layer.animationKeys.count>0)return YES;
    for(UIView *sub in bar.subviews){
        if([sub isKindOfClass:NSClassFromString(@"_UINavigationBarContentView")]){
            if(sub.layer.animationKeys.count>0)return YES;
            for(UIView *c in sub.subviews){
                if(c.layer.animationKeys.count>0)return YES;
            }
        }
    }
    return NO;
}
static BOOL gsIsNavButtonScopeGS(UIView *v){
    if(!v || gNavRestoringColor || !GSOn(@"Navigation") || gsIsPlatterViewGS(v))return NO;
    BOOL inBtn=NO;
    BOOL disabledCtrl=NO;
    UIView *cur=v;
    for(NSInteger i=0;i<10 && cur;i++,cur=cur.superview){
        if([cur isKindOfClass:NSClassFromString(@"PXCuratedLibraryOverlayButton")])return NO;
        if([cur isKindOfClass:UISearchBar.class] || [cur isKindOfClass:UISegmentedControl.class] ||
           [cur isKindOfClass:UISlider.class] || [cur isKindOfClass:UISwitch.class])return NO;
        if([cur isKindOfClass:UIControl.class] && !((UIControl *)cur).enabled)disabledCtrl=YES;
        if([cur isKindOfClass:NSClassFromString(@"_UIButtonBarButton")] ||
           [cur isKindOfClass:NSClassFromString(@"_UIButtonBarStackView")] ||
           [cur isKindOfClass:NSClassFromString(@"_UIModernBarButton")] ||
           [cur isKindOfClass:UIControl.class]){
            inBtn=YES;
        }
        if([cur isKindOfClass:UINavigationBar.class]){
            if(disabledCtrl && [v isKindOfClass:UILabel.class])return NO;
            return inBtn || (cur==v);
        }
        if([cur isKindOfClass:UIToolbar.class] || [cur isKindOfClass:NSClassFromString(@"TabOverviewToolbar")]){
            if(cur.window){
                NSString *winCls=NSStringFromClass(cur.window.class);
                if([winCls containsString:@"Keyboard"] || [winCls containsString:@"TextEffects"])return NO;
            }
            if(disabledCtrl && [v isKindOfClass:UILabel.class])return NO;
            return inBtn || (cur==v);
        }
    }
    return NO;
}
static BOOL navArrayHasBlurGS(NSArray<UIVisualEffect *> *arr){
    for(UIVisualEffect *e in arr)if([e isKindOfClass:UIBlurEffect.class])return YES;
    return NO;
}
static void releaseNavMaterialGS(GSUNavMaterial *m){
    UIVisualEffectView *v=m.view;
    if(v){
        BOOL prev=gNavBypassVevHook;gNavBypassVevHook=YES;
        [UIView performWithoutAnimation:^{
            if(m.usedBgEffects && [v respondsToSelector:@selector(setBackgroundEffects:)]){
                if(!v.backgroundEffects.count && m.originalBgEffects.count)v.backgroundEffects=m.originalBgEffects;
            }else if(!v.effect && m.originalEffect){
                v.effect=m.originalEffect;
            }
        }];
        gNavBypassVevHook=prev;
        if(objc_getAssociatedObject(v,&navMaterialKey)==m)
            objc_setAssociatedObject(v,&navMaterialKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if(m.host)GSPlatterRemove(m.host);
    m.view=nil;m.owner=nil;m.host=nil;m.originalEffect=nil;m.originalBgEffects=nil;m.active=NO;
}
static void gsNavRestoreLabelColorGS(UIView *v,NSInteger depth){
    if(!v || depth<=0 || gsIsPlatterViewGS(v))return;
    BOOL prev=gNavRestoringColor;gNavRestoringColor=YES;
    if(v.tintColor && [v.tintColor isEqual:UIColor.labelColor])v.tintColor=nil;
    if([v isKindOfClass:UIButton.class]){
        UIButton *b=(UIButton *)v;
        if([[b titleColorForState:UIControlStateNormal] isEqual:UIColor.labelColor])[b setTitleColor:nil forState:UIControlStateNormal];
        if([[b titleColorForState:UIControlStateHighlighted] isEqual:UIColor.labelColor])[b setTitleColor:nil forState:UIControlStateHighlighted];
    }else if([v isKindOfClass:UILabel.class]){
        UILabel *l=(UILabel *)v;
        if([l.textColor isEqual:UIColor.labelColor])l.textColor=nil;
    }
    gNavRestoringColor=prev;
    for(UIView *c in v.subviews)gsNavRestoreLabelColorGS(c,depth-1);
}
static void restoreNavGS(UIView *owner){
    GSUNavState *state=objc_getAssociatedObject(owner,&navStateKey);
    if(!state)return;
    [state stopDisplayLink];
    for(GSUNavMaterial *m in state.materials)releaseNavMaterialGS(m);
    [state.materials removeAllObjects];
    for(GSUNavButtonPlatter *b in state.buttons){
        if(b.pill){[b.pill removeFromSuperview];b.pill=nil;}
        if(b.button){
            if(!b.inBarHost)GSPlatterRemove(b.button);
            if(b.tinted)gsNavRestoreLabelColorGS(b.button,6);
        }
    }
    [state.buttons removeAllObjects];
    if(state.pillsHost){[state.pillsHost removeFromSuperview];state.pillsHost=nil;}
    if(state.barBgHost){GSPlatterRemove(state.barBgHost);state.barBgHost=nil;}
    if([owner isKindOfClass:UIToolbar.class]){
        for(UIView *sub in owner.subviews){
            if([sub isKindOfClass:NSClassFromString(@"_UIBarBackground")] && sub.alpha<0.99){
                [UIView performWithoutAnimation:^{sub.alpha=1.0;}];
            }
        }
    }
    if([owner isKindOfClass:UINavigationBar.class] || [owner isKindOfClass:UIToolbar.class])gsNavRestoreLabelColorGS(owner,1);
    objc_setAssociatedObject(owner,&navStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static GSUNavState *ensureNavStateGS(UIView *owner){
    GSUNavState *state=objc_getAssociatedObject(owner,&navStateKey);
    if(!state){
        state=[GSUNavState new];
        state.owner=owner;
        state.materials=[NSMutableArray array];
        state.buttons=[NSMutableArray array];
        objc_setAssociatedObject(owner,&navStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}
static void startNavDisplayLinkGS(UINavigationBar *bar,GSUNavState *state,CFTimeInterval duration){
    if(!bar || !state || !bar.window)return;
    CFTimeInterval until=CACurrentMediaTime()+duration;
    if(until>state.linkDeadline)state.linkDeadline=until;
    state.calmFrames=0;
    if(!state.displayLink){
        GSUNavLinkProxy *proxy=[GSUNavLinkProxy new];
        proxy.state=state;
        CADisplayLink *dl=[CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
        [dl addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        state.displayLink=dl;
    }
}
// Ensure GSUNavPillsHost lives in UINavigationBar strictly behind _UINavigationBarContentView
// and above _UIBarBackground so button glass NEVER obscures labels or icons.
static GSUNavPillsHost *ensureNavPillsHostGS(UINavigationBar *bar,GSUNavState *state){
    if(!bar || !state)return nil;
    GSUNavPillsHost *host=state.pillsHost;
    if(!host){
        host=[[GSUNavPillsHost alloc] initWithFrame:bar.bounds];
        host.backgroundColor=UIColor.clearColor;
        host.userInteractionEnabled=NO;
        host.clipsToBounds=NO;
        host.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        state.pillsHost=host;
    }
    UIView *barBg=nil,*contentView=nil;
    for(UIView *sub in bar.subviews){
        if(!barBg && [sub isKindOfClass:NSClassFromString(@"_UIBarBackground")])barBg=sub;
        if(!contentView && [sub isKindOfClass:NSClassFromString(@"_UINavigationBarContentView")])contentView=sub;
    }
    [UIView performWithoutAnimation:^{
        if(!CGRectEqualToRect(host.frame,bar.bounds))host.frame=bar.bounds;
        if(host.superview!=bar){
            [host removeFromSuperview];
            if(contentView)[bar insertSubview:host belowSubview:contentView];
            else if(barBg)[bar insertSubview:host aboveSubview:barBg];
            else [bar insertSubview:host atIndex:0];
        }else{
            NSUInteger hIdx=[bar.subviews indexOfObjectIdenticalTo:host];
            NSUInteger bgIdx=barBg?[bar.subviews indexOfObjectIdenticalTo:barBg]:NSNotFound;
            NSUInteger cvIdx=contentView?[bar.subviews indexOfObjectIdenticalTo:contentView]:NSNotFound;
            if(cvIdx!=NSNotFound && hIdx>cvIdx){
                [bar insertSubview:host belowSubview:contentView];
            }else if(bgIdx!=NSNotFound && hIdx<bgIdx){
                [bar insertSubview:host aboveSubview:barBg];
            }
        }
    }];
    return host;
}
static UINavigationBar *navBarForBgVevGS(UIView *vev){
    if(!vev || gNavBypassVevHook || !GSOn(@"Navigation"))return nil;
    BOOL foundBg=NO;
    UIView *p=vev;
    for(NSInteger i=0;i<6 && p;i++,p=p.superview){
        if(gsIsPlatterViewGS(p) || [p isKindOfClass:GSUNavPillsHost.class])return nil;
        if([p isKindOfClass:NSClassFromString(@"_UIBarBackground")])foundBg=YES;
        if(foundBg && [p isKindOfClass:UINavigationBar.class]){
            return (UINavigationBar *)p;
        }
    }
    return nil;
}
static void gsSyncBarBgVevPlatterGS(UIVisualEffectView *vev,GSUNavMaterial *m){
    if(!vev || !m)return;
    UIView *target=vev.contentView ?: vev;
    if(!m.active){
        UIView *existing=objc_getAssociatedObject(target,&gsPlatterKey);
        if(existing && existing.alpha>0.0)[UIView performWithoutAnimation:^{existing.alpha=0.0;}];
        return;
    }
    CGRect b=navRectGS(target.bounds)?target.bounds:vev.bounds;
    if(!navRectGS(b) || b.size.width<20 || b.size.height<20)return;
    m.host=target;
    UIView *glass=objc_getAssociatedObject(target,&gsPlatterKey);
    if(!glass){
        glass=(__bridge_transfer UIView *)I27GSCreateNavBarPlatter();
        glass.userInteractionEnabled=NO;
        objc_setAssociatedObject(target,&gsPlatterKey,glass,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass=GSPlatterApply(target,b,0.0,22.0,75.0,58.0,45.0);
    if(glass){
        glass.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        if(glass.alpha<0.99)[UIView performWithoutAnimation:^{glass.alpha=1.0;}];
    }
}
static BOOL gsInterceptNavBgEffectsGS(UIVisualEffectView *vev,NSArray<UIVisualEffect *> *effects){
    UINavigationBar *bar=navBarForBgVevGS(vev);
    if(!bar)return NO;
    NSHashTable<UIView *> *owners=navManagedGS();
    if(![owners containsObject:bar])[owners addObject:bar];
    GSUNavState *state=ensureNavStateGS(bar);
    BOOL hasBlur=navArrayHasBlurGS(effects);
    GSUNavMaterial *m=objc_getAssociatedObject(vev,&navMaterialKey);
    if(hasBlur){
        if(!m){
            m=[GSUNavMaterial new];
            m.owner=bar;m.view=vev;m.host=vev;
            objc_setAssociatedObject(vev,&navMaterialKey,m,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [state.materials addObject:m];
        }
        m.usedBgEffects=YES;
        m.originalBgEffects=effects;
        m.active=YES;
        gsSyncBarBgVevPlatterGS(vev,m);
        return YES;
    }
    if(m){
        m.active=NO;
        gsSyncBarBgVevPlatterGS(vev,m);
    }
    return NO;
}
static BOOL gsInterceptNavEffectGS(UIVisualEffectView *vev,UIVisualEffect *effect){
    UINavigationBar *bar=navBarForBgVevGS(vev);
    if(!bar)return NO;
    NSHashTable<UIView *> *owners=navManagedGS();
    if(![owners containsObject:bar])[owners addObject:bar];
    GSUNavState *state=ensureNavStateGS(bar);
    BOOL hasBlur=[effect isKindOfClass:UIBlurEffect.class];
    GSUNavMaterial *m=objc_getAssociatedObject(vev,&navMaterialKey);
    if(hasBlur){
        if(!m){
            m=[GSUNavMaterial new];
            m.owner=bar;m.view=vev;m.host=vev;
            objc_setAssociatedObject(vev,&navMaterialKey,m,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [state.materials addObject:m];
        }
        m.usedBgEffects=NO;
        m.originalEffect=effect;
        m.active=YES;
        gsSyncBarBgVevPlatterGS(vev,m);
        return YES;
    }
    if(m && !m.usedBgEffects){
        m.active=NO;
        gsSyncBarBgVevPlatterGS(vev,m);
    }
    return NO;
}
static void applyBarBgVevsGS(UIView *root,UINavigationBar *bar,GSUNavState *state,NSInteger depth){
    if(!root || depth<=0 || gsIsPlatterViewGS(root) || [root isKindOfClass:GSUNavPillsHost.class])return;
    if([root isKindOfClass:UIVisualEffectView.class]){
        UIVisualEffectView *vev=(UIVisualEffectView *)root;
        BOOL hasDirectBlur=[vev.effect isKindOfClass:UIBlurEffect.class];
        BOOL supportsBg=[vev respondsToSelector:@selector(backgroundEffects)] && [vev respondsToSelector:@selector(setBackgroundEffects:)];
        NSArray<UIVisualEffect *> *bgArr=supportsBg?vev.backgroundEffects:nil;
        BOOL hasBgBlur=navArrayHasBlurGS(bgArr);
        GSUNavMaterial *m=objc_getAssociatedObject(vev,&navMaterialKey);
        if(hasDirectBlur || hasBgBlur){
            if(!m){
                m=[GSUNavMaterial new];
                m.owner=bar;m.view=vev;m.host=vev;
                objc_setAssociatedObject(vev,&navMaterialKey,m,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [state.materials addObject:m];
            }
            if(hasBgBlur){m.usedBgEffects=YES;m.originalBgEffects=bgArr;}
            else{m.usedBgEffects=NO;m.originalEffect=vev.effect;}
            m.active=YES;
            BOOL prev=gNavBypassVevHook;gNavBypassVevHook=YES;
            [UIView performWithoutAnimation:^{
                if(m.usedBgEffects && supportsBg && vev.backgroundEffects.count)vev.backgroundEffects=@[];
                if(vev.effect)vev.effect=nil;
            }];
            gNavBypassVevHook=prev;
            gsSyncBarBgVevPlatterGS(vev,m);
        }else if(m){
            gsSyncBarBgVevPlatterGS(vev,m);
        }
        return;
    }
    for(UIView *c in root.subviews)applyBarBgVevsGS(c,bar,state,depth-1);
}
// Suppress native blur inside a view so GlassPlatter never stacks double blur.
static void suppressNavVevGS(UIView *root,UIView *owner,GSUNavState *state,NSInteger depth){
    if(!root || depth<=0 || gsIsPlatterViewGS(root) || [root isKindOfClass:GSUNavPillsHost.class])return;
    if([root isKindOfClass:UIVisualEffectView.class]){
        UIVisualEffectView *vev=(UIVisualEffectView *)root;
        BOOL hasDirectBlur=[vev.effect isKindOfClass:UIBlurEffect.class];
        BOOL supportsBg=[vev respondsToSelector:@selector(backgroundEffects)] && [vev respondsToSelector:@selector(setBackgroundEffects:)];
        NSArray<UIVisualEffect *> *bgArr=supportsBg?vev.backgroundEffects:nil;
        BOOL hasBgBlur=navArrayHasBlurGS(bgArr);
        if(hasDirectBlur || hasBgBlur){
            GSUNavMaterial *m=objc_getAssociatedObject(vev,&navMaterialKey);
            if(!m){
                m=[GSUNavMaterial new];
                m.owner=owner;m.view=vev;m.host=nil;
                objc_setAssociatedObject(vev,&navMaterialKey,m,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [state.materials addObject:m];
            }
            if(hasBgBlur){m.usedBgEffects=YES;if(!m.originalBgEffects)m.originalBgEffects=bgArr;}
            else if(hasDirectBlur){m.usedBgEffects=NO;if(!m.originalEffect)m.originalEffect=vev.effect;}
            BOOL prev=gNavBypassVevHook;gNavBypassVevHook=YES;
            [UIView performWithoutAnimation:^{
                if(m.usedBgEffects && [vev respondsToSelector:@selector(setBackgroundEffects:)]){
                    if(vev.backgroundEffects.count)vev.backgroundEffects=@[];
                }
                if(vev.effect)vev.effect=nil;
            }];
            gNavBypassVevHook=prev;
        }
        return;
    }
    for(UIView *c in root.subviews)suppressNavVevGS(c,owner,state,depth-1);
}
// Plan 1: Adaptive black/white (labelColor) for navigation & toolbar buttons (text + icons).
static void gsNavApplyLabelColorGS(UIView *v,NSInteger depth){
    if(!v || depth<=0 || gsIsPlatterViewGS(v) || [v isKindOfClass:GSUNavPillsHost.class])return;
    UIColor *fg=UIColor.labelColor;
    BOOL isDisabledCtrl=([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled);
    if(!v.tintColor || ![v.tintColor isEqual:fg])v.tintColor=fg;
    if([v isKindOfClass:UIButton.class]){
        UIButton *b=(UIButton *)v;
        if(![[b titleColorForState:UIControlStateNormal] isEqual:fg])[b setTitleColor:fg forState:UIControlStateNormal];
        if(![[b titleColorForState:UIControlStateHighlighted] isEqual:fg])[b setTitleColor:fg forState:UIControlStateHighlighted];
        if(![[b titleColorForState:UIControlStateSelected] isEqual:fg])[b setTitleColor:fg forState:UIControlStateSelected];
    }else if([v isKindOfClass:UILabel.class]){
        if(!isDisabledCtrl){
            UILabel *l=(UILabel *)v;
            if(!l.textColor || ![l.textColor isEqual:fg])l.textColor=fg;
        }
    }else if([v isKindOfClass:UIImageView.class]){
        UIImageView *iv=(UIImageView *)v;
        if(!iv.tintColor || ![iv.tintColor isEqual:fg])iv.tintColor=fg;
    }
    if(isDisabledCtrl)return;
    for(UIView *c in v.subviews)gsNavApplyLabelColorGS(c,depth-1);
}
static CGFloat gsNavChainOpacityGS(UIView *leaf,UIView *stopAt,BOOL usePresentation){
    CGFloat op=1.0;
    for(UIView *p=leaf;p && p!=stopAt;p=p.superview){
        if(p.hidden)return 0.0;
        CALayer *ly=usePresentation?(p.layer.presentationLayer ?: p.layer):p.layer;
        if(ly.hidden)return 0.0;
        op*=ly.opacity;
        if(op<0.01)return 0.0;
    }
    return op;
}
static CGRect gsNavConvertRectGS(UIView *fromView,CGRect rect,UIView *toView,BOOL usePresentation){
    if(usePresentation){
        CALayer *src=fromView.layer.presentationLayer ?: fromView.layer;
        CALayer *dst=toView.layer.presentationLayer ?: toView.layer;
        if(src && dst){
            CGRect r=[src convertRect:rect toLayer:dst];
            if(navRectGS(r))return r;
        }
    }
    return [fromView convertRect:rect toView:toView];
}
// Compute tight foreground content rect & live maximum content opacity directly in pillsHost space.
static void gsNavContentInHostGS(UIView *v,UIView *bar,UIView *pillsHost,NSInteger depth,BOOL usePresentation,CGRect *box,BOOL *hasLabel,BOOL *hasNativeBg,CGFloat *maxContentAlpha,BOOL *anyAnim){
    if(!v || depth<=0 || v.hidden || gsIsPlatterViewGS(v) || [v isKindOfClass:GSUNavPillsHost.class])return;
    if(v.layer.animationKeys.count>0)*anyAnim=YES;
    if([v isKindOfClass:NSClassFromString(@"_UISystemBackgroundView")] || [v isKindOfClass:UIVisualEffectView.class]){
        *hasNativeBg=YES;return;
    }
    if([v isKindOfClass:UILabel.class]){
        UILabel *l=(UILabel *)v;
        if(l.text.length || l.attributedText.length){
            CGFloat op=gsNavChainOpacityGS(l,bar,usePresentation);
            if(op>*maxContentAlpha)*maxContentAlpha=op;
            CGRect r=gsNavConvertRectGS(l,l.bounds,pillsHost,usePresentation);
            if(navRectGS(r) && r.size.width>1 && r.size.height>1){
                *box=CGRectIsEmpty(*box)?r:CGRectUnion(*box,r);
                *hasLabel=YES;
            }
        }
        return;
    }
    if([v isKindOfClass:UIImageView.class]){
        UIImageView *iv=(UIImageView *)v;
        if(iv.image){
            CGFloat op=gsNavChainOpacityGS(iv,bar,usePresentation);
            if(op>*maxContentAlpha)*maxContentAlpha=op;
            CGRect r=gsNavConvertRectGS(iv,iv.bounds,pillsHost,usePresentation);
            if(navRectGS(r) && r.size.width>1 && r.size.height>1){
                *box=CGRectIsEmpty(*box)?r:CGRectUnion(*box,r);
            }
        }
        return;
    }
    for(UIView *c in v.subviews)gsNavContentInHostGS(c,bar,pillsHost,depth-1,usePresentation,box,hasLabel,hasNativeBg,maxContentAlpha,anyAnim);
}
static CGRect gsNavButtonPlatterRectGS(CGRect contentBox,CGRect barBoundsInTarget,BOOL hasLabel){
    if(!navRectGS(contentBox))return CGRectZero;
    CGFloat minH=36.0;
    CGFloat h=MAX(minH,MIN(40.0,ceil(contentBox.size.height+12.0)));
    CGFloat w;
    if(!hasLabel && contentBox.size.width<=contentBox.size.height+14.0){
        w=h;
    }else{
        w=MAX(h,ceil(contentBox.size.width+22.0));
    }
    CGFloat cx=CGRectGetMidX(contentBox);
    CGFloat cy=CGRectGetMidY(contentBox);
    CGFloat x=round(cx-w*0.5);
    CGFloat y=round(cy-h*0.5);
    if(navRectGS(barBoundsInTarget)){
        CGFloat minX=CGRectGetMinX(barBoundsInTarget)+6.0;
        CGFloat maxX=CGRectGetMaxX(barBoundsInTarget)-6.0;
        if(w>(maxX-minX))w=MAX(h,maxX-minX);
        if(x<minX)x=minX;
        if(x+w>maxX)x=maxX-w;
    }
    return CGRectMake(x,y,w,h);
}
static GSUNavButtonPlatter *ensureNavButtonEntryGS(UIView *btn,GSUNavState *state,BOOL tinted,BOOL inBarHost){
    for(GSUNavButtonPlatter *b in state.buttons){
        if(b.button==btn){
            if(tinted)b.tinted=YES;
            b.inBarHost=inBarHost;
            return b;
        }
    }
    GSUNavButtonPlatter *b=[GSUNavButtonPlatter new];
    b.button=btn;b.tinted=tinted;b.inBarHost=inBarHost;
    [state.buttons addObject:b];
    return b;
}
static void pruneStaleNavPillsGS(UINavigationBar *bar,GSUNavState *state){
    NSMutableIndexSet *dead=[NSMutableIndexSet indexSet];
    [state.buttons enumerateObjectsUsingBlock:^(GSUNavButtonPlatter *b,NSUInteger idx,__unused BOOL *stop){
        if(!b.inBarHost)return;
        UIView *btn=b.button;
        if(!btn || !btn.window || ![btn isDescendantOfView:bar]){
            if(b.pill){[b.pill removeFromSuperview];b.pill=nil;}
            [dead addIndex:idx];
        }else if(btn.hidden || btn.alpha<0.01){
            if(b.pill && b.pill.alpha>0.0)[UIView performWithoutAnimation:^{b.pill.alpha=0.0;}];
        }
    }];
    if(dead.count)[state.buttons removeObjectsAtIndexes:dead];
}
static BOOL updateNavButtonPillLiveGS(GSUNavButtonPlatter *entry,UINavigationBar *bar,GSUNavPillsHost *pillsHost,GSUNavState *state,BOOL usePresentation){
    UIView *btn=entry.button;
    if(!btn || !btn.window || ![btn isDescendantOfView:bar]){
        if(entry.pill){[entry.pill removeFromSuperview];entry.pill=nil;}
        return NO;
    }
    BOOL anyAnim=(btn.layer.animationKeys.count>0);
    // Check live chain opacity from button up to navigation bar.
    CGFloat btnChainAlpha=gsNavChainOpacityGS(btn,bar,usePresentation);
    if(btnChainAlpha<0.02 || !navRectGS(btn.bounds) || btn.bounds.size.width<8 || btn.bounds.size.height<8){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return anyAnim;
    }
    // Locate owning _UINavigationBarContentView to guard against large-title morph spillover.
    UIView *contentView=ancestorGS(btn,NSClassFromString(@"_UINavigationBarContentView"));
    CGRect cvRect=CGRectZero;
    if(contentView){
        if(contentView.layer.animationKeys.count>0)anyAnim=YES;
        cvRect=gsNavConvertRectGS(contentView,contentView.bounds,pillsHost,usePresentation);
    }
    CGRect boxInHost=CGRectZero;BOOL hasLabel=NO,hasNativeBg=NO;CGFloat maxContentAlpha=0.0;
    gsNavContentInHostGS(btn,bar,pillsHost,6,usePresentation,&boxInHost,&hasLabel,&hasNativeBg,&maxContentAlpha,&anyAnim);
    // If foreground text/icons have faded out (e.g. during pop transition), hide pill immediately — no ghost empty capsule!
    CGFloat effAlpha=MIN(btnChainAlpha,maxContentAlpha);
    if(effAlpha<0.04){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return anyAnim;
    }
    CGRect frameInHost=CGRectZero;
    if(hasNativeBg){
        suppressNavVevGS(btn,bar,state,6);
        UIView *sysBg=nil;
        for(UIView *c in btn.subviews){
            if([c isKindOfClass:NSClassFromString(@"_UISystemBackgroundView")]){sysBg=c;break;}
        }
        if(sysBg && navRectGS(sysBg.bounds) && sysBg.bounds.size.width>=16 && sysBg.bounds.size.height>=16){
            GSPlatterRemove(sysBg);
            frameInHost=gsNavConvertRectGS(sysBg,sysBg.bounds,pillsHost,usePresentation);
        }
    }
    if(CGRectIsEmpty(frameInHost)){
        if(CGRectIsEmpty(boxInHost)){
            if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
            return anyAnim;
        }
        frameInHost=gsNavButtonPlatterRectGS(boxInHost,pillsHost.bounds,hasLabel);
    }
    if(!navRectGS(frameInHost) || frameInHost.size.width<16 || frameInHost.size.height<16){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return anyAnim;
    }
    // Guard against large-title morph spillover: if the pill center drops into the large-title
    // area below _UINavigationBarContentView during push/pop, keep it hidden until in the bar row.
    if(navRectGS(cvRect)){
        CGFloat midY=CGRectGetMidY(frameInHost);
        if(midY>CGRectGetMaxY(cvRect)+8.0 || midY<CGRectGetMinY(cvRect)-8.0){
            if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
            return YES;
        }
    }
    CGFloat radius=MIN(frameInHost.size.width,frameInHost.size.height)*0.5;
    if(!entry.pill){
        UIView *glass=(__bridge_transfer UIView *)I27GSCreateNavBarPlatter();
        glass.userInteractionEnabled=NO;
        entry.pill=glass;
    }
    UIView *pill=entry.pill;
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if(pill.superview!=pillsHost){
            [pill removeFromSuperview];
            [pillsHost addSubview:pill];
        }
        if(!CGRectEqualToRect(pill.frame,frameInHost))pill.frame=frameInHost;
        if(fabs(pill.alpha-effAlpha)>0.01)pill.alpha=effAlpha;
        I27GSConfigurePlatter((__bridge void *)pill,radius,24.0,85.0,68.0,55.0);
        [CATransaction commit];
    }];
    return anyAnim;
}
static void applyNavButtonGS(UIView *btn,UINavigationBar *bar,GSUNavState *state){
    if(!btn || !bar)return;
    BOOL isPhotoOverlay=[btn isKindOfClass:NSClassFromString(@"PXCuratedLibraryOverlayButton")];
    if(!isPhotoOverlay)gsNavApplyLabelColorGS(btn,6);
    GSUNavPillsHost *pillsHost=ensureNavPillsHostGS(bar,state);
    if(!pillsHost)return;
    GSUNavButtonPlatter *entry=ensureNavButtonEntryGS(btn,state,!isPhotoOverlay,YES);
    // Remove any legacy in-button platter if ever attached.
    GSPlatterRemove(btn);
    BOOL inTrans=navBarInTransitionGS(bar);
    BOOL anyAnim=updateNavButtonPillLiveGS(entry,bar,pillsHost,state,inTrans);
    if(inTrans || anyAnim)startNavDisplayLinkGS(bar,state,0.55);
}
static void scanNavButtonsGS(UIView *view,UINavigationBar *bar,GSUNavState *state,NSInteger depth){
    if(!view || depth<=0 || view.hidden || gsIsPlatterViewGS(view) || [view isKindOfClass:GSUNavPillsHost.class])return;
    if([view isKindOfClass:NSClassFromString(@"_UIBarBackground")] || [view isKindOfClass:UISearchBar.class] || [view isKindOfClass:UISegmentedControl.class])return;
    if([view isKindOfClass:NSClassFromString(@"_UIButtonBarButton")] ||
       [view isKindOfClass:NSClassFromString(@"PXCuratedLibraryOverlayButton")]){
        applyNavButtonGS(view,bar,state);
        return;
    }
    if([view isKindOfClass:UIButton.class] && [view.superview isKindOfClass:NSClassFromString(@"_UIButtonBarStackView")]){
        applyNavButtonGS(view,bar,state);
        return;
    }
    for(UIView *child in view.subviews)scanNavButtonsGS(child,bar,state,depth-1);
}
static void syncNavTransitionFrameGS(GSUNavState *state){
    UINavigationBar *bar=(UINavigationBar *)state.owner;
    if(!bar || ![bar isKindOfClass:UINavigationBar.class] || !bar.window || !GSOn(@"Navigation")){
        [state stopDisplayLink];
        return;
    }
    GSUNavPillsHost *pillsHost=ensureNavPillsHostGS(bar,state);
    if(!pillsHost){[state stopDisplayLink];return;}
    // Discover any newly inserted buttons inside _UINavigationBarContentView during transition.
    // Leave _UIBarBackground completely native per user preference.
    for(UIView *branch in bar.subviews){
        if([branch isKindOfClass:NSClassFromString(@"_UINavigationBarContentView")]){
            scanNavButtonsGS(branch,bar,state,6);
        }
    }
    __block BOOL anyAnim=navBarInTransitionGS(bar);
    NSMutableIndexSet *dead=[NSMutableIndexSet indexSet];
    [state.buttons enumerateObjectsUsingBlock:^(GSUNavButtonPlatter *b,NSUInteger idx,__unused BOOL *stop){
        if(!b.inBarHost)return;
        UIView *btn=b.button;
        if(!btn || !btn.window || ![btn isDescendantOfView:bar]){
            if(b.pill){[b.pill removeFromSuperview];b.pill=nil;}
            [dead addIndex:idx];
            return;
        }
        if(updateNavButtonPillLiveGS(b,bar,pillsHost,state,YES))anyAnim=YES;
    }];
    if(dead.count)[state.buttons removeObjectsAtIndexes:dead];
    CFTimeInterval now=CACurrentMediaTime();
    if(!anyAnim && now>=state.linkDeadline){
        state.calmFrames++;
        if(state.calmFrames>=3){
            // One final model-layer settle pass so frames are exact after animation ends.
            for(GSUNavButtonPlatter *b in state.buttons){
                if(b.inBarHost && b.button)updateNavButtonPillLiveGS(b,bar,pillsHost,state,NO);
            }
            [state stopDisplayLink];
        }
    }else{
        state.calmFrames=0;
    }
}
static void navTransitionKickGS(UIView *view){
    if(!view || !GSOn(@"Navigation"))return;
    UINavigationBar *bar=(UINavigationBar *)ancestorGS(view,UINavigationBar.class);
    if(!bar || !bar.window)return;
    GSUNavState *state=ensureNavStateGS(bar);
    startNavDisplayLinkGS(bar,state,0.55);
}
static void navButtonWillMoveGS(UIView *btn,UIView *newSuperview){
    if(!btn || newSuperview)return;
    UINavigationBar *bar=(UINavigationBar *)ancestorGS(btn,UINavigationBar.class);
    if(!bar)return;
    GSUNavState *state=objc_getAssociatedObject(bar,&navStateKey);
    if(!state)return;
    NSMutableIndexSet *dead=[NSMutableIndexSet indexSet];
    [state.buttons enumerateObjectsUsingBlock:^(GSUNavButtonPlatter *b,NSUInteger idx,__unused BOOL *stop){
        if(b.button==btn){
            if(b.pill){[b.pill removeFromSuperview];b.pill=nil;}
            [dead addIndex:idx];
        }
    }];
    if(dead.count)[state.buttons removeObjectsAtIndexes:dead];
    if(bar.window && GSOn(@"Navigation"))startNavDisplayLinkGS(bar,state,0.45);
}
static void navButtonStateChangedGS(UIView *btn){
    if(!btn || !GSOn(@"Navigation"))return;
    UINavigationBar *bar=(UINavigationBar *)ancestorGS(btn,UINavigationBar.class);
    if(bar && bar.window){
        GSUNavState *state=objc_getAssociatedObject(bar,&navStateKey);
        if(!state || !state.pillsHost)return;
        for(GSUNavButtonPlatter *b in state.buttons){
            if(b.button==btn && b.inBarHost){
                BOOL anyAnim=updateNavButtonPillLiveGS(b,bar,state.pillsHost,state,navBarInTransitionGS(bar));
                if(anyAnim || navBarInTransitionGS(bar))startNavDisplayLinkGS(bar,state,0.45);
                return;
            }
        }
        return;
    }
    UIToolbar *tb=(UIToolbar *)ancestorGS(btn,UIToolbar.class);
    if(tb && tb.window)toolbarGS(tb);
}
static void renderPhotoNavGS(UIView *button){
    if(![button isKindOfClass:NSClassFromString(@"PXCuratedLibraryOverlayButton")])return;
    if(!GSOn(@"Navigation")){restoreNavGS(button);return;}
    if(!button.window || !navRectGS(button.bounds))return;
    if(!gsCircuitCheckGS(button,&navBreakerKey,180,1.0,@"nav-photo"))return;
    GSUNavState *state=ensureNavStateGS(button);
    suppressNavVevGS(button,button,state,6);
    UIView *sysBg=nil;
    for(UIView *c in button.subviews){
        if([c isKindOfClass:NSClassFromString(@"_UISystemBackgroundView")]){sysBg=c;break;}
    }
    UIView *host=sysBg ?: button;
    if(navRectGS(host.bounds) && host.bounds.size.width>=16 && host.bounds.size.height>=16){
        CGFloat r=MIN(host.bounds.size.width,host.bounds.size.height)*0.5;
        if(host.clipsToBounds)host.clipsToBounds=NO;
        if(!objc_getAssociatedObject(host,&gsPlatterKey)){
            UIView *glass=(__bridge_transfer UIView *)I27GSCreateNavBarPlatter();
            glass.userInteractionEnabled=NO;
            objc_setAssociatedObject(host,&gsPlatterKey,glass,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        GSPlatterApply(host,host.bounds,r,24.0,85.0,68.0,55.0);
        ensureNavButtonEntryGS(host,state,NO,NO);
    }
}
static void renderNavGS(UINavigationBar *bar,UIView *trigger){
    if(!bar)return;
    if(!GSOn(@"Navigation")){restoreNavGS(bar);return;}
    if(!bar.window)return;
    // Never tear down on circuit-break; only pause redundant writes briefly.
    if(!gsCircuitCheckGS(bar,&navBreakerKey,240,1.0,@"nav"))return;
    GSUNavState *state=ensureNavStateGS(bar);
    // Plan 1: Lock bar tintColor so UIKit never flashes system blue on buttons.
    if(!bar.tintColor || ![bar.tintColor isEqual:UIColor.labelColor])bar.tintColor=UIColor.labelColor;
    ensureNavPillsHostGS(bar,state);
    // Directly replace native blur inside _UIBarBackground's UIVisualEffectView so our
    // GlassPlatter inherits native alpha/hidden/frame 100% automatically.
    if(trigger && [trigger isKindOfClass:NSClassFromString(@"_UIBarBackground")]){
        applyBarBgVevsGS(trigger,bar,state,5);
        ensureNavPillsHostGS(bar,state);
        return;
    }
    if(trigger && ([trigger isKindOfClass:NSClassFromString(@"_UIButtonBarButton")] ||
                   [trigger isKindOfClass:NSClassFromString(@"PXCuratedLibraryOverlayButton")])){
        applyNavButtonGS(trigger,bar,state);
        pruneStaleNavPillsGS(bar,state);
        return;
    }
    for(UIView *branch in bar.subviews){
        if([branch isKindOfClass:NSClassFromString(@"_UIBarBackground")]){
            applyBarBgVevsGS(branch,bar,state,5);
        }else if([branch isKindOfClass:NSClassFromString(@"_UINavigationBarContentView")]){
            scanNavButtonsGS(branch,bar,state,6);
        }
    }
    ensureNavPillsHostGS(bar,state);
    pruneStaleNavPillsGS(bar,state);
    if(navBarInTransitionGS(bar))startNavDisplayLinkGS(bar,state,0.55);
}
static void navGS(UIView *view){
    if(!view)return;
    UINavigationBar *bar=(UINavigationBar *)ancestorGS(view,UINavigationBar.class);
    if(bar){
        NSHashTable<UIView *> *owners=navManagedGS();
        if(![owners containsObject:bar])[owners addObject:bar];
        renderNavGS(bar,view==bar?nil:view);
        return;
    }
    UIToolbar *tb=(UIToolbar *)ancestorGS(view,UIToolbar.class);
    if(tb){
        toolbarGS(tb);
        return;
    }
    UIView *photo=ancestorGS(view,NSClassFromString(@"PXCuratedLibraryOverlayButton"));
    if(photo){
        NSHashTable<UIView *> *owners=navManagedGS();
        if(![owners containsObject:photo])[owners addObject:photo];
        renderPhotoNavGS(photo);
    }
}
static BOOL gsIsEligibleToolbarGS(UIToolbar *tb){
    if(!tb || !tb.window || tb.hidden || tb.alpha<0.02)return NO;
    NSString *winCls=NSStringFromClass(tb.window.class);
    if([winCls containsString:@"Keyboard"] || [winCls containsString:@"TextEffects"])return NO;
    if(!navRectGS(tb.bounds) || tb.bounds.size.width<180.0 || tb.bounds.size.height<32.0)return NO;
    CGRect inWin=[tb convertRect:tb.bounds toView:tb.window];
    if(!navRectGS(inWin) || CGRectGetMidY(inWin)<CGRectGetMidY(tb.window.bounds))return NO;
    return YES;
}
static GSUNavPillsHost *ensureToolbarPillsHostGS(UIToolbar *tb,GSUNavState *state){
    if(!tb || !state)return nil;
    GSUNavPillsHost *host=state.pillsHost;
    if(!host){
        host=[[GSUNavPillsHost alloc] initWithFrame:tb.bounds];
        host.backgroundColor=UIColor.clearColor;
        host.userInteractionEnabled=NO;
        host.clipsToBounds=NO;
        host.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        state.pillsHost=host;
    }
    UIView *barBg=nil,*contentView=nil;
    for(UIView *sub in tb.subviews){
        if(!barBg && [sub isKindOfClass:NSClassFromString(@"_UIBarBackground")])barBg=sub;
        if(!contentView && [sub isKindOfClass:NSClassFromString(@"_UIToolbarContentView")])contentView=sub;
    }
    [UIView performWithoutAnimation:^{
        if(!CGRectEqualToRect(host.frame,tb.bounds))host.frame=tb.bounds;
        if(host.superview!=tb){
            [host removeFromSuperview];
            if(contentView)[tb insertSubview:host belowSubview:contentView];
            else if(barBg)[tb insertSubview:host aboveSubview:barBg];
            else [tb insertSubview:host atIndex:0];
        }else{
            NSUInteger hIdx=[tb.subviews indexOfObjectIdenticalTo:host];
            NSUInteger bgIdx=barBg?[tb.subviews indexOfObjectIdenticalTo:barBg]:NSNotFound;
            NSUInteger cvIdx=contentView?[tb.subviews indexOfObjectIdenticalTo:contentView]:NSNotFound;
            if(cvIdx!=NSNotFound && hIdx>cvIdx){
                [tb insertSubview:host belowSubview:contentView];
            }else if(bgIdx!=NSNotFound && hIdx<bgIdx){
                [tb insertSubview:host aboveSubview:barBg];
            }
        }
    }];
    return host;
}
static BOOL gsToolbarButtonEnabledGS(UIView *btn,NSInteger depth){
    if(!btn || depth<=0)return YES;
    if([btn isKindOfClass:UIControl.class] && !((UIControl *)btn).enabled)return NO;
    for(UIView *c in btn.subviews){
        if([c isKindOfClass:UIControl.class] && !((UIControl *)c).enabled)return NO;
    }
    return YES;
}
static BOOL gsToolbarButtonHasImageGS(UIView *v,NSInteger depth){
    if(!v || depth<=0 || v.hidden || gsIsPlatterViewGS(v))return NO;
    if([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image)return YES;
    for(UIView *c in v.subviews)if(gsToolbarButtonHasImageGS(c,depth-1))return YES;
    return NO;
}
static BOOL gsIsInteractiveToolbarButtonGS(UIView *btn){
    if(!btn || btn.hidden || btn.alpha<0.02)return NO;
    if(gsToolbarButtonHasImageGS(btn,5))return YES;
    if(!btn.userInteractionEnabled)return NO;
    if([btn isKindOfClass:UIControl.class])return YES;
    for(UIView *c in btn.subviews){
        if([c isKindOfClass:UIControl.class] && c.userInteractionEnabled)return YES;
    }
    return NO;
}
static BOOL gsToolbarHasControlDescendantGS(UIView *v,NSInteger depth){
    if(!v || depth<=0 || v.hidden || gsIsPlatterViewGS(v))return NO;
    for(UIView *c in v.subviews){
        if([c isKindOfClass:UIControl.class] || [c isKindOfClass:NSClassFromString(@"_UIButtonBarButton")])return YES;
        if(gsToolbarHasControlDescendantGS(c,depth-1))return YES;
    }
    return NO;
}
static void updateToolbarButtonPillGS(GSUNavButtonPlatter *entry,UIToolbar *tb,GSUNavPillsHost *pillsHost,GSUNavState *state){
    UIView *btn=entry.button;
    if(!btn || !btn.window || ![btn isDescendantOfView:tb]){
        if(entry.pill){[entry.pill removeFromSuperview];entry.pill=nil;}
        return;
    }
    gsNavApplyLabelColorGS(btn,6);
    CGFloat btnChainAlpha=gsNavChainOpacityGS(btn,tb,NO);
    if(btnChainAlpha<0.02 || !navRectGS(btn.bounds) || btn.bounds.size.width<8 || btn.bounds.size.height<8){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return;
    }
    CGRect boxInHost=CGRectZero;BOOL hasLabel=NO,hasNativeBg=NO,anyAnim=NO;CGFloat maxContentAlpha=0.0;
    gsNavContentInHostGS(btn,tb,pillsHost,6,NO,&boxInHost,&hasLabel,&hasNativeBg,&maxContentAlpha,&anyAnim);
    BOOL enabled=gsToolbarButtonEnabledGS(btn,4);
    CGFloat effAlpha=enabled?MIN(btnChainAlpha,maxContentAlpha):btnChainAlpha;
    if(effAlpha<0.04 || maxContentAlpha<0.02 || CGRectIsEmpty(boxInHost)){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return;
    }
    if(hasNativeBg)suppressNavVevGS(btn,tb,state,6);
    CGRect frameInHost=gsNavButtonPlatterRectGS(boxInHost,pillsHost.bounds,hasLabel);
    CGRect btnInHost=[btn convertRect:btn.bounds toView:pillsHost];
    if(navRectGS(btnInHost) && btnInHost.size.width>=28.0){
        CGFloat pad=hasLabel?20.0:8.0;
        CGFloat maxW=MAX(36.0,btnInHost.size.width+pad);
        if(frameInHost.size.width>maxW){
            CGFloat cx=CGRectGetMidX(frameInHost);
            frameInHost.size.width=maxW;
            frameInHost.origin.x=round(cx-maxW*0.5);
            CGFloat minX=CGRectGetMinX(pillsHost.bounds)+6.0;
            CGFloat maxX=CGRectGetMaxX(pillsHost.bounds)-6.0;
            if(frameInHost.origin.x<minX)frameInHost.origin.x=minX;
            if(CGRectGetMaxX(frameInHost)>maxX)frameInHost.origin.x=maxX-frameInHost.size.width;
        }
    }
    if(!navRectGS(frameInHost) || frameInHost.size.width<16 || frameInHost.size.height<16){
        if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
        return;
    }
    CGFloat radius=MIN(frameInHost.size.width,frameInHost.size.height)*0.5;
    if(!entry.pill){
        UIView *glass=(__bridge_transfer UIView *)I27GSCreateNavBarPlatter();
        glass.userInteractionEnabled=NO;
        entry.pill=glass;
    }
    UIView *pill=entry.pill;
    [UIView performWithoutAnimation:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if(pill.superview!=pillsHost){
            [pill removeFromSuperview];
            [pillsHost addSubview:pill];
        }
        if(!CGRectEqualToRect(pill.frame,frameInHost))pill.frame=frameInHost;
        if(fabs(pill.alpha-effAlpha)>0.01)pill.alpha=effAlpha;
        I27GSConfigurePlatter((__bridge void *)pill,radius,24.0,85.0,68.0,55.0);
        [CATransaction commit];
    }];
}
static void scanToolbarButtonsGS(UIView *view,UIToolbar *tb,GSUNavPillsHost *pillsHost,GSUNavState *state,NSInteger depth){
    if(!view || depth<=0 || view.hidden || gsIsPlatterViewGS(view) || [view isKindOfClass:GSUNavPillsHost.class])return;
    if([view isKindOfClass:NSClassFromString(@"_UIBarBackground")] || [view isKindOfClass:UISearchBar.class] ||
       [view isKindOfClass:UISegmentedControl.class] || [view isKindOfClass:UISlider.class] ||
       [view isKindOfClass:UISwitch.class] || [view isKindOfClass:UITextField.class] ||
       [view isKindOfClass:UIPageControl.class])return;
    if([view isKindOfClass:NSClassFromString(@"_UIButtonBarButton")]){
        if(gsIsInteractiveToolbarButtonGS(view)){
            GSUNavButtonPlatter *entry=ensureNavButtonEntryGS(view,state,YES,YES);
            GSPlatterRemove(view);
            updateToolbarButtonPillGS(entry,tb,pillsHost,state);
        }
        return;
    }
    if([view isKindOfClass:UIControl.class]){
        if(gsIsInteractiveToolbarButtonGS(view)){
            GSUNavButtonPlatter *entry=ensureNavButtonEntryGS(view,state,YES,YES);
            GSPlatterRemove(view);
            updateToolbarButtonPillGS(entry,tb,pillsHost,state);
        }
        return;
    }
    if([view.superview isKindOfClass:NSClassFromString(@"_UIButtonBarStackView")] &&
       ![view isKindOfClass:NSClassFromString(@"_UIButtonBarStackView")]){
        if(!gsToolbarHasControlDescendantGS(view,5) && view.userInteractionEnabled && gsToolbarButtonHasImageGS(view,5)){
            GSUNavButtonPlatter *entry=ensureNavButtonEntryGS(view,state,YES,YES);
            GSPlatterRemove(view);
            updateToolbarButtonPillGS(entry,tb,pillsHost,state);
            return;
        }
    }
    for(UIView *child in view.subviews)scanToolbarButtonsGS(child,tb,pillsHost,state,depth-1);
}
static void pruneStaleToolbarPillsGS(UIToolbar *tb,GSUNavState *state){
    NSMutableIndexSet *dead=[NSMutableIndexSet indexSet];
    [state.buttons enumerateObjectsUsingBlock:^(GSUNavButtonPlatter *b,NSUInteger idx,__unused BOOL *stop){
        if(!b.inBarHost)return;
        UIView *btn=b.button;
        if(!btn || !btn.window || ![btn isDescendantOfView:tb]){
            if(b.pill){[b.pill removeFromSuperview];b.pill=nil;}
            [dead addIndex:idx];
        }else if(btn.hidden || btn.alpha<0.01){
            if(b.pill && b.pill.alpha>0.0)[UIView performWithoutAnimation:^{b.pill.alpha=0.0;}];
        }
    }];
    if(dead.count)[state.buttons removeObjectsAtIndexes:dead];
}
static void toolbarGS(UIView *view){
    if(!view)return;
    UIToolbar *tb=(UIToolbar *)ancestorGS(view,UIToolbar.class);
    if(!tb)return;
    if(!GSOn(@"Navigation")){restoreNavGS(tb);return;}
    if(!gsIsEligibleToolbarGS(tb))return;
    if(!gsCircuitCheckGS(tb,&navBreakerKey,240,1.0,@"toolbar"))return;
    NSHashTable<UIView *> *owners=navManagedGS();
    if(![owners containsObject:tb])[owners addObject:tb];
    GSUNavState *state=ensureNavStateGS(tb);
    // Adaptive black/white tint for toolbar buttons to match navigation bar.
    if(!tb.tintColor || ![tb.tintColor isEqual:UIColor.labelColor])tb.tintColor=UIColor.labelColor;
    // Plan A: floating independent glass buttons — hide full-width native toolbar background bar.
    for(UIView *sub in tb.subviews){
        if([sub isKindOfClass:NSClassFromString(@"_UIBarBackground")] && sub.alpha>0.01){
            [UIView performWithoutAnimation:^{sub.alpha=0.0;}];
        }
    }
    GSUNavPillsHost *pillsHost=ensureToolbarPillsHostGS(tb,state);
    if(!pillsHost)return;
    for(UIView *branch in tb.subviews){
        if([branch isKindOfClass:NSClassFromString(@"_UIToolbarContentView")]){
            scanToolbarButtonsGS(branch,tb,pillsHost,state,7);
        }
    }
    pruneStaleToolbarPillsGS(tb,state);
    if(!state.toolbarSettleQueued){
        state.toolbarSettleQueued=YES;
        __weak UIToolbar *weakTB=tb;
        __weak GSUNavState *weakState=state;
        dispatch_async(dispatch_get_main_queue(),^{
            GSUNavState *st=weakState;
            UIToolbar *t=weakTB;
            if(st)st.toolbarSettleQueued=NO;
            if(!t || !t.window || !GSOn(@"Navigation"))return;
            if(!gsIsEligibleToolbarGS(t))return;
            GSUNavPillsHost *ph=ensureToolbarPillsHostGS(t,st);
            if(!ph)return;
            for(UIView *br in t.subviews){
                if([br isKindOfClass:NSClassFromString(@"_UIToolbarContentView")]){
                    scanToolbarButtonsGS(br,t,ph,st,7);
                }
            }
            pruneStaleToolbarPillsGS(t,st);
        });
    }
}
