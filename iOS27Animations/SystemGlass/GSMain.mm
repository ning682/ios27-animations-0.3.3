#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <QuartzCore/QuartzCore.h>
#import "../../shared/SystemGlassConfiguration.h"

extern "C" void *I27GSCreatePlatter(void);
extern "C" void *I27GSCreateNavBarPlatter(void);
extern "C" void I27GSConfigurePlatter(void *pointer,double radius,double transparency,double glow,double shade,double shadow);

static I27GSConfig gsConfig;
static BOOL gsHasValidConfig=NO;
static NSString *gsExcludeStr=@"";
static NSString *bundle;
static BOOL excluded;
static NSMutableDictionary<NSString *,NSNumber *> *gsLogStamp;
static NSUInteger gsLogPending;

static void reloadGS(void){
    if(@available(iOS 17.0, *)){
        (void)I27GSAcquireReadAccess();
        I27GSConfig nextCfg=I27GSDefaultConfig();
        NSString *nextExclude=@"";
        if(I27GSReadSnapshotConfig(&nextCfg,&nextExclude)){
            gsHasValidConfig=YES;
            gsConfig=nextCfg;
            gsExcludeStr=nextExclude ?: @"";
        }else if(!gsHasValidConfig){
            gsConfig=nextCfg;
            gsExcludeStr=nextExclude ?: @"";
        }
        excluded=NO;
        for(NSString *x in [gsExcludeStr componentsSeparatedByString:@","]){
            NSString *trimmed=[x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if(trimmed.length && [trimmed isEqual:bundle])excluded=YES;
        }
    }
}
static BOOL GSOn(NSString *key){
    if(@available(iOS 17.0, *)){
        if(excluded || UIAccessibilityIsReduceTransparencyEnabled() || !gsConfig.enabled)return NO;
        if([key isEqualToString:@"Enabled"])return YES;
        if([key isEqualToString:@"Search"])return gsConfig.search;
        if([key isEqualToString:@"Floating"])return gsConfig.floating;
        if([key isEqualToString:@"Library"])return gsConfig.library;
        if([key isEqualToString:@"Spotlight"])return gsConfig.spotlight;
        if([key isEqualToString:@"Navigation"])return gsConfig.navigation;
    }
    return NO;
}
static BOOL GSDiagOn(void){
    return !excluded && gsConfig.enabled && gsConfig.diagnostics;
}
static void GSLog(NSString *mod,NSString *reason,NSString *detail){
    if(!GSDiagOn())return;
    CFTimeInterval now=CACurrentMediaTime();
    if(!gsLogStamp)gsLogStamp=[NSMutableDictionary dictionary];
    NSString *dedupKey=[NSString stringWithFormat:@"%@|%@",mod ?: @"-",reason ?: @"-"];
    NSNumber *prev=gsLogStamp[dedupKey];
    if(prev && (now-prev.doubleValue)<1.5)return;
    gsLogStamp[dedupKey]=@(now);
    if(gsLogPending>=6)return;
    gsLogPending++;
    NSDateFormatter *fmt=[[NSDateFormatter alloc] init];
    fmt.dateFormat=@"HH:mm:ss";
    NSString *line=[NSString stringWithFormat:@"[%@] %@ %@ reason=%@ %@",[fmt stringFromDate:[NSDate date]],bundle ?: @"?",mod ?: @"-",reason ?: @"-",detail ?: @""];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:I27GSDomain];
        NSArray *existing=[d arrayForKey:I27GSDiagnosticLogsKey];
        NSMutableArray *list=[existing isKindOfClass:NSArray.class]?[existing mutableCopy]:[NSMutableArray array];
        [list addObject:line];
        if(list.count>120)[list removeObjectsInRange:NSMakeRange(0,list.count-120)];
        [d setObject:list forKey:I27GSDiagnosticLogsKey];
        [d synchronize];
        dispatch_async(dispatch_get_main_queue(),^{if(gsLogPending>0)gsLogPending--;});
    });
}
@interface GSUBreakerState : NSObject
@property(nonatomic) CFTimeInterval windowStart;
@property(nonatomic) CFTimeInterval cooldownUntil;
@property(nonatomic) NSUInteger count;
@property(nonatomic) BOOL tripped;
@end
@implementation GSUBreakerState
@end
static BOOL gsCircuitCheckGS(id target,const void *key,NSUInteger limit,CFTimeInterval windowSec,NSString *mod){
    if(!target)return NO;
    GSUBreakerState *st=objc_getAssociatedObject(target,key);
    if(!st){st=[GSUBreakerState new];objc_setAssociatedObject(target,key,st,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    CFTimeInterval now=CACurrentMediaTime();
    if(st.tripped){
        if(now<st.cooldownUntil)return NO;
        st.tripped=NO;st.windowStart=now;st.count=1;return YES;
    }
    if(st.windowStart<=0 || (now-st.windowStart)>windowSec){
        st.windowStart=now;st.count=1;return YES;
    }
    st.count++;
    if(st.count>limit){
        st.tripped=YES;
        st.cooldownUntil=now+2.0;
        GSLog(mod,@"circuit-break",[NSString stringWithFormat:@"cls=%@ count=%lu",NSStringFromClass([target class]),(unsigned long)st.count]);
        return NO;
    }
    return YES;
}
static UIView *ancestorGS(UIView *v,Class cls){
    for(;v;v=v.superview)if([v isKindOfClass:cls])return v;
    return nil;
}
static char gsPlatterKey;
static UIView *GSPlatterApply(UIView *host,CGRect frame,CGFloat radius,double transparency,double glow,double shade,double shadow){
    if(!host || CGRectIsEmpty(frame) || !isfinite(frame.size.width) || !isfinite(frame.size.height))return nil;
    UIView *glass=objc_getAssociatedObject(host,&gsPlatterKey);
    if(!glass){
        glass=(__bridge_transfer UIView *)I27GSCreatePlatter();
        glass.userInteractionEnabled=NO;
        objc_setAssociatedObject(host,&gsPlatterKey,glass,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        if(glass.superview!=host){
            [glass removeFromSuperview];
            [host insertSubview:glass atIndex:0];
        }else if(host.subviews.firstObject!=glass){
            [host sendSubviewToBack:glass];
        }
        if(!CGRectEqualToRect(glass.frame,frame))glass.frame=frame;
        I27GSConfigurePlatter((__bridge void *)glass,radius,transparency,glow,shade,shadow);
        [glass setNeedsLayout];
        [glass layoutIfNeeded];
    }];
    return glass;
}
static void GSPlatterRemove(UIView *host){
    if(!host)return;
    UIView *glass=objc_getAssociatedObject(host,&gsPlatterKey);
    if(glass){
        [glass removeFromSuperview];
        objc_setAssociatedObject(host,&gsPlatterKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static BOOL gsIsPlatterViewGS(UIView *v){
    if(!v)return NO;
    return [NSStringFromClass(v.class) containsString:@"I27GSGlassPlatterView"];
}
static void hookSearchAlphaLockGS(Class c);
#include "Navigation.inc"
#include "Search.inc"
#include "Safari.inc"
static char gsHooksKey;
static BOOL gsHooksInstalled=NO;
static BOOL claimHookGS(Class c,SEL sel,NSUInteger arguments){
    if(!c)return NO;
    Method m=class_getInstanceMethod(c,sel);
    if(!m || method_getNumberOfArguments(m)!=arguments)return NO;
    char *returnType=method_copyReturnType(m);BOOL valid=returnType && returnType[0]=='v';free(returnType);
    if(!valid)return NO;
    NSMutableSet *keys=objc_getAssociatedObject(c,&gsHooksKey);
    if(!keys){keys=[NSMutableSet set];objc_setAssociatedObject(c,&gsHooksKey,keys,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    NSString *key=NSStringFromSelector(sel);if([keys containsObject:key])return NO;
    [keys addObject:key];return YES;
}
static void afterLayoutGS(Class c,SEL sel,void (^action)(id)){
    if(!claimHookGS(c,sel,2))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view){((void(*)(id,SEL))orig)(view,sel);action(view);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void afterBoolGS(Class c,SEL sel,void (^action)(id)){
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view,BOOL value){((void(*)(id,SEL,BOOL))orig)(view,sel,value);action(view);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void afterBoolBoolGS(Class c,SEL sel,void (^action)(id)){
    if(!claimHookGS(c,sel,4))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view,BOOL first,BOOL second){((void(*)(id,SEL,BOOL,BOOL))orig)(view,sel,first,second);action(view);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void afterIdGS(Class c,SEL sel,void (^action)(id,id)){
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view,id arg){((void(*)(id,SEL,id))orig)(view,sel,arg);action(view,arg);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void afterIdBoolGS(Class c,SEL sel,void (^action)(id)){
    if(!claimHookGS(c,sel,4))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view,id arg,BOOL flag){((void(*)(id,SEL,id,BOOL))orig)(view,sel,arg,flag);action(view);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void afterFloatGS(Class c,SEL sel,void (^action)(id)){
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(id view,CGFloat val){((void(*)(id,SEL,CGFloat))orig)(view,sel,val);action(view);});
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void hookTintLockGS(Class c){
    SEL sel=@selector(setTintColor:);
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(UIView *selfV,UIColor *color){
        UIColor *out=gsIsNavButtonScopeGS(selfV)?UIColor.labelColor:color;
        ((void(*)(id,SEL,UIColor *))orig)(selfV,sel,out);
    });
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void hookButtonTitleColorLockGS(Class c){
    SEL sel=@selector(setTitleColor:forState:);
    if(!claimHookGS(c,sel,4))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(UIButton *selfB,UIColor *color,UIControlState state){
        UIColor *out=(state!=UIControlStateDisabled && gsIsNavButtonScopeGS(selfB))?UIColor.labelColor:color;
        ((void(*)(id,SEL,UIColor *,UIControlState))orig)(selfB,sel,out,state);
    });
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void hookLabelColorLockGS(void){
    Class c=UILabel.class;
    SEL sel=@selector(setTextColor:);
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(UILabel *selfL,UIColor *color){
        UIColor *out=gsIsNavButtonScopeGS(selfL)?UIColor.labelColor:color;
        ((void(*)(id,SEL,UIColor *))orig)(selfL,sel,out);
    });
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void hookNavBgVevReplaceGS(void){
    Class c=UIVisualEffectView.class;
    SEL bgSel=@selector(setBackgroundEffects:);
    if(claimHookGS(c,bgSel,3)){
        Method m=class_getInstanceMethod(c,bgSel);IMP orig=method_getImplementation(m);
        IMP next=imp_implementationWithBlock(^(UIVisualEffectView *selfV,NSArray<UIVisualEffect *> *effects){
            NSArray<UIVisualEffect *> *out=gsInterceptNavBgEffectsGS(selfV,effects)?@[]:effects;
            ((void(*)(id,SEL,NSArray<UIVisualEffect *> *))orig)(selfV,bgSel,out);
        });
        class_replaceMethod(c,bgSel,next,method_getTypeEncoding(m));
    }
    SEL efSel=@selector(setEffect:);
    if(claimHookGS(c,efSel,3)){
        Method m=class_getInstanceMethod(c,efSel);IMP orig=method_getImplementation(m);
        IMP next=imp_implementationWithBlock(^(UIVisualEffectView *selfV,UIVisualEffect *effect){
            UIVisualEffect *out=gsInterceptNavEffectGS(selfV,effect)?nil:effect;
            ((void(*)(id,SEL,UIVisualEffect *))orig)(selfV,efSel,out);
        });
        class_replaceMethod(c,efSel,next,method_getTypeEncoding(m));
    }
}
static void hookSearchAlphaLockGS(Class c){
    SEL sel=@selector(setAlpha:);
    if(!claimHookGS(c,sel,3))return;
    Method m=class_getInstanceMethod(c,sel);IMP orig=method_getImplementation(m);
    IMP next=imp_implementationWithBlock(^(UIView *selfV,CGFloat alpha){
        CGFloat out=gsIsSearchSuppressedGS(selfV)?0.0:alpha;
        ((void(*)(id,SEL,CGFloat))orig)(selfV,sel,out);
    });
    class_replaceMethod(c,sel,next,method_getTypeEncoding(m));
}
static void hookSpotlightBlurEffectLockGS(Class c){
    SEL efSel=@selector(setEffect:);
    if(claimHookGS(c,efSel,3)){
        Method m=class_getInstanceMethod(c,efSel);IMP orig=method_getImplementation(m);
        IMP next=imp_implementationWithBlock(^(UIVisualEffectView *selfV,UIVisualEffect *effect){
            UIVisualEffect *out=(GSOn(@"Search") && GSOn(@"Spotlight"))?nil:effect;
            ((void(*)(id,SEL,UIVisualEffect *))orig)(selfV,efSel,out);
        });
        class_replaceMethod(c,efSel,next,method_getTypeEncoding(m));
    }
    SEL bgSel=@selector(setBackgroundEffects:);
    if(claimHookGS(c,bgSel,3)){
        Method m=class_getInstanceMethod(c,bgSel);IMP orig=method_getImplementation(m);
        IMP next=imp_implementationWithBlock(^(UIVisualEffectView *selfV,NSArray<UIVisualEffect *> *effects){
            NSArray<UIVisualEffect *> *out=(GSOn(@"Search") && GSOn(@"Spotlight"))?@[]:effects;
            ((void(*)(id,SEL,NSArray<UIVisualEffect *> *))orig)(selfV,bgSel,out);
        });
        class_replaceMethod(c,bgSel,next,method_getTypeEncoding(m));
    }
}
static void installSpotlightGS(void){
    static BOOL fieldReady=NO,blurReady=NO;static id listener;
    if(fieldReady && blurReady)return;
    Class spField=NSClassFromString(@"SPUITextField");
    Class spBlur=NSClassFromString(@"SPUIHeaderBlurView");
    if(spField && !fieldReady){
        fieldReady=YES;
        afterLayoutGS(spField,@selector(layoutSubviews),^(id f){GSField(f);});
        afterLayoutGS(spField,@selector(didMoveToWindow),^(id f){GSField(f);});
        afterIdGS(spField,@selector(willMoveToWindow:),^(id f,id w){if(w)GSField(f);});
        afterIdGS(spField,@selector(didAddSubview:),^(id f,__unused id s){GSField(f);});
    }
    if(spBlur && !blurReady){
        blurReady=YES;
        hookSearchAlphaLockGS(spBlur);
        hookSpotlightBlurEffectLockGS(spBlur);
        afterLayoutGS(spBlur,@selector(didMoveToWindow),^(id v){gsSuppressSpotlightBlurViewGS(v);});
        afterLayoutGS(spBlur,@selector(layoutSubviews),^(id v){gsSuppressSpotlightBlurViewGS(v);});
        afterIdGS(spBlur,@selector(willMoveToSuperview:),^(id v,__unused id s){gsSuppressSpotlightBlurViewGS(v);});
    }
    if(fieldReady && blurReady){if(listener){[NSNotificationCenter.defaultCenter removeObserver:listener];listener=nil;}return;}
    if(!listener)listener=[NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n){dispatch_async(dispatch_get_main_queue(),^{installSpotlightGS();});}];
}
static void installPhotoNavGS(void){
    static BOOL installed=NO;static id listener;
    if(installed)return;
    Class button=NSClassFromString(@"PXCuratedLibraryOverlayButton");
    if(button){
        installed=YES;
        afterLayoutGS(button,@selector(didMoveToWindow),^(id v){navGS(v);});
        afterLayoutGS(button,@selector(layoutSubviews),^(id v){navGS(v);});
        if(listener){[NSNotificationCenter.defaultCenter removeObserver:listener];listener=nil;}return;
    }
    if(!listener)listener=[NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n){dispatch_async(dispatch_get_main_queue(),^{installPhotoNavGS();});}];
}
static void installLibraryGS(void){
    static BOOL barReady=NO,fieldReady=NO;static id listener;
    if(barReady && fieldReady)return;
    Class bar=NSClassFromString(@"SBHSearchBar");
    Class field=NSClassFromString(@"SBHSearchTextField");
    if(bar && !barReady){
        barReady=YES;
        afterLayoutGS(bar,@selector(layoutSubviews),^(UIView *v){libraryGS(v,nil);});
        afterLayoutGS(bar,@selector(didMoveToWindow),^(UIView *v){libraryGS(v,nil);});
    }
    if(field && !fieldReady){
        fieldReady=YES;
        afterLayoutGS(field,@selector(layoutSubviews),^(UITextField *f){GSField(f);});
        afterLayoutGS(field,@selector(didMoveToWindow),^(UITextField *f){GSField(f);});
    }
    if(barReady && fieldReady){if(listener){[NSNotificationCenter.defaultCenter removeObserver:listener];listener=nil;}return;}
    if(!listener)listener=[NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n){dispatch_async(dispatch_get_main_queue(),^{installLibraryGS();});}];
}
static void hookSafariCapsuleTouchGS(Class capCls){
    if(!capCls)return;
    NSMutableSet *keys=objc_getAssociatedObject(capCls,&gsHooksKey);
    if(!keys){keys=[NSMutableSet set];objc_setAssociatedObject(capCls,&gsHooksKey,keys,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    SEL hitSel=@selector(hitTest:withEvent:);
    if(![keys containsObject:@"hitTest:withEvent:"]){
        Method m=class_getInstanceMethod(capCls,hitSel);
        if(m && method_getNumberOfArguments(m)==4){
            [keys addObject:@"hitTest:withEvent:"];
            IMP orig=method_getImplementation(m);
            IMP next=imp_implementationWithBlock(^UIView *(UIView *selfV,CGPoint pt,UIEvent *ev){
                UIView *hit=gsSafariHitTestGS(selfV,pt,ev);
                if(hit)return hit;
                return ((UIView *(*)(id,SEL,CGPoint,UIEvent *))orig)(selfV,hitSel,pt,ev);
            });
            class_replaceMethod(capCls,hitSel,next,method_getTypeEncoding(m));
        }
    }
    SEL recSel=@selector(gestureRecognizer:shouldReceiveTouch:);
    if(![keys containsObject:@"gestureRecognizer:shouldReceiveTouch:"]){
        Method m=class_getInstanceMethod(capCls,recSel);
        if(m && method_getNumberOfArguments(m)==4){
            [keys addObject:@"gestureRecognizer:shouldReceiveTouch:"];
            IMP orig=method_getImplementation(m);
            IMP next=imp_implementationWithBlock(^BOOL(UIView *selfV,UIGestureRecognizer *rec,UITouch *touch){
                if(gsSafariShouldIgnoreTouchGS(selfV,touch))return NO;
                return ((BOOL(*)(id,SEL,id,id))orig)(selfV,recSel,rec,touch);
            });
            class_replaceMethod(capCls,recSel,next,method_getTypeEncoding(m));
        }
    }
    SEL frmNames[2]={@selector(selectedCapsuleFrame),@selector(_selectedCapsuleFrame)};
    NSString *frmKeys[2]={@"selectedCapsuleFrame",@"_selectedCapsuleFrame"};
    for(int i=0;i<2;i++){
        if(![keys containsObject:frmKeys[i]]){
            Method m=class_getInstanceMethod(capCls,frmNames[i]);
            if(m && method_getNumberOfArguments(m)==2){
                [keys addObject:frmKeys[i]];
                IMP orig=method_getImplementation(m);
                SEL s=frmNames[i];
                IMP next=imp_implementationWithBlock(^CGRect(UIView *selfV){
                    CGRect r=((CGRect(*)(id,SEL))orig)(selfV,s);
                    return gsSafariSelectedCapsuleFrameGS(selfV,r);
                });
                class_replaceMethod(capCls,s,next,method_getTypeEncoding(m));
            }
        }
    }
    SEL capHitSel=@selector(hitTest:forCapsuleFrameWithEvent:);
    if(![keys containsObject:@"hitTest:forCapsuleFrameWithEvent:"]){
        Method m=class_getInstanceMethod(capCls,capHitSel);
        if(m && method_getNumberOfArguments(m)==4){
            [keys addObject:@"hitTest:forCapsuleFrameWithEvent:"];
            IMP orig=method_getImplementation(m);
            IMP next=imp_implementationWithBlock(^UIView *(UIView *selfV,CGPoint pt,UIEvent *ev){
                UIView *hit=gsSafariHitTestCapsuleFrameGS(selfV,pt);
                if(hit)return hit;
                return ((UIView *(*)(id,SEL,CGPoint,UIEvent *))orig)(selfV,capHitSel,pt,ev);
            });
            class_replaceMethod(capCls,capHitSel,next,method_getTypeEncoding(m));
        }
    }
}
static void installSafariGS(void){
    static BOOL capReady=NO,tabTbReady=NO;static id listener;
    if(capReady && tabTbReady)return;
    Class capCls=NSClassFromString(@"SFCapsuleCollectionView");
    Class tabTbCls=NSClassFromString(@"TabOverviewToolbar");
    if(capCls && !capReady){
        capReady=YES;
        hookSafariCapsuleTouchGS(capCls);
        afterLayoutGS(capCls,@selector(layoutSubviews),^(id v){gsSafariCapsuleLayoutGS(v);});
        afterLayoutGS(capCls,@selector(didMoveToWindow),^(id v){gsSafariCapsuleLayoutGS(v);});
        afterLayoutGS(capCls,@selector(safeAreaInsetsDidChange),^(id v){gsSafariCapsuleLayoutGS(v);});
    }
    if(tabTbCls && !tabTbReady){
        tabTbReady=YES;
        hookTintLockGS(tabTbCls);
        afterLayoutGS(tabTbCls,@selector(layoutSubviews),^(id v){gsSafariTabOverviewToolbarGS(v);});
        afterLayoutGS(tabTbCls,@selector(didMoveToWindow),^(id v){gsSafariTabOverviewToolbarGS(v);});
    }
    if(capReady && tabTbReady){if(listener){[NSNotificationCenter.defaultCenter removeObserver:listener];listener=nil;}return;}
    if(!listener)listener=[NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(__unused NSNotification *n){dispatch_async(dispatch_get_main_queue(),^{installSafariGS();});}];
}
static BOOL gsIsHardExcludedBundleGS(NSString *bid){
    NSBundle *main=NSBundle.mainBundle;
    NSString *path=main.bundlePath.lowercaseString;
    NSString *proc=NSProcessInfo.processInfo.processName;
    if(!bid.length)return YES;
    if([path containsString:@".appex/"] || [path.pathExtension isEqualToString:@"appex"] ||
       [main.infoDictionary[@"NSExtension"] isKindOfClass:NSDictionary.class])return YES;
    if([proc isEqualToString:@"InputUI"] || [bid isEqualToString:@"com.apple.InputUI"])return YES;
    if([@[@"com.tencent.xin",@"com.tencent.ning.xin",@"com.tencent.mqq",@"com.tencent.tim",@"com.unionpay.chsp",@"com.tencent.wetype"] containsObject:bid])return YES;
    if([bid hasPrefix:@"com.unionpay."] || [bid hasPrefix:@"com.tencent.wetype."])return YES;
    return NO;
}
static BOOL gsInstallHooksIfNeeded(void){
    if(gsHooksInstalled || !GSOn(@"Enabled"))return gsHooksInstalled;
    gsHooksInstalled=YES;
    GSLog(@"core",@"installed",[NSString stringWithFormat:@"v=0.1.28-i27 en=%d nav=%d srch=%d flt=%d lib=%d sp=%d",
        GSOn(@"Enabled"),GSOn(@"Navigation"),GSOn(@"Search"),GSOn(@"Floating"),GSOn(@"Library"),GSOn(@"Spotlight")]);
    hookSearchAlphaLockGS(UIVisualEffectView.class);
    hookSearchAlphaLockGS(NSClassFromString(@"MTMaterialView"));
    hookSearchAlphaLockGS(NSClassFromString(@"TLKProminenceView"));
    hookSearchAlphaLockGS(NSClassFromString(@"SPUITextFieldBackgroundView"));
    hookSearchAlphaLockGS(NSClassFromString(@"_UISearchBarSearchFieldBackgroundView"));
    hookSearchAlphaLockGS(NSClassFromString(@"_UITextFieldRoundedRectBackgroundViewNeue"));
    afterLayoutGS(UISearchTextField.class,@selector(layoutSubviews),^(id f){GSField(f);});
    afterLayoutGS(UISearchTextField.class,@selector(didMoveToWindow),^(id f){GSField(f);});
    afterIdGS(UISearchTextField.class,@selector(willMoveToWindow:),^(id f,id w){if(w)GSField(f);});
    afterIdGS(UISearchTextField.class,@selector(didAddSubview:),^(id f,__unused id s){GSField(f);});
    installSpotlightGS();
    if([bundle isEqual:@"com.apple.springboard"] || [bundle.lowercaseString containsString:@"spotlight"]){installLibraryGS();return YES;}
    hookNavBgVevReplaceGS();
    hookTintLockGS(UINavigationBar.class);
    hookTintLockGS(UIToolbar.class);
    hookTintLockGS(UIButton.class);
    hookTintLockGS(NSClassFromString(@"_UIButtonBarButton"));
    hookTintLockGS(NSClassFromString(@"_UIModernBarButton"));
    hookButtonTitleColorLockGS(UIButton.class);
    hookButtonTitleColorLockGS(NSClassFromString(@"_UIModernBarButton"));
    hookLabelColorLockGS();
    afterLayoutGS(UINavigationBar.class,@selector(didMoveToWindow),^(id v){navGS(v);});
    afterLayoutGS(UINavigationBar.class,@selector(layoutSubviews),^(id v){navGS(v);});
    afterIdGS(UINavigationBar.class,@selector(didAddSubview:),^(id v,__unused id s){navTransitionKickGS(v);});
    afterIdGS(UINavigationBar.class,@selector(willRemoveSubview:),^(id v,__unused id s){navTransitionKickGS(v);});
    afterIdBoolGS(UINavigationBar.class,@selector(pushNavigationItem:animated:),^(id v){navTransitionKickGS(v);});
    afterIdBoolGS(UINavigationBar.class,@selector(setItems:animated:),^(id v){navTransitionKickGS(v);});
    afterLayoutGS(NSClassFromString(@"_UINavigationBarContentView"),@selector(layoutSubviews),^(id v){navGS(v);});
    afterIdGS(NSClassFromString(@"_UINavigationBarContentView"),@selector(didAddSubview:),^(id v,__unused id s){navTransitionKickGS(v);});
    afterIdGS(NSClassFromString(@"_UINavigationBarContentView"),@selector(willRemoveSubview:),^(id v,__unused id s){navTransitionKickGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIBarBackground"),@selector(didMoveToWindow),^(id v){navGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIBarBackground"),@selector(layoutSubviews),^(id v){navGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIButtonBarButton"),@selector(didMoveToWindow),^(id v){navGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIButtonBarButton"),@selector(layoutSubviews),^(id v){navGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIButtonBarButton"),@selector(tintColorDidChange),^(id v){navGS(v);});
    afterIdGS(NSClassFromString(@"_UIButtonBarButton"),@selector(willMoveToSuperview:),^(id v,id s){navButtonWillMoveGS(v,s);});
    afterBoolGS(NSClassFromString(@"_UIButtonBarButton"),@selector(setHidden:),^(id v){navButtonStateChangedGS(v);});
    afterFloatGS(NSClassFromString(@"_UIButtonBarButton"),@selector(setAlpha:),^(id v){navButtonStateChangedGS(v);});
    afterBoolGS(NSClassFromString(@"_UIButtonBarButton"),@selector(setEnabled:),^(id v){navButtonStateChangedGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIModernBarButton"),@selector(layoutSubviews),^(id v){navGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIButtonBarStackView"),@selector(layoutSubviews),^(id v){navGS(v);});
    afterLayoutGS(UIToolbar.class,@selector(didMoveToWindow),^(id v){toolbarGS(v);scheduleDockForViewGS(v);});
    afterLayoutGS(UIToolbar.class,@selector(layoutSubviews),^(id v){toolbarGS(v);scheduleDockForViewGS(v);});
    afterBoolGS(UIToolbar.class,@selector(setHidden:),^(id v){toolbarGS(v);scheduleDockForViewGS(v);});
    afterFloatGS(UIToolbar.class,@selector(setAlpha:),^(id v){toolbarGS(v);scheduleDockForViewGS(v);});
    afterIdBoolGS(UIToolbar.class,@selector(setItems:animated:),^(id v){toolbarGS(v);scheduleDockForViewGS(v);});
    afterLayoutGS(NSClassFromString(@"_UIToolbarContentView"),@selector(layoutSubviews),^(id v){toolbarGS(v);});
    if([bundle isEqual:@"com.apple.mobileslideshow"])installPhotoNavGS();
    if([bundle isEqual:@"com.apple.mobilesafari"])installSafariGS();
    afterLayoutGS(UISearchBar.class,@selector(didMoveToWindow),^(id v){registerBarGS(v);});
    afterLayoutGS(UISearchBar.class,@selector(layoutSubviews),^(id v){registerBarGS(v);});
    afterLayoutGS(UINavigationController.class,@selector(viewDidLayoutSubviews),^(id n){scheduleDockGS(n);});
    afterBoolGS(UINavigationController.class,@selector(viewWillAppear:),^(id n){scheduleDockGS(n);});
    afterBoolGS(UINavigationController.class,@selector(viewDidAppear:),^(id n){scheduleDockGS(n);});
    afterIdBoolGS(UINavigationController.class,@selector(pushViewController:animated:),^(id n){scheduleDockGS(n);});
    afterBoolGS(UINavigationController.class,@selector(setToolbarHidden:),^(id n){scheduleDockGS(n);});
    afterBoolBoolGS(UINavigationController.class,@selector(setToolbarHidden:animated:),^(id n){scheduleDockGS(n);});
    afterBoolBoolGS(UIViewController.class,@selector(setEditing:animated:),^(id vc){scheduleDockForVCGS(vc);});
    afterBoolBoolGS(UITableView.class,@selector(setEditing:animated:),^(id v){scheduleDockForViewGS(v);});
    afterBoolBoolGS(UICollectionView.class,@selector(setEditing:animated:),^(id v){scheduleDockForViewGS(v);});
    afterLayoutGS(UISearchController.class,@selector(viewDidLayoutSubviews),^(id sc){searchControllerGS(sc);});
    afterBoolGS(UISearchController.class,@selector(setActive:),^(id sc){searchControllerGS(sc);});
    afterBoolGS(UISearchController.class,@selector(viewDidAppear:),^(id sc){searchControllerGS(sc);});
    afterBoolGS(UISearchController.class,@selector(viewDidDisappear:),^(id sc){searchControllerGS(sc);});
    return YES;
}
static void gsRefreshAfterChangeGS(void){
    reloadGS();
    if(gsHooksInstalled){
        navSettingsChangedGS();
        gsSearchSettingsChangedGS();
        gsSafariSettingsChangedGS();
    }else if(gsInstallHooksIfNeeded()){
        dispatch_async(dispatch_get_main_queue(),^{
            for(UIScene *scene in UIApplication.sharedApplication.connectedScenes){
                if(![scene isKindOfClass:UIWindowScene.class])continue;
                for(UIWindow *w in ((UIWindowScene *)scene).windows){
                    for(UIView *sub in w.subviews)[sub setNeedsLayout];
                }
            }
        });
    }
}
static void installGS(void){
    if(@available(iOS 17.0, *)){
        static dispatch_once_t once;
        dispatch_once(&once,^{
            bundle=NSBundle.mainBundle.bundleIdentifier;
            if(gsIsHardExcludedBundleGS(bundle))return;
            reloadGS();
            static int token;
            notify_register_dispatch(I27GSChanged.UTF8String,&token,dispatch_get_main_queue(),^(__unused int t){
                gsRefreshAfterChangeGS();
            });
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){
                gsRefreshAfterChangeGS();
            }];
            (void)gsInstallHooksIfNeeded();
        });
    }
}
__attribute__((constructor)) static void beginGS(void){
    @autoreleasepool {
        if(@available(iOS 17.0, *)){
            installGS();
        }
    }
}
