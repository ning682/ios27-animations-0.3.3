#import "UIKit/UIKit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr,"FAIL %s:%d: %s\n",__FILE__,__LINE__,#c); abort(); } } while (0)

// These are the ONLY production dependencies replaced here. The mode predicate
// reads a fixture BOOL; real mode/process policy belongs to Lifecycle's suite.
static BOOL KGISystemMode;
static BOOL NGSystemKeyboardMode(void) { return KGISystemMode; }
static BOOL NGHideCandidateControls=YES, NGHideCandidateHighlight=YES;
static BOOL NGPrefsLoaded=YES;
static CFTimeInterval NGLastPreferenceCheck;
static NSUInteger KGIObserveCalls, KGIPrefReads;
static void NGObserveView(UIView *view) { CHECK(view!=nil); KGIObserveCalls++; }
static void NGReadPrefs(void) {
    KGIPrefReads++; NGPrefsLoaded=YES; NGLastPreferenceCheck=CACurrentMediaTime();
}
static BOOL NGHasVoidMethod(Class cls, SEL selector, BOOL classMethod) {
    CHECK(!classMethod); // Candidate installers request instance methods only.
    Method method=class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method)!=2) return NO;
    char *type=method_copyReturnType(method);
    BOOL valid=type && strcmp(type,"v")==0; free(type); return valid;
}

// No copied candidate logic, macros that suppress behavior, or header rewriting.
#import "CandidateFeatures.h"

@interface KGIEvent : NSObject
@property(nonatomic,strong) id receiver;
@property(nonatomic) SEL selector;
@property(nonatomic,strong) id image;
@property(nonatomic,strong) id color;
@end
@implementation KGIEvent @end
static NSMutableArray<KGIEvent *> *KGIEvents;
static NSMutableDictionary<NSString *,NSNumber *> *KGIHooks;
static void KGIRecord(id receiver, SEL selector, id image, id color) {
    KGIEvent *event=[KGIEvent new]; event.receiver=receiver; event.selector=selector;
    event.image=image; event.color=color; [KGIEvents addObject:event];
}
@protocol KGIPaintSurface <NSObject>
@property(nonatomic,strong) id paintedImage;
@property(nonatomic,strong) id paintedColor;
@end
static void KGINativeLayout(id self, SEL cmd) { KGIRecord(self,cmd,nil,nil); }
static void KGINativePaint(id self, SEL cmd, id image, id color) {
    KGIRecord(self,cmd,image,color);
    id<KGIPaintSurface> surface=self;
    surface.paintedImage=image; surface.paintedColor=color;
}

@interface TUICandidateView : UIView @end
@implementation TUICandidateView
- (void)layoutSubviews { KGINativeLayout(self,_cmd); }
@end
@interface TUICandidateArrowButton : UIView @end
@implementation TUICandidateArrowButton
- (void)layoutSubviews { KGINativeLayout(self,_cmd); }
@end
@interface TUICandidateLine : UIView @end
@implementation TUICandidateLine @end
@interface TUICandidateBaseCell : UICollectionViewCell <KGIPaintSurface>
@property(nonatomic,strong) id paintedImage;
@property(nonatomic,strong) id paintedColor;
- (void)updateBackground:(id)image color:(id)color;
@end
@implementation TUICandidateBaseCell
- (void)updateBackground:(id)image color:(id)color { KGINativePaint(self,_cmd,image,color); }
@end
@interface TUICandidateCell : TUICandidateBaseCell
@property(nonatomic,strong) id nativeImage;
@property(nonatomic,strong) id nativeColor;
- (void)updateColors;
@end
@implementation TUICandidateCell
- (void)layoutSubviews { KGINativeLayout(self,_cmd); }
- (void)updateColors {
    KGINativeLayout(self,_cmd); [self updateBackground:self.nativeImage color:self.nativeColor];
}
@end
@interface TUICandidateGrid : UIView
@property(nonatomic,strong) UIView *selectedRowHighlightView;
- (void)updateSelectedRowHighlightView;
@end
@implementation TUICandidateGrid
- (void)layoutSubviews { KGINativeLayout(self,_cmd); }
- (void)updateSelectedRowHighlightView { KGINativeLayout(self,_cmd); }
@end

