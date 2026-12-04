"""Execute production Light lifecycle code against native Foundation stand-ins.

macOS CI: python3 tests/keyboardglass_test_light_lifecycle.py
No UIKit/rendering claim. Without xcrun, explicitly request a syntax-only check:
  python3 tests/keyboardglass_test_light_lifecycle.py --syntax-only /path/to/iPhoneOS.sdk
"""
from pathlib import Path
import argparse
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "iOS27Animations/KeyboardGlass/KeyboardBackground.m"


def function(source, name):
    """Extract a balanced production definition, ignoring comments/string braces."""
    match = re.search(r"static\s+void\s+" + re.escape(name) + r"\s*\([^;{]*\)\s*\{", source)
    if not match:
        raise RuntimeError(f"Production definition not found: {name}")
    start = source.index("{", match.start())
    tokens = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|@?"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    depth = 0
    for token in tokens.finditer(source, start):
        if token.group() == "{":
            depth += 1
        elif token.group() == "}":
            depth -= 1
            if depth == 0:
                return source[match.start():token.end()] + "\n"
    raise RuntimeError(f"Unbalanced production definition: {name}")


PREFIX = r'''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(c, message) do { if (!(c)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,message); abort(); } } while (0)
static BOOL Near(CGFloat a, CGFloat b) { return fabs(a-b)<0.00001; }
@interface UIColor : NSObject
@property(nonatomic) CGFloat white, alpha;
+ (instancetype)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (instancetype)clearColor;
@end
@implementation UIColor
+ (instancetype)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    UIColor *c=[self new]; c.white=white; c.alpha=alpha; return c;
}
+ (instancetype)clearColor { return [self colorWithWhite:0 alpha:0]; }
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:UIColor.class] && Near(self.white,[other white]) && Near(self.alpha,[other alpha]);
}
- (NSUInteger)hash { return (NSUInteger)(self.white*1000+self.alpha*100000); }
@end
@interface CALayer : NSObject
@property(nonatomic,strong) CALayer *mask;
@property(nonatomic) CGRect bounds;
@end
@implementation CALayer
@end
@interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)setDisableActions:(BOOL)disabled;
@end
@implementation CATransaction
+ (void)begin {}
+ (void)commit {}
+ (void)setDisableActions:(BOOL)disabled { (void)disabled; }
@end
@interface UIImage : NSObject @end
@implementation UIImage @end
@interface UIView : NSObject
@property(nonatomic,weak) UIView *superview;
@property(nonatomic,strong,readonly) NSArray<UIView *> *subviews;
@property(nonatomic,strong) UIColor *backgroundColor;
@property(nonatomic,strong) CALayer *layer;
@property(nonatomic) CGRect frame, bounds;
@property(nonatomic) CGFloat alpha;
@property(nonatomic) BOOL opaque, hidden, userInteractionEnabled, isAccessibilityElement, rootWindow;
@property(nonatomic,readonly) UIView *window;
- (void)addSubview:(UIView *)view;
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index;
- (void)removeFromSuperview;
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view;
@end
@implementation UIView {
    NSMutableArray<UIView *> *_children;
}
- (instancetype)init {
    if ((self=[super init])) { _children=[NSMutableArray array]; _layer=[CALayer new]; _alpha=1; _opaque=YES; _userInteractionEnabled=YES; _isAccessibilityElement=YES; }
    return self;
}
- (NSArray<UIView *> *)subviews { return [_children copy]; }
- (UIView *)window { return self.rootWindow ? self : self.superview.window; }
- (void)setFrame:(CGRect)frame { _frame=frame; self.bounds=(CGRect){CGPointZero,frame.size}; }
- (void)setBounds:(CGRect)bounds { _bounds=bounds; self.layer.bounds=bounds; }
- (void)addSubview:(UIView *)view { [self insertSubview:view atIndex:(NSInteger)_children.count]; }
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index {
    CHECK(view!=self,"self-parenting"); [view removeFromSuperview];
    [_children insertObject:view atIndex:(NSUInteger)index]; view.superview=self;
}
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view {
    (void)view;
    CGPoint origin=self.frame.origin;
    for (UIView *parent=self.superview; parent && !parent.rootWindow; parent=parent.superview) {
        origin.x+=parent.frame.origin.x; origin.y+=parent.frame.origin.y;
    }
    rect.origin.x+=origin.x; rect.origin.y+=origin.y;
    return rect;
}
- (void)removeFromSuperview {
    UIView *parent=self.superview;
    if (parent) [parent->_children removeObjectIdenticalTo:self];
    self.superview=nil;
}
@end
typedef NS_ENUM(NSInteger, UIBlurEffectStyle) { UIBlurEffectStyleLight=0 };
@interface UIVisualEffect : NSObject @end
@implementation UIVisualEffect
@end
@interface UIBlurEffect : UIVisualEffect
@property(nonatomic) UIBlurEffectStyle style;
+ (instancetype)effectWithStyle:(UIBlurEffectStyle)style;
@end
@implementation UIBlurEffect
+ (instancetype)effectWithStyle:(UIBlurEffectStyle)style { UIBlurEffect *e=[self new]; e.style=style; return e; }
@end
@interface UIVisualEffectView : UIView
@property(nonatomic,strong) UIView *contentView;
@property(nonatomic,strong) UIVisualEffect *effect;
- (instancetype)initWithEffect:(UIVisualEffect *)effect;
@end
@implementation UIVisualEffectView
- (instancetype)init { return [self initWithEffect:nil]; }
- (instancetype)initWithEffect:(UIVisualEffect *)effect {
    if ((self=[super init])) { _effect=effect; self.contentView=[UIView new]; } return self;
}
- (void)setContentView:(UIView *)view {
    [_contentView removeFromSuperview]; _contentView=view;
    if (view) { view.frame=self.bounds; [self addSubview:view]; }
}
- (void)setFrame:(CGRect)frame { [super setFrame:frame]; self.contentView.frame=self.bounds; }
@end
// NSClassFromString in the unmodified production function resolves this class.
@interface _UIVisualEffectBackdropView : UIView @end
@implementation _UIVisualEffectBackdropView @end
static BOOL NGKeyboardGlassEnabled=YES;
static CGFloat NGSystemAlpha=1;
static NSHashTable<UIVisualEffectView *> *NGHosts;
static NSDictionary *NGContourValues;
'''

