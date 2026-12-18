// Safari (com.apple.mobilesafari) iOS 27 three-piece floating bottom bar & TabOverviewToolbar:
// 1. In normal portrait browsing mode inside SFCapsuleCollectionView:
//    - Hide _toolbarBackdropView, _bottomSeparator, and the 6-button BrowserToolbar (alpha = 0, userInteractionEnabled = NO).
//    - Place left (< Back) & right (Tabs, long-press menu for Forward/Share/Bookmarks/More) 44x44 circular GlassPlatter buttons.
//    - Resize & align active SFCapsuleView between them at the bottom row, suppress its native white backgroundView/shadowView, and apply GlassPlatter.
// 2. During keyboard focus, minimization, landscape, or Tab Overview:
//    - Hide the left/right circular buttons and let SFCapsuleView keep its native frame (still with GlassPlatter).
// 3. In TabOverviewToolbar:
//    - Hide _background & _toolbarSeparator, force adaptive UIColor.labelColor, and apply GlassPlatter pills to visible BarButtons.

static char safariStateKey,safariBreakerKey,safariAlphaLockKey;
static void gsSafariCapsuleLayoutGS(UIView *cv);
static void gsSafariTabOverviewToolbarGS(UIView *tb);

static BOOL gsSafariIsAlphaLockedGS(UIView *v){
    return v && [objc_getAssociatedObject(v,&safariAlphaLockKey) boolValue];
}
static void gsSafariLockAlphaGS(UIView *v,BOOL lock){
    if(!v)return;
    objc_setAssociatedObject(v,&safariAlphaLockKey,lock?@YES:nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if(lock){
        Class cls=[v class];
        static char safariAlphaHooksKey;
        NSMutableSet *keys=objc_getAssociatedObject(cls,&safariAlphaHooksKey);
        if(!keys){keys=[NSMutableSet set];objc_setAssociatedObject(cls,&safariAlphaHooksKey,keys,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        if(![keys containsObject:@"safariSetAlpha:"]){
            SEL sel=@selector(setAlpha:);
            Method m=class_getInstanceMethod(cls,sel);
            if(m){
                [keys addObject:@"safariSetAlpha:"];
                IMP orig=method_getImplementation(m);
                IMP next=imp_implementationWithBlock(^(UIView *selfV,CGFloat alpha){
                    CGFloat out=gsSafariIsAlphaLockedGS(selfV)?0.0:alpha;
                    ((void(*)(id,SEL,CGFloat))orig)(selfV,sel,out);
                });
                class_replaceMethod(cls,sel,next,method_getTypeEncoding(m));
            }
        }
        if(v.alpha>0.01)v.alpha=0.0;
    }else{
        if(v.alpha<0.99)v.alpha=1.0;
    }
}

static id gsSafariIvarGS(id obj,const char *name){
    if(!obj || !name)return nil;
    Ivar iv=class_getInstanceVariable([obj class],name);
    if(!iv)return nil;
    return object_getIvar(obj,iv);
}
static NSHashTable<UIView *> *safariManagedGS(void){
    static NSHashTable<UIView *> *owners;static dispatch_once_t once;
    dispatch_once(&once,^{owners=[NSHashTable weakObjectsHashTable];});
    return owners;
}

@interface GSSafariBarHost : UIView
@end
@implementation GSSafariBarHost
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:point withEvent:event];
    return (hit==self)?nil:hit;
}
@end

@interface GSSafariCapsuleState : NSObject
@property(nonatomic,weak) UIView *collectionView;
@property(nonatomic,strong) GSSafariBarHost *barHost;
@property(nonatomic,strong) UIButton *leftButton;
@property(nonatomic,strong) UIButton *rightButton;
@property(nonatomic,weak) UIView *leftSource;
@property(nonatomic,weak) UIView *rightSource;
@property(nonatomic,weak) UIBarButtonItem *leftItem;
@property(nonatomic,weak) UIBarButtonItem *rightItem;
@property(nonatomic,copy) NSArray<UIBarButtonItem *> *extraItems;
@property(nonatomic,copy) NSArray<UIView *> *extraSources;
@property(nonatomic,copy) NSString *menuSignature;
@property(nonatomic) BOOL adjusting;
@end

@implementation GSSafariCapsuleState
- (void)dealloc {
    GSSafariBarHost *bh=_barHost;
    _barHost=nil;
    void (^cleanup)(void)=^{
        if(bh)[bh removeFromSuperview];
    };
    if(NSThread.isMainThread)cleanup();
    else if(bh)dispatch_async(dispatch_get_main_queue(),cleanup);
}
@end

static void gsSafariSettingsChangedGS(void){
    for(UIView *v in safariManagedGS().allObjects){
        if([v isKindOfClass:NSClassFromString(@"TabOverviewToolbar")])gsSafariTabOverviewToolbarGS(v);
        else gsSafariCapsuleLayoutGS(v);
    }
}
static UIControl *gsSafariFindControlGS(UIView *v,NSInteger depth){
    if(!v || depth<=0)return nil;
    if([v isKindOfClass:UIControl.class] && ((UIControl *)v).allTargets.count>0)return (UIControl *)v;
    for(UIView *c in v.subviews){
        UIControl *found=gsSafariFindControlGS(c,depth-1);
        if(found)return found;
    }
    return nil;
}
static UIView *gsSafariSelectedCapsuleViewGS(UIView *cv){
    if(!cv || ![cv respondsToSelector:@selector(selectedItemIndex)] || ![cv respondsToSelector:@selector(viewForItemAtIndex:)])return nil;
    unsigned long long count=[cv respondsToSelector:@selector(numberOfItems)]?((unsigned long long(*)(id,SEL))objc_msgSend)(cv,@selector(numberOfItems)):0;
    long long idx=((long long(*)(id,SEL))objc_msgSend)(cv,@selector(selectedItemIndex));
    if(idx<0 || (unsigned long long)idx>=count || idx>=1024)return nil;
    return ((UIView *(*)(id,SEL,long long))objc_msgSend)(cv,@selector(viewForItemAtIndex:),idx);
}
static UIView *gsSafariHitTestGS(UIView *cv,CGPoint point,UIEvent *event){
    if(!cv || !GSOn(@"Navigation"))return nil;
    GSSafariCapsuleState *state=objc_getAssociatedObject(cv,&safariStateKey);
    if(!state || !state.barHost || !state.barHost.window || state.barHost.hidden || state.barHost.alpha<=0.1)return nil;
    CGPoint p=[cv convertPoint:point toView:state.barHost];
    UIView *hit=[state.barHost hitTest:p withEvent:event];
    if(hit)return hit;
    UIView *cap=gsSafariSelectedCapsuleViewGS(cv);
    if(cap && cap.window && !cap.hidden && cap.alpha>0.1){
        CGPoint cp=[cv convertPoint:point toView:cap];
        UIView *capHit=[cap hitTest:cp withEvent:event];
        if(capHit)return capHit;
    }
    return nil;
}
static CGRect gsSafariSelectedCapsuleFrameGS(UIView *cv,CGRect origFrame){
    if(!cv || !GSOn(@"Navigation"))return origFrame;
    GSSafariCapsuleState *state=objc_getAssociatedObject(cv,&safariStateKey);
    if(!state || !state.barHost || !state.barHost.window || state.barHost.hidden || state.barHost.alpha<=0.1)return origFrame;
    UIView *cap=gsSafariSelectedCapsuleViewGS(cv);
    if(cap && cap.window && !cap.hidden && cap.alpha>0.1 && navRectGS(cap.frame))return cap.frame;
    return origFrame;
}
static UIView *gsSafariHitTestCapsuleFrameGS(UIView *cv,CGPoint point){
    if(!cv || !GSOn(@"Navigation"))return nil;
    GSSafariCapsuleState *state=objc_getAssociatedObject(cv,&safariStateKey);
    if(!state || !state.barHost || !state.barHost.window || state.barHost.hidden || state.barHost.alpha<=0.1)return nil;
    UIView *cap=gsSafariSelectedCapsuleViewGS(cv);
    if(cap && cap.window && !cap.hidden && cap.alpha>0.1 && CGRectContainsPoint(cap.frame,point))return cap;
    return nil;
}
static BOOL gsSafariShouldIgnoreTouchGS(UIView *cv,UITouch *touch){
    if(!cv || !touch || !GSOn(@"Navigation"))return NO;
    GSSafariCapsuleState *state=objc_getAssociatedObject(cv,&safariStateKey);
    if(!state || !state.barHost || state.barHost.alpha<0.1)return NO;
    return touch.view && [touch.view isDescendantOfView:state.barHost];
}
static void gsSafariTriggerActionGS(UIView *srcView,UIBarButtonItem *item){
    UIControl *ctrl=gsSafariFindControlGS(srcView,4);
    if(ctrl){
        [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    if(item){
        if(item.target && item.action){
            [UIApplication.sharedApplication sendAction:item.action to:item.target from:(id)item forEvent:nil];
            return;
        }
        if([item respondsToSelector:@selector(primaryAction)] && item.primaryAction){
            UIAction *pa=item.primaryAction;
            if([pa respondsToSelector:@selector(performWithSender:target:)]){
                ((void(*)(id,SEL,id,id))objc_msgSend)(pa,@selector(performWithSender:target:),srcView ?: (id)item,nil);
            }
            return;
        }
    }
}
static BOOL gsSafariViewEnabledGS(UIView *v,UIBarButtonItem *item){
    if(item && !item.enabled)return NO;
    if([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled)return NO;
    for(UIView *c in v.subviews){
        if([c isKindOfClass:UIControl.class] && !((UIControl *)c).enabled)return NO;
    }
    return YES;
}
static void gsSafariCollectToolbarButtonsGS(UIToolbar *tb,NSMutableArray<UIView *> *outBtns){
    if(!tb || ![tb isKindOfClass:UIToolbar.class])return;
    UIView *content=nil;
    for(UIView *s in tb.subviews){
        if([s isKindOfClass:NSClassFromString(@"_UIToolbarContentView")]){content=s;break;}
    }
    if(!content)return;
    NSMutableArray<UIView *> *raw=[NSMutableArray array];
    for(UIView *s in content.subviews){
        if([s isKindOfClass:NSClassFromString(@"_UIButtonBarStackView")]){
            for(UIView *c in s.subviews){
                if(!c.hidden && c.bounds.size.width>=12 && c.bounds.size.height>=12)[raw addObject:c];
            }
        }else if(([s isKindOfClass:NSClassFromString(@"_UIButtonBarButton")] || [s isKindOfClass:UIControl.class]) &&
                 !s.hidden && s.bounds.size.width>=12 && s.bounds.size.height>=12){
            [raw addObject:s];
        }
    }
    [raw sortUsingComparator:^NSComparisonResult(UIView *a,UIView *b){
        CGFloat ax=[a convertRect:a.bounds toView:tb].origin.x;
        CGFloat bx=[b convertRect:b.bounds toView:tb].origin.x;
        if(ax<bx)return NSOrderedAscending;
        if(ax>bx)return NSOrderedDescending;
        return NSOrderedSame;
    }];
    [outBtns addObjectsFromArray:raw];
}
static void gsSafariCollectToolbarItemsGS(UIToolbar *tb,NSMutableArray<UIBarButtonItem *> *outItems){
    if(!tb || ![tb isKindOfClass:UIToolbar.class])return;
    NSArray<UIBarButtonItem *> *items=[tb respondsToSelector:@selector(items)]?tb.items:nil;
    if(!items.count && [tb respondsToSelector:@selector(replacementToolbar)]){
        UIToolbar *rep=((UIToolbar *(*)(id,SEL))objc_msgSend)(tb,@selector(replacementToolbar));
        if(rep && [rep respondsToSelector:@selector(items)])items=rep.items;
    }
    for(UIBarButtonItem *it in items){
        if([it respondsToSelector:@selector(isSystemItem)] && ((BOOL(*)(id,SEL))objc_msgSend)(it,@selector(isSystemItem))){
            if([it respondsToSelector:@selector(systemItem)]){
                NSInteger sys=((NSInteger(*)(id,SEL))objc_msgSend)(it,@selector(systemItem));
                if(sys==UIBarButtonSystemItemFlexibleSpace || sys==UIBarButtonSystemItemFixedSpace)continue;
            }
        }
        if(it.title.length || it.image || it.customView || it.target || it.primaryAction || it.menu){
            [outItems addObject:it];
        }
    }
}
static UIButton *gsSafariMakeCircleButtonGS(NSString *symbolName,void (^onTap)(void)){
    UIButton *btn=[UIButton buttonWithType:UIButtonTypeCustom];
    btn.clipsToBounds=NO;
    btn.tintColor=UIColor.labelColor;
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightMedium];
    UIImage *img=[[UIImage systemImageNamed:symbolName withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [btn setImage:img forState:UIControlStateNormal];
    [btn addAction:[UIAction actionWithHandler:^(__unused UIAction *action){
        if(onTap)onTap();
    }] forControlEvents:UIControlEventTouchUpInside];
    return btn;
}
static void gsSafariUpdateCircleButtonGS(UIButton *btn,BOOL visible,BOOL enabled,CGRect frame){
    if(!btn)return;
    [UIView performWithoutAnimation:^{
        btn.userInteractionEnabled=visible;
        btn.alpha=visible?1.0:0.0;
        btn.enabled=enabled;
        btn.tintColor=enabled?UIColor.labelColor:[UIColor.labelColor colorWithAlphaComponent:0.5];
        if(btn.imageView)btn.imageView.alpha=1.0;
        if(visible && navRectGS(frame)){
            if(!CGRectEqualToRect(btn.frame,frame))btn.frame=frame;
            CGFloat r=MIN(btn.bounds.size.width,btn.bounds.size.height)*0.5;
            GSPlatterApply(btn,btn.bounds,r,24.0,85.0,68.0,55.0);
            if(btn.imageView)[btn bringSubviewToFront:btn.imageView];
        }else{
            GSPlatterRemove(btn);
        }
    }];
}
static void gsSafariStyleCapsuleViewGS(UIView *capsuleView,BOOL active){
    if(!capsuleView)return;
    UIView *bgView=[capsuleView respondsToSelector:@selector(backgroundView)]?((UIView *(*)(id,SEL))objc_msgSend)(capsuleView,@selector(backgroundView)):nil;
    UIView *shView=[capsuleView respondsToSelector:@selector(shadowView)]?((UIView *(*)(id,SEL))objc_msgSend)(capsuleView,@selector(shadowView)):nil;
    UIView *contentCont=[capsuleView respondsToSelector:@selector(contentContainer)]?((UIView *(*)(id,SEL))objc_msgSend)(capsuleView,@selector(contentContainer)):nil;
    [UIView performWithoutAnimation:^{
        if(active){
            gsSafariLockAlphaGS(bgView,YES);
            gsSafariLockAlphaGS(shView,YES);
            if(navRectGS(capsuleView.bounds) && capsuleView.bounds.size.width>=40 && capsuleView.bounds.size.height>=24){
                CGFloat r=MIN(22.0,capsuleView.bounds.size.height*0.5);
                if([capsuleView respondsToSelector:@selector(setBackgroundCornerRadius:)]){
                    ((void(*)(id,SEL,double))objc_msgSend)(capsuleView,@selector(setBackgroundCornerRadius:),r);
                }
                capsuleView.layer.cornerRadius=r;
                capsuleView.layer.cornerCurve=kCACornerCurveContinuous;
                capsuleView.layer.shadowOpacity=0.0;
                capsuleView.clipsToBounds=NO;
                GSPlatterApply(capsuleView,capsuleView.bounds,r,24.0,85.0,68.0,55.0);
                if(contentCont && contentCont.superview==capsuleView)[capsuleView bringSubviewToFront:contentCont];
            }
        }else{
            gsSafariLockAlphaGS(bgView,NO);
            gsSafariLockAlphaGS(shView,NO);
            capsuleView.layer.cornerRadius=0.0;
            GSPlatterRemove(capsuleView);
        }
    }];
}
static void gsSafariRestoreCapsuleGS(UIView *cv,GSSafariCapsuleState *state){
    UIView *backdrop=gsSafariIvarGS(cv,"_toolbarBackdropView");
    UIView *sep=gsSafariIvarGS(cv,"_bottomSeparator");
    UIView *tb=[cv respondsToSelector:@selector(toolbar)]?((UIView *(*)(id,SEL))objc_msgSend)(cv,@selector(toolbar)):nil;
    [UIView performWithoutAnimation:^{
        gsSafariLockAlphaGS(backdrop,NO);
        gsSafariLockAlphaGS(sep,NO);
        if(tb){tb.alpha=1.0;tb.userInteractionEnabled=YES;}
        if(state.barHost)state.barHost.alpha=0.0;
    }];
    UIView *cap=gsSafariSelectedCapsuleViewGS(cv);
    if(cap)gsSafariStyleCapsuleViewGS(cap,NO);
}
static void gsSafariRebuildMenusGS(GSSafariCapsuleState *state){
    if(!state.rightButton)return;
    NSArray<NSString *> *fallbackTitles=@[@"前进",@"分享",@"书签",@"更多"];
    NSArray<NSString *> *fallbackIcons=@[@"chevron.forward",@"square.and.arrow.up",@"book",@"ellipsis.circle"];
    NSMutableString *sig=[NSMutableString string];
    NSMutableArray<UIAction *> *actions=[NSMutableArray array];
    NSUInteger count=MAX(state.extraItems.count,state.extraSources.count);
    for(NSUInteger i=0;i<count;i++){
        UIBarButtonItem *item=(i<state.extraItems.count)?state.extraItems[i]:nil;
        UIView *src=(i<state.extraSources.count)?state.extraSources[i]:nil;
        NSString *title=item.title.length?item.title:(i<fallbackTitles.count?fallbackTitles[i]:@"操作");
        UIImage *img=item.image ?: (i<fallbackIcons.count?[UIImage systemImageNamed:fallbackIcons[i]]:nil);
        BOOL enabled=gsSafariViewEnabledGS(src,item);
        [sig appendFormat:@"%@:%d|",title,enabled?1:0];
        UIAction *act=[UIAction actionWithTitle:title image:img identifier:nil handler:^(__unused UIAction *a){
            gsSafariTriggerActionGS(src,item);
        }];
        if(!enabled)act.attributes=UIMenuElementAttributesDisabled;
        [actions addObject:act];
    }
    if(![sig isEqualToString:state.menuSignature ?: @""]){
        state.menuSignature=[sig copy];
        state.rightButton.menu=actions.count?[UIMenu menuWithTitle:@"" children:actions]:nil;
        state.rightButton.showsMenuAsPrimaryAction=NO;
    }
    if(state.leftButton && state.leftButton.menu!=state.leftItem.menu){
        state.leftButton.menu=state.leftItem.menu;
        state.leftButton.showsMenuAsPrimaryAction=NO;
    }
}
static void gsSafariCapsuleLayoutGS(UIView *cv){
    if(!cv || !cv.window)return;
    GSSafariCapsuleState *state=objc_getAssociatedObject(cv,&safariStateKey);
    if(state && state.adjusting)return;
    if(!GSOn(@"Navigation")){
        if(state)gsSafariRestoreCapsuleGS(cv,state);
        return;
    }
    if(!gsCircuitCheckGS(cv,&safariBreakerKey,240,1.0,@"safari-capsule"))return;
    NSHashTable<UIView *> *owners=safariManagedGS();
    if(![owners containsObject:cv])[owners addObject:cv];
    if(!state){
        state=[GSSafariCapsuleState new];
        state.collectionView=cv;
        objc_setAssociatedObject(cv,&safariStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *backdrop=gsSafariIvarGS(cv,"_toolbarBackdropView");
    UIView *sep=gsSafariIvarGS(cv,"_bottomSeparator");
    UIView *tbView=[cv respondsToSelector:@selector(toolbar)]?((UIView *(*)(id,SEL))objc_msgSend)(cv,@selector(toolbar)):nil;
    BOOL isUIToolbar=(tbView && [tbView isKindOfClass:UIToolbar.class]);
    BOOL isTabOverviewTb=(tbView && [tbView isKindOfClass:NSClassFromString(@"TabOverviewToolbar")]);
    UIToolbar *tb=isUIToolbar?(UIToolbar *)tbView:nil;
    if(isTabOverviewTb)gsSafariTabOverviewToolbarGS(tbView);
    BOOL showingAlt=[cv respondsToSelector:@selector(isShowingAlternateToolbarContent)]?((BOOL(*)(id,SEL))objc_msgSend)(cv,@selector(isShowingAlternateToolbarContent)):NO;
    BOOL isMin=[cv respondsToSelector:@selector(selectedItemIsMinimized)]?((BOOL(*)(id,SEL))objc_msgSend)(cv,@selector(selectedItemIsMinimized)):NO;
    BOOL isTop=[cv respondsToSelector:@selector(_layoutStyleIsTop)]?((BOOL(*)(id,SEL))objc_msgSend)(cv,@selector(_layoutStyleIsTop)):NO;
    double kbH=[cv respondsToSelector:@selector(_keyboardHeight)]?((double(*)(id,SEL))objc_msgSend)(cv,@selector(_keyboardHeight)):0.0;
    long long selState=[cv respondsToSelector:@selector(selectedItemState)]?((long long(*)(id,SEL))objc_msgSend)(cv,@selector(selectedItemState)):0;
    UIView *cap=gsSafariSelectedCapsuleViewGS(cv);
    BOOL focused=(kbH>10.0 || selState==2);
    if(!focused && cap){
        UIView *navBar=[cap respondsToSelector:@selector(contentView)]?((UIView *(*)(id,SEL))objc_msgSend)(cap,@selector(contentView)):nil;
        UITextField *tf=[navBar respondsToSelector:@selector(textField)]?((UITextField *(*)(id,SEL))objc_msgSend)(navBar,@selector(textField)):nil;
        if(tf && tf.isFirstResponder)focused=YES;
    }
    BOOL isPortraitPhone=(cv.bounds.size.width>=300.0 && cv.bounds.size.width<520.0 &&
                          cv.window.bounds.size.height>cv.window.bounds.size.width);
    BOOL threePiece=(isPortraitPhone && !isTop && !showingAlt && !isMin && !focused && cap!=nil && isUIToolbar && !isTabOverviewTb && cv.bounds.size.height>=70.0);

    // Always remove native white bottom backdrop when in portrait bottom Safari bar or TabOverview.
    [UIView performWithoutAnimation:^{
        gsSafariLockAlphaGS(backdrop,YES);
        gsSafariLockAlphaGS(sep,YES);
    }];

    if(!threePiece){
        BOOL keepTbHidden=(showingAlt || isTabOverviewTb || isMin);
        [UIView performWithoutAnimation:^{
            if(tb){
                if(keepTbHidden){
                    if(tb.alpha>0.01)tb.alpha=0.0;
                    tb.userInteractionEnabled=NO;
                }else{
                    tb.alpha=1.0;
                    tb.userInteractionEnabled=YES;
                }
            }
            if(state.barHost)state.barHost.alpha=0.0;
        }];
        gsSafariUpdateCircleButtonGS(state.leftButton,NO,NO,CGRectZero);
        gsSafariUpdateCircleButtonGS(state.rightButton,NO,NO,CGRectZero);
        if([cv respondsToSelector:@selector(numberOfItems)] && [cv respondsToSelector:@selector(viewForItemAtIndex:)]){
            unsigned long long cnt=((unsigned long long(*)(id,SEL))objc_msgSend)(cv,@selector(numberOfItems));
            unsigned long long lim=(cnt>16)?16:cnt;
            for(unsigned long long i=0;i<lim;i++){
                UIView *itemCap=((UIView *(*)(id,SEL,long long))objc_msgSend)(cv,@selector(viewForItemAtIndex:),(long long)i);
                if(itemCap)gsSafariStyleCapsuleViewGS(itemCap,YES);
            }
        }else if(cap){
            gsSafariStyleCapsuleViewGS(cap,YES);
        }
        return;
    }

    // Collect BrowserToolbar buttons & items before hiding BrowserToolbar.
    NSMutableArray<UIView *> *btns=[NSMutableArray array];
    NSMutableArray<UIBarButtonItem *> *items=[NSMutableArray array];
    gsSafariCollectToolbarButtonsGS(tb,btns);
    gsSafariCollectToolbarItemsGS(tb,items);
    if(btns.count>=2){
        state.leftSource=btns.firstObject;
        state.rightSource=btns.lastObject;
        state.extraSources=(btns.count>2)?[btns subarrayWithRange:NSMakeRange(1,btns.count-2)]:@[];
    }
    if(items.count>=2){
        state.leftItem=items.firstObject;
        state.rightItem=items.lastObject;
        state.extraItems=(items.count>2)?[items subarrayWithRange:NSMakeRange(1,items.count-2)]:@[];
    }

    [UIView performWithoutAnimation:^{
        if(tb){tb.alpha=0.0;tb.userInteractionEnabled=NO;}
    }];

    if(!state.barHost){
        GSSafariBarHost *bh=[[GSSafariBarHost alloc] initWithFrame:cv.bounds];
        bh.backgroundColor=UIColor.clearColor;
        bh.clipsToBounds=NO;
        bh.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        state.barHost=bh;
    }
    if(state.barHost.superview!=cv)[cv addSubview:state.barHost];
    else if(cv.subviews.lastObject!=state.barHost)[cv bringSubviewToFront:state.barHost];
    if(!CGRectEqualToRect(state.barHost.frame,cv.bounds))state.barHost.frame=cv.bounds;
    if(state.barHost.alpha<0.99)state.barHost.alpha=1.0;

    if(!state.leftButton){
        __weak GSSafariCapsuleState *weakSt=state;
        state.leftButton=gsSafariMakeCircleButtonGS(@"chevron.backward",^{
            GSSafariCapsuleState *st=weakSt;if(!st)return;
            gsSafariTriggerActionGS(st.leftSource,st.leftItem);
        });
        [state.barHost addSubview:state.leftButton];
    }
    if(!state.rightButton){
        __weak GSSafariCapsuleState *weakSt=state;
        state.rightButton=gsSafariMakeCircleButtonGS(@"square.on.square",^{
            GSSafariCapsuleState *st=weakSt;if(!st)return;
            gsSafariTriggerActionGS(st.rightSource,st.rightItem);
        });
        [state.barHost addSubview:state.rightButton];
    }

    CGFloat W=cv.bounds.size.width;
    CGFloat H=cv.bounds.size.height;
    CGFloat safeB=cv.safeAreaInsets.bottom;
    CGFloat btnSize=44.0;
    CGFloat sideM=16.0;
    CGFloat gap=10.0;
    CGFloat rowY=MAX(4.0,H-safeB-btnSize-8.0);
    CGRect leftF=CGRectMake(sideM,rowY,btnSize,btnSize);
    CGRect rightF=CGRectMake(W-sideM-btnSize,rowY,btnSize,btnSize);
    CGRect capF=CGRectMake(sideM+btnSize+gap,rowY,MAX(120.0,W-2.0*(sideM+btnSize+gap)),btnSize);

    BOOL leftEn=gsSafariViewEnabledGS(state.leftSource,state.leftItem);
    BOOL rightEn=gsSafariViewEnabledGS(state.rightSource,state.rightItem);
    gsSafariUpdateCircleButtonGS(state.leftButton,YES,leftEn,leftF);
    gsSafariUpdateCircleButtonGS(state.rightButton,YES,rightEn,rightF);
    gsSafariRebuildMenusGS(state);

    state.adjusting=YES;
    [UIView performWithoutAnimation:^{
        CGRect cur=cap.frame;
        if(fabs(cur.origin.x-capF.origin.x)>0.5 || fabs(cur.origin.y-capF.origin.y)>0.5 ||
           fabs(cur.size.width-capF.size.width)>0.5 || fabs(cur.size.height-capF.size.height)>0.5){
            cap.frame=capF;
        }
    }];
    state.adjusting=NO;
    gsSafariStyleCapsuleViewGS(cap,YES);
}
static void gsSafariTabOverviewToolbarGS(UIView *tb){
    if(!tb || !tb.window)return;
    UIView *bg=gsSafariIvarGS(tb,"_background");
    UIView *sep=gsSafariIvarGS(tb,"_toolbarSeparator");
    UIView *container=gsSafariIvarGS(tb,"_contentContainer");
    if(!GSOn(@"Navigation")){
        [UIView performWithoutAnimation:^{
            gsSafariLockAlphaGS(bg,NO);
            gsSafariLockAlphaGS(sep,NO);
        }];
        restoreNavGS(tb);
        return;
    }
    if(!gsCircuitCheckGS(tb,&safariBreakerKey,240,1.0,@"safari-tab-tb"))return;
    NSHashTable<UIView *> *owners=safariManagedGS();
    if(![owners containsObject:tb])[owners addObject:tb];
    GSUNavState *state=ensureNavStateGS(tb);
    if(!tb.tintColor || ![tb.tintColor isEqual:UIColor.labelColor])tb.tintColor=UIColor.labelColor;
    [UIView performWithoutAnimation:^{
        gsSafariLockAlphaGS(bg,YES);
        gsSafariLockAlphaGS(sep,YES);
    }];
    gsNavApplyLabelColorGS(tb,6);
    GSUNavPillsHost *pillsHost=state.pillsHost;
    if(!pillsHost){
        pillsHost=[[GSUNavPillsHost alloc] initWithFrame:tb.bounds];
        pillsHost.backgroundColor=UIColor.clearColor;
        pillsHost.userInteractionEnabled=NO;
        pillsHost.clipsToBounds=NO;
        pillsHost.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        state.pillsHost=pillsHost;
    }
    [UIView performWithoutAnimation:^{
        if(!CGRectEqualToRect(pillsHost.frame,tb.bounds))pillsHost.frame=tb.bounds;
        if(pillsHost.superview!=tb){
            [pillsHost removeFromSuperview];
            if(container)[tb insertSubview:pillsHost belowSubview:container];
            else [tb insertSubview:pillsHost atIndex:0];
        }else if(container){
            NSUInteger pIdx=[tb.subviews indexOfObjectIdenticalTo:pillsHost];
            NSUInteger cIdx=[tb.subviews indexOfObjectIdenticalTo:container];
            if(cIdx!=NSNotFound && pIdx>cIdx)[tb insertSubview:pillsHost belowSubview:container];
        }
    }];
    const char *btnNames[]={"_addTabButton","_doneButton","_sidebarButton","_tabGroupButton","_cancelSearchButton"};
    for(size_t i=0;i<5;i++){
        UIView *btn=gsSafariIvarGS(tb,btnNames[i]);
        if(!btn || !btn.window || ![btn isDescendantOfView:tb] || btn.hidden || btn.alpha<0.02 || !navRectGS(btn.bounds)){
            for(GSUNavButtonPlatter *b in state.buttons){
                if(b.button==btn && b.pill){[UIView performWithoutAnimation:^{b.pill.alpha=0.0;}];}
            }
            continue;
        }
        GSUNavButtonPlatter *entry=ensureNavButtonEntryGS(btn,state,YES,YES);
        CGRect boxInHost=CGRectZero;BOOL hasLabel=NO,hasNativeBg=NO,anyAnim=NO;CGFloat maxContentAlpha=0.0;
        gsNavContentInHostGS(btn,tb,pillsHost,6,NO,&boxInHost,&hasLabel,&hasNativeBg,&maxContentAlpha,&anyAnim);
        if(CGRectIsEmpty(boxInHost) || maxContentAlpha<0.02){
            if(entry.pill && entry.pill.alpha>0.0)[UIView performWithoutAnimation:^{entry.pill.alpha=0.0;}];
            continue;
        }
        CGRect frameInHost=gsNavButtonPlatterRectGS(boxInHost,pillsHost.bounds,hasLabel);
        if(!navRectGS(frameInHost) || frameInHost.size.width<16 || frameInHost.size.height<16)continue;
        CGFloat maxRight=CGRectGetMaxX(pillsHost.bounds)-6.0;
        if(frameInHost.origin.x<6.0){
            CGFloat diff=6.0-frameInHost.origin.x;
            frameInHost.origin.x=6.0;
            frameInHost.size.width=MAX(24.0,frameInHost.size.width-diff);
        }
        if(CGRectGetMaxX(frameInHost)>maxRight){
            frameInHost.size.width=MAX(24.0,maxRight-frameInHost.origin.x);
        }
        CGFloat radius=MIN(frameInHost.size.width,frameInHost.size.height)*0.5;
        if(!entry.pill){
            UIView *glass=(__bridge_transfer UIView *)I27GSCreateNavBarPlatter();
            glass.userInteractionEnabled=NO;
            entry.pill=glass;
        }
        UIView *pill=entry.pill;
        CGFloat targetAlpha=MAX(0.0,MIN(1.0,btn.alpha));
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if(pill.superview!=pillsHost){[pill removeFromSuperview];[pillsHost addSubview:pill];}
            if(!CGRectEqualToRect(pill.frame,frameInHost))pill.frame=frameInHost;
            if(fabs(pill.alpha-targetAlpha)>0.01)pill.alpha=targetAlpha;
            I27GSConfigurePlatter((__bridge void *)pill,radius,24.0,85.0,68.0,55.0);
            [CATransaction commit];
        }];
    }
    pruneStaleToolbarPillsGS((UIToolbar *)tb,state);
}