// Exported, not static: production installers must find this via real dlsym.
void MSHookMessageEx(Class cls, SEL selector, IMP replacement, IMP *original);
void MSHookMessageEx(Class cls, SEL selector, IMP replacement, IMP *original) {
    CHECK(KGISystemMode); CHECK(cls && selector && replacement && original);
    Method method=class_getInstanceMethod(cls,selector); CHECK(method!=NULL);
    NSString *key=[NSString stringWithFormat:@"%@/%@",NSStringFromClass(cls),NSStringFromSelector(selector)];
    KGIHooks[key]=@([KGIHooks[key] unsignedIntegerValue]+1);
    *original=method_getImplementation(method); CHECK(*original!=replacement);
    // Add an owned method for inherited selectors; never mutate a superclass.
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
}

@interface KGIScene : NSObject
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) TUICandidateView *root;
@property(nonatomic,strong) TUICandidateArrowButton *arrow;
@property(nonatomic,strong) UIImageView *glyph;
@property(nonatomic,strong) TUICandidateLine *innerLine;
@property(nonatomic,strong) TUICandidateLine *siblingLine;
@property(nonatomic,strong) TUICandidateLine *unrelatedLine;
@property(nonatomic,strong) UIView *background;
@property(nonatomic,strong) TUICandidateCell *cell;
@property(nonatomic,strong) TUICandidateGrid *grid;
@property(nonatomic,strong) UIView *selectedRow;
@end
@implementation KGIScene @end
static KGIScene *KGIMakeScene(void) {
    KGIScene *s=[KGIScene new];
    s.window=[[UIWindow alloc] initWithFrame:CGRectMake(0,0,320,100)];
    s.root=[[TUICandidateView alloc] initWithFrame:CGRectMake(0,0,320,70)];
    [s.window addSubview:s.root];
    s.arrow=[[TUICandidateArrowButton alloc] initWithFrame:CGRectMake(280,0,40,40)];
    [s.root addSubview:s.arrow];
    s.glyph=[[UIImageView alloc] initWithFrame:CGRectMake(10,10,20,20)];
    s.innerLine=[[TUICandidateLine alloc] initWithFrame:CGRectMake(0,0,2,40)];
    s.background=[[UIView alloc] initWithFrame:CGRectMake(0,0,40,40)];
    [s.arrow addSubview:s.background]; [s.arrow addSubview:s.glyph]; [s.arrow addSubview:s.innerLine];
    s.siblingLine=[[TUICandidateLine alloc] initWithFrame:CGRectMake(278,0,2,40)];
    [s.root addSubview:s.siblingLine];
    s.unrelatedLine=[[TUICandidateLine alloc] initWithFrame:CGRectMake(200,0,5,40)];
    [s.root addSubview:s.unrelatedLine];
    s.grid=[[TUICandidateGrid alloc] initWithFrame:CGRectMake(0,0,200,40)];
    [s.root addSubview:s.grid];
    s.cell=[[TUICandidateCell alloc] initWithFrame:CGRectMake(0,0,40,40)];
    [s.grid addSubview:s.cell];
    s.selectedRow=[[UIView alloc] initWithFrame:CGRectMake(0,0,200,40)];
    [s.grid addSubview:s.selectedRow]; s.grid.selectedRowHighlightView=s.selectedRow;
    s.cell.nativeImage=[UIImage new]; s.cell.nativeColor=[UIColor new];
    s.cell.backgroundColor=s.cell.nativeColor;
    return s;
}
static void KGICheckNative(KGIScene *s) {
    CHECK(!s.glyph.hidden && !s.innerLine.hidden && !s.siblingLine.hidden);
    CHECK(s.arrow.userInteractionEnabled && !s.selectedRow.hidden);
    CHECK(!s.background.hidden && s.background.userInteractionEnabled);
    CHECK(!s.unrelatedLine.hidden && s.cell.userInteractionEnabled && s.grid.userInteractionEnabled);
    CHECK(s.cell.backgroundColor==s.cell.nativeColor);
}
static void KGICheckApplied(KGIScene *s) {
    CHECK(s.glyph.hidden && s.innerLine.hidden && s.siblingLine.hidden);
    CHECK(!s.arrow.hidden && !s.arrow.userInteractionEnabled && s.selectedRow.hidden);
    CHECK(!s.background.hidden && s.background.userInteractionEnabled && !s.unrelatedLine.hidden);
    CHECK(s.cell.userInteractionEnabled && s.grid.userInteractionEnabled);
    CHECK(s.cell.paintedImage==nil && s.cell.paintedColor==UIColor.clearColor);
}
static void KGICheckSingle(id receiver, SEL selector, id image, id color) {
    CHECK(KGIEvents.count==1); KGIEvent *event=KGIEvents[0];
    CHECK(event.receiver==receiver && sel_isEqual(event.selector,selector));
    CHECK(event.image==image && event.color==color);
}
static void KGIDirectOriginals(void) {
    NGOriginalCandidateLayout=KGINativeLayout; NGOriginalArrowLayout=KGINativeLayout;
    NGOriginalHighlightCellLayout=KGINativeLayout; NGOriginalHighlightGridLayout=KGINativeLayout;
    NGOriginalSelectedRowUpdate=KGINativeLayout; NGOriginalCellBackgroundUpdate=KGINativePaint;
}