CONTOUR = r'''
// Rendering is outside this lifecycle harness; observe the real NGApply call and
// give it an owned mask so production NGRestoreBackdrop must clean it up.
static NSUInteger contourCalls;
static void NGApplyContour(UIVisualEffectView *host, CALayer *layer, NGKeyboardBackdropState *state) {
    CHECK(host==state.host && layer==state.nativeBackdropChild.layer,"contour targets native system backdrop");
    CHECK([NGContourValues[@"CornerRadius"] doubleValue]==24,"corner preferences supplied");
    CHECK([NGContourValues[@"CornerShape"] doubleValue]==2,"corner shape supplied");
    contourCalls++;
    if (layer.mask && layer.mask!=state.contourMask) return; // Keep UIKit-owned masks.
    if (!state.contourMask) state.contourMask=[CALayer new];
    layer.mask=state.contourMask;
}
'''

TESTS = r'''
static UIVisualEffectView *NewHost(UIView *window) {
    UIVisualEffectView *host=[UIVisualEffectView new];
    host.frame=CGRectMake(0,0,320,216);
    host.backgroundColor=[UIColor colorWithWhite:0.2 alpha:0.9];
    host.contentView.backgroundColor=[UIColor colorWithWhite:0.3 alpha:0.8];
    [window addSubview:host]; return host;
}
static NGKeyboardBackdropState *State(UIVisualEffectView *host) {
    return objc_getAssociatedObject(host,NGBackdropStateKey);
}
int main(void) { @autoreleasepool {
    NGContourValues=@{@"CornerRadius":@24,@"CornerShape":@2};
    UIView *window=[UIView new]; window.rootWindow=YES;
    UIVisualEffectView *host=NewHost(window);
    UIColor *hostColor=host.backgroundColor;
    UIView *content=host.contentView;
    UIView *key=[UIView new]; [content addSubview:key];
    UIView *old=[_UIVisualEffectBackdropView new]; old.alpha=0.63; [host addSubview:old];
    NGSystemAlpha=0.74;
    NGApply(host);
    NGKeyboardBackdropState *state=State(host);
    CHECK(state && state.systemEffectOwned,"state owns system effect");
    CHECK(host.effect==state.systemLightEffect && ((UIBlurEffect *)host.effect).style==UIBlurEffectStyleLight,"host uses UIKit Light effect");
    CHECK(host.subviews.count==2 && content.subviews.count==1 && content.subviews.firstObject==key,"no plugin blur or tint overlay");
    CHECK(key.superview==content && key.userInteractionEnabled,"key ownership and interaction unchanged");
    CHECK(Near(old.alpha,0.63*0.74),"native system backdrop opacity");
    CHECK(host.backgroundColor==hostColor && content.backgroundColor.white==0.3 && host.opaque && content.opaque,"native backgrounds and opacity untouched");
    CHECK(contourCalls==1 && old.layer.mask==state.contourMask,"native backdrop contour invoked");
    for (NSUInteger i=0;i<25;i++) {
        host.frame=CGRectMake(0,0,320+i,216+i);
        NGApply(host);
        CHECK(State(host)==state && host.effect==state.systemLightEffect,"reuse system Light across layouts");
        CHECK(host.subviews.count==2 && content.subviews.count==1,"no duplicate or plugin overlays");
    }
    CHECK(contourCalls==26,"contour reapplied across layouts");
    NGSystemAlpha=0.41; NGApply(host);
    CHECK(Near(old.alpha,0.63*0.41),"native system backdrop opacity updates");

    // UIKit can replace its content container while retaining the backdrop host.
    UIView *replacement=[UIView new];
    UIColor *replacementColor=[UIColor colorWithWhite:0.7 alpha:0.6];
    replacement.backgroundColor=replacementColor;
    host.contentView=replacement; NGApply(host);
    CHECK(State(host)==state && host.effect==state.systemLightEffect,"content replacement retains system Light");
    CHECK(host.contentView==replacement && replacement.backgroundColor==replacementColor,"native content replacement remains untouched");
    CHECK(key.superview==content,"keyboard foreground remains outside effect state");

    // UIKit can replace the native backdrop child; its former state must be restored.
    UIView *next=[_UIVisualEffectBackdropView new]; next.alpha=0.82;
    [old removeFromSuperview]; [host addSubview:next]; NGApply(host);
    CHECK(Near(old.alpha,0.63*0.41) && old.layer.mask==nil,"old system backdrop restores native state");
    CHECK(state.nativeBackdropChild==next && Near(next.alpha,0.82*0.41),"new native backdrop receives shared opacity");
    next.alpha=0.91; NGApply(host);
    CHECK(Near(next.alpha,0.91*0.41) && Near(state.nativeBackdropAlpha,0.91),"UIKit alpha baseline refreshed");
    NGKeyboardGlassEnabled=NO; NGApply(host);
    CHECK(!State(host) && ![NGHosts containsObject:host],"disable removes association and registry entry");
    CHECK(Near(next.alpha,0.91) && host.effect==nil,"disable restores original effect and native backdrop");
    CHECK(host.backgroundColor==hostColor && host.contentView==replacement && replacement.backgroundColor==replacementColor,"disable preserves native backgrounds");

    NGKeyboardGlassEnabled=YES; NGApply(host);
    CHECK(State(host) && State(host)!=state && State(host).systemEffectOwned,"re-enable creates fresh native lifecycle");
    [host removeFromSuperview]; NGApply(host);
    CHECK(!State(host) && ![NGHosts containsObject:host],"detached host cleanup");
    CHECK(Near(next.alpha,0.91) && host.effect==nil,"detach restores native state");
    NGApply(host); CHECK(!State(host),"detached host cannot recreate state");

    [window addSubview:host]; NGApply(host);
    host.bounds=CGRectZero; NGApply(host);
    CHECK(!State(host) && Near(next.alpha,0.91) && host.effect==nil,"empty bounds cleanup");

    // A mask owned by UIKit must never be replaced or cleared.
    UIVisualEffectView *other=NewHost(window);
    UIView *otherBackdrop=[_UIVisualEffectBackdropView new]; otherBackdrop.alpha=0.8; [other addSubview:otherBackdrop];
    CALayer *nativeMask=[CALayer new]; otherBackdrop.layer.mask=nativeMask;
    NGApply(other);
    NGKeyboardBackdropState *otherState=State(other);
    CHECK(otherBackdrop.layer.mask==nativeMask && otherState.contourMask==nil,"preserve system-owned mask");
    NGRestoreBackdrop(otherState);
    CHECK(otherBackdrop.layer.mask==nativeMask,"restore preserves native mask");
    CHECK(other.effect==nil && Near(otherBackdrop.alpha,0.8),"restore effect and backdrop baseline");
    NGRestoreBackdrop(otherState); NGRestoreBackdrop(nil);
    NGRestoreKeyboardHosts();
    CHECK(!State(other) && NGHosts.count==0,"global preference restore clears tracked hosts");
    NSLog(@"PASS: shared UIKit Light, native system backdrop, opacity, contour, replacement, disable, detach and mask preservation");
} return 0; }
'''