static void KGIInvoke(BOOL hooked, id receiver, SEL selector, void (*wrapper)(id,SEL)) {
    if (hooked) ((void (*)(id,SEL))objc_msgSend)(receiver,selector);
    else wrapper(receiver,selector);
}
static void KGIExerciseFalse(KGIScene *s, BOOL hooked) {
    CHECK(!NGSystemKeyboardMode());
    NSUInteger observe=KGIObserveCalls, reads=KGIPrefReads;
    NSUInteger containers=NGCandidateContainers.count, hosts=NGHighlightHosts.count;
    NSUInteger layouts=s.root.needsLayoutCalls+s.arrow.needsLayoutCalls+s.cell.needsLayoutCalls+s.grid.needsLayoutCalls;
    id receivers[]={s.root,s.arrow,s.cell,s.grid,s.grid};
    SEL selectors[]={@selector(layoutSubviews),@selector(layoutSubviews),@selector(layoutSubviews),
        @selector(layoutSubviews),@selector(updateSelectedRowHighlightView)};
    void (*wrappers[])(id,SEL)={NGCandidateLayout,NGArrowLayout,NGHighlightCellLayout,
        NGHighlightGridLayout,NGSelectedRowUpdate};
    for (NSUInteger i=0;i<5;i++) {
        [KGIEvents removeAllObjects]; KGIInvoke(hooked,receivers[i],selectors[i],wrappers[i]);
        KGICheckSingle(receivers[i],selectors[i],nil,nil); KGICheckNative(s);
    }
    id images[]={s.cell.nativeImage,s.cell.nativeImage,nil,nil};
    id colors[]={s.cell.nativeColor,nil,s.cell.nativeColor,nil};
    for (NSUInteger i=0;i<4;i++) {
        [KGIEvents removeAllObjects];
        if (hooked) [s.cell updateBackground:images[i] color:colors[i]];
        else NGCellBackgroundUpdate(s.cell,@selector(updateBackground:color:),images[i],colors[i]);
        KGICheckSingle(s.cell,@selector(updateBackground:color:),images[i],colors[i]); KGICheckNative(s);
        CHECK(s.cell.paintedImage==images[i] && s.cell.paintedColor==colors[i]);
    }
    [KGIEvents removeAllObjects];
    NGApplyArrowControls(s.arrow); NGVisitCandidateControls(s.root,0);
    NGPaintCandidateCell(s.cell); NGApplySelectedRowHighlight(s.grid);
    NGRefreshCandidateControls(); NGRefreshCandidateHighlight();
    CHECK(KGIEvents.count==0); KGICheckNative(s);
    CHECK(KGIObserveCalls==observe && KGIPrefReads==reads);
    CHECK(NGCandidateContainers.count==containers && NGHighlightHosts.count==hosts);
    CHECK(NGControlStates.count==0 && NGHighlightViews.count==0);
    CHECK(layouts==s.root.needsLayoutCalls+s.arrow.needsLayoutCalls+s.cell.needsLayoutCalls+s.grid.needsLayoutCalls);
}
static void KGIApplySystem(KGIScene *s, BOOL hooked) {
    CHECK(NGSystemKeyboardMode());
    [KGIEvents removeAllObjects];
    KGIInvoke(hooked,s.root,@selector(layoutSubviews),NGCandidateLayout);
    KGICheckSingle(s.root,@selector(layoutSubviews),nil,nil);
    CHECK(s.glyph.hidden && s.innerLine.hidden && s.siblingLine.hidden && !s.arrow.userInteractionEnabled);
    [KGIEvents removeAllObjects];
    KGIInvoke(hooked,s.arrow,@selector(layoutSubviews),NGArrowLayout);
    KGICheckSingle(s.arrow,@selector(layoutSubviews),nil,nil);
    [KGIEvents removeAllObjects];
    KGIInvoke(hooked,s.grid,@selector(layoutSubviews),NGHighlightGridLayout);
    KGICheckSingle(s.grid,@selector(layoutSubviews),nil,nil); CHECK(s.selectedRow.hidden);
    [KGIEvents removeAllObjects];
    KGIInvoke(hooked,s.grid,@selector(updateSelectedRowHighlightView),NGSelectedRowUpdate);
    KGICheckSingle(s.grid,@selector(updateSelectedRowHighlightView),nil,nil); CHECK(s.selectedRow.hidden);
    [KGIEvents removeAllObjects];
    KGIInvoke(hooked,s.cell,@selector(layoutSubviews),NGHighlightCellLayout);
    CHECK(KGIEvents.count==2); CHECK(KGIEvents[0].receiver==s.cell);
    CHECK(sel_isEqual(KGIEvents[0].selector,@selector(layoutSubviews)));
    CHECK(KGIEvents[1].receiver==s.cell && KGIEvents[1].image==nil && KGIEvents[1].color==UIColor.clearColor);
    [KGIEvents removeAllObjects];
    if (hooked) [s.cell updateBackground:s.cell.nativeImage color:s.cell.nativeColor];
    else NGCellBackgroundUpdate(s.cell,@selector(updateBackground:color:),s.cell.nativeImage,s.cell.nativeColor);
    KGICheckSingle(s.cell,@selector(updateBackground:color:),nil,UIColor.clearColor);
    KGICheckApplied(s);
    CHECK(NGControlStates.count==4 && NGHighlightViews.count==1);
    CHECK(KGIObserveCalls>=2);
}
static void KGICheckHooks(void) {
    NSArray<NSString *> *keys=@[@"TUICandidateView/layoutSubviews",@"TUICandidateArrowButton/layoutSubviews",
        @"TUICandidateBaseCell/updateBackground:color:",@"TUICandidateCell/layoutSubviews",
        @"TUICandidateGrid/layoutSubviews",@"TUICandidateGrid/updateSelectedRowHighlightView"];
    CHECK(KGIHooks.count==keys.count);
    for (NSString *key in keys) CHECK([KGIHooks[key] unsignedIntegerValue]==1);
    CHECK(NGOriginalCandidateLayout && NGOriginalArrowLayout && NGOriginalCellBackgroundUpdate);
    CHECK(NGOriginalHighlightCellLayout && NGOriginalHighlightGridLayout && NGOriginalSelectedRowUpdate);
}
static void KGIFalseStart(void) {
    CHECK(!KGIHooks.count); NGInstallCandidateHooks(); NGInstallCandidateHighlightHooks();
    CHECK(!KGIHooks.count); KGIExerciseFalse(KGIMakeScene(),NO);
}
static void KGITransition(BOOL refresh) {
    KGIScene *s=KGIMakeScene(), *other=KGIMakeScene();
    // Preserve pre-existing native hidden/interaction state, not just all-NO/all-YES.
    other.glyph.hidden=YES; other.innerLine.hidden=YES;
    other.arrow.userInteractionEnabled=NO; other.selectedRow.hidden=YES;
    KGISystemMode=YES; KGIApplySystem(s,NO);
    NGCandidateLayout(other.root,@selector(layoutSubviews));
    NGHighlightGridLayout(other.grid,@selector(layoutSubviews));
    KGISystemMode=NO; [KGIEvents removeAllObjects];
    if (refresh) { NGRefreshCandidateControls(); NGRefreshCandidateHighlight(); CHECK(!KGIEvents.count); }
    else {
        NGArrowLayout(s.arrow,@selector(layoutSubviews)); KGICheckSingle(s.arrow,@selector(layoutSubviews),nil,nil);
        CHECK(!s.glyph.hidden && !s.innerLine.hidden && s.arrow.userInteractionEnabled);
        CHECK(s.siblingLine.hidden); // Arrow scope must not restore its sibling.
        [KGIEvents removeAllObjects];
        NGCandidateLayout(s.root,@selector(layoutSubviews)); KGICheckSingle(s.root,@selector(layoutSubviews),nil,nil);
        CHECK(other.siblingLine.hidden && other.selectedRow.hidden); // Scope isolation.
        [KGIEvents removeAllObjects]; NGHighlightGridLayout(s.grid,@selector(layoutSubviews));
        KGICheckSingle(s.grid,@selector(layoutSubviews),nil,nil);
        CHECK(other.siblingLine.hidden && other.selectedRow.hidden);
        NGCandidateLayout(other.root,@selector(layoutSubviews));
        NGSelectedRowUpdate(other.grid,@selector(updateSelectedRowHighlightView));
    }
    KGICheckNative(s);
    CHECK(other.glyph.hidden && other.innerLine.hidden && !other.arrow.userInteractionEnabled && other.selectedRow.hidden);
    CHECK(!other.siblingLine.hidden && other.background.userInteractionEnabled);
    CHECK(!NGControlStates.count && !NGHighlightViews.count);
    KGIExerciseFalse(s,NO);
    KGISystemMode=YES; KGIApplySystem(s,NO); // Existing views become eligible again.
}
static void KGIHookCycle(void) {
    KGIFalseStart(); KGISystemMode=YES;
    CHECK(dlsym(RTLD_DEFAULT,"MSHookMessageEx")!=NULL);
    NGInstallCandidateHooks(); NGInstallCandidateHooks(); KGICheckHooks();
    KGIScene *s=KGIMakeScene(); KGIApplySystem(s,YES);
    KGISystemMode=NO;
    NGRefreshCandidateControls(); NGRefreshCandidateHighlight(); KGICheckNative(s);
    NGInstallCandidateHooks(); NGInstallCandidateHighlightHooks(); KGICheckHooks();
    // Both false policies after installation must still invoke real saved IMPs once.
    KGIExerciseFalse(s,YES); KGIExerciseFalse(s,YES);
    KGISystemMode=YES;
    NGInstallCandidateHooks(); NGInstallCandidateHighlightHooks(); KGICheckHooks();
    KGIApplySystem(s,YES); KGICheckHooks();
}
static void KGIFlagsOff(void) {
    KGISystemMode=YES; KGIScene *s=KGIMakeScene(); KGIApplySystem(s,NO);
    NGHideCandidateControls=NO; NGHideCandidateHighlight=NO;
    [KGIEvents removeAllObjects]; NGRefreshCandidateControls(); NGRefreshCandidateHighlight();
    KGICheckNative(s); CHECK(!NGControlStates.count && !NGHighlightViews.count);
    CHECK(s.cell.paintedImage==s.cell.nativeImage && s.cell.paintedColor==s.cell.nativeColor);
    CHECK(s.root.needsLayoutCalls>0 && s.cell.needsLayoutCalls>0 && s.grid.needsLayoutCalls>0);
    [KGIEvents removeAllObjects];
    NGCellBackgroundUpdate(s.cell,@selector(updateBackground:color:),s.cell.nativeImage,s.cell.nativeColor);
    KGICheckSingle(s.cell,@selector(updateBackground:color:),s.cell.nativeImage,s.cell.nativeColor);
}
static void KGISystemPositive(void) {
    KGISystemMode=YES; NGPrefsLoaded=NO;
    KGIScene *s=KGIMakeScene(); KGIApplySystem(s,NO); CHECK(KGIPrefReads==1);
    TUICandidateBaseCell *base=[TUICandidateBaseCell new]; [KGIEvents removeAllObjects];
    NGCellBackgroundUpdate(base,@selector(updateBackground:color:),s.cell.nativeImage,s.cell.nativeColor);
    KGICheckSingle(base,@selector(updateBackground:color:),s.cell.nativeImage,s.cell.nativeColor);
    NGRefreshCandidateControls(); NGRefreshCandidateHighlight(); KGICheckApplied(s);
    CHECK(KGIEvents.lastObject.image==nil && KGIEvents.lastObject.color==UIColor.clearColor);
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        CHECK(argc==2); KGIEvents=[NSMutableArray new]; KGIHooks=[NSMutableDictionary new];
        NGLastPreferenceCheck=CACurrentMediaTime(); KGIDirectOriginals();
        NSString *name=[NSString stringWithUTF8String:argv[1]];
        if ([name isEqualToString:@"thirdparty"] || [name isEqualToString:@"unknown"]) KGIFalseStart();
        else if ([name isEqualToString:@"system"]) KGISystemPositive();
        else if ([name isEqualToString:@"transition-layout"]) KGITransition(NO);
        else if ([name isEqualToString:@"transition-refresh"]) KGITransition(YES);
        else if ([name isEqualToString:@"hook-cycle"]) KGIHookCycle();
        else if ([name isEqualToString:@"flags-off"]) KGIFlagsOff();
        else CHECK(NO);
        printf("PASS candidate-isolation: %s\n",argv[1]);
    }
    return 0;
}