def harness():
    source = SOURCE.read_text()
    state = re.search(r"@interface\s+NGKeyboardBackdropState\b[\s\S]*?@end\s*@implementation\s+NGKeyboardBackdropState\b[\s\S]*?@end", source)
    if not state:
        raise RuntimeError("Production NGKeyboardBackdropState interface/implementation not found")
    key = re.search(r"static\s+const\s+void\s*\*NGBackdropStateKey\s*=[^;]+;", source)
    if not key:
        raise RuntimeError("Production association key not found")
    return (PREFIX + key.group() + "\n" + state.group() + "\n" + CONTOUR
            + function(source, "NGRestoreBackdrop")
            + function(source, "NGRestoreKeyboardHosts")
            + function(source, "NGApply") + TESTS)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--syntax-only", metavar="IOS_SDK", type=Path,
                        help="cross-check Objective-C syntax only; does not execute tests")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="light-lifecycle-") as temporary:
        source = Path(temporary) / "light.m"
        source.write_text(harness())
        common = ["-fobjc-arc", "-Wall", "-Wextra", "-Werror"]
        if args.syntax_only:
            if not args.syntax_only.is_dir():
                parser.error("--syntax-only must name an existing iOS SDK directory")
            compiler = shutil.which("clang")
            if not compiler:
                parser.error("clang is required for --syntax-only")
            subprocess.run([compiler, "-target", "arm64-apple-ios15.0", "-isysroot",
                            str(args.syntax_only), *common, "-fsyntax-only", str(source)], check=True)
            print("SYNTAX ONLY: production lifecycle harness compiles; runtime assertions NOT executed")
        else:
            if not shutil.which("xcrun"):
                parser.error("macOS xcrun is required for runtime tests; use --syntax-only IOS_SDK locally")
            executable = Path(temporary) / "light"
            subprocess.run(["xcrun", "--sdk", "macosx", "clang", *common,
                            "-framework", "Foundation", "-framework", "CoreGraphics",
                            str(source), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)


if __name__ == "__main__":
    main()
