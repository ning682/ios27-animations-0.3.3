"""Production candidate material scope/lifecycle with Foundation stand-ins.
Not a UIKit/device rendering test. Uses --syntax-only IOS_SDK locally.
"""
from pathlib import Path
import argparse, shutil, subprocess, tempfile
import keyboardglass_test_light_lifecycle as life

R=Path(__file__).resolve().parents[1]
S=life.SOURCE.read_text()

EXTRA=r'''
@interface UIKBVisualEffectView : UIVisualEffectView @end
@implementation UIKBVisualEffectView @end
@interface UIKBBackdropView : UIKBVisualEffectView @end
@implementation UIKBBackdropView @end
@interface TUICandidateView : UIView @end
@implementation TUICandidateView @end
@interface UIRemoteKeyboardWindow : UIView @end
@implementation UIRemoteKeyboardWindow @end
@interface TUISystemInputAssistantView : UIView @end
@implementation TUISystemInputAssistantView @end
@interface TUICandidateCell : UIView @end
@implementation TUICandidateCell @end
@interface TUICandidateArrowButton : UIView @end
@implementation TUICandidateArrowButton @end
static BOOL NGUpdating,NGReadingPrefs,NGPrefsLoaded=YES;
static CFTimeInterval NGLastPreferenceCheck;
static CFTimeInterval CACurrentMediaTime(void) { return 0; }
static void NGReadPrefs(void) {}
static NSUInteger layoutRequests;
@interface UIView (CandidateMaterialLayout)
- (void)setNeedsLayout;
@end
@implementation UIView (CandidateMaterialLayout)
- (void)setNeedsLayout { layoutRequests++; }
@end
'''
TESTS=r'''
static NGKeyboardBackdropState *State(UIVisualEffectView *v) {
    return objc_getAssociatedObject(v,NGBackdropStateKey);
}
int main(void) { @autoreleasepool {
    NGContourValues=@{@"CornerRadius":@24,@"CornerShape":@2};
    UIView *window=[UIView new]; window.rootWindow=YES;
    TUICandidateView *candidate=[TUICandidateView new]; [window addSubview:candidate];
    UIKBVisualEffectView *bg=[UIKBVisualEffectView new];
    bg.frame=CGRectMake(0,0,320,44); [candidate addSubview:bg];
    UIColor *native=[UIColor colorWithWhite:0.6 alpha:0.7]; bg.backgroundColor=native;
    UIView *backdrop=[_UIVisualEffectBackdropView new]; backdrop.alpha=0.83; [bg addSubview:backdrop];
    UIView *text=[UIView new]; [candidate addSubview:text];
    CHECK(NGIsAuxiliaryKeyboardBackground(bg),"candidate material eligible");
    NGSystemAlpha=0.61; NGApplyAuxiliaryBackground(bg);
    NGKeyboardBackdropState *state=State(bg);
    CHECK(state && bg.effect==state.systemLightEffect && [bg.effect isKindOfClass:UIBlurEffect.class] && ((UIBlurEffect *)bg.effect).style==UIBlurEffectStyleLight,"candidate uses native system Light effect");
    CHECK(bg.contentView.subviews.count==0,"no plugin blur or tint overlay");
    CHECK(Near(backdrop.alpha,0.83*0.61),"system backdrop layer obeys shared opacity");
    CHECK(text.superview==candidate && text.userInteractionEnabled && !text.hidden,"candidate foreground unchanged");
    for (NSUInteger i=0;i<40;i++) NGApplyAuxiliaryBackground(bg);
    CHECK(State(bg)==state && bg.contentView.subviews.count==0,"reuse native layer without duplicate material");
    // Ancestor-scoped background must restore as soon as it moves to an app.
    [window addSubview:bg]; NGApplyAuxiliaryBackground(bg);
    CHECK(!State(bg) && bg.effect==nil && Near(backdrop.alpha,0.83),"reparent restores native material effect and backdrop");
    CHECK(bg.backgroundColor==native,"restores original background");
    TUISystemInputAssistantView *assistant=[TUISystemInputAssistantView new]; [window addSubview:assistant];
    [assistant addSubview:bg]; NGApplyAuxiliaryBackground(bg);
    CHECK(State(bg),"assistant shares candidate material path");
    NGKeyboardGlassEnabled=NO; NGApplyAuxiliaryBackground(bg);
    CHECK(!State(bg) && Near(backdrop.alpha,0.83),"disable restores assistant material");
    NGKeyboardGlassEnabled=YES;
    TUICandidateCell *cell=[TUICandidateCell new]; [candidate addSubview:cell]; [cell addSubview:bg];
    CHECK(!NGIsAuxiliaryKeyboardBackground(bg),"cell highlight is not whole-bar background");
    NGApplyAuxiliaryBackground(bg); CHECK(!State(bg),"cell effect untouched");
    TUICandidateArrowButton *button=[TUICandidateArrowButton new]; [candidate addSubview:button]; [button addSubview:bg];
    CHECK(!NGIsAuxiliaryKeyboardBackground(bg),"button effect excluded");
    UIVisualEffectView *plain=[UIVisualEffectView new]; [candidate addSubview:plain];
    CHECK(!NGIsAuxiliaryKeyboardBackground(plain),"arbitrary app effect excluded");
    UIRemoteKeyboardWindow *remote=[UIRemoteKeyboardWindow new]; remote.rootWindow=YES; remote.frame=CGRectMake(0,0,430,932);
    UIKBVisualEffectView *geometryCandidate=[UIKBVisualEffectView new]; geometryCandidate.frame=CGRectMake(0,700,430,55); [remote addSubview:geometryCandidate];
    CHECK(NGIsAuxiliaryKeyboardBackground(geometryCandidate),"visible keyboard-band effect accepted without candidate container class");
    geometryCandidate.hidden=YES;
    CHECK(!NGIsAuxiliaryKeyboardBackground(geometryCandidate),"hidden zero-state assistant is excluded");
    geometryCandidate.hidden=NO; geometryCandidate.frame=CGRectMake(0,650,90,44);
    CHECK(!NGIsAuxiliaryKeyboardBackground(geometryCandidate),"narrow key effect excluded");
    geometryCandidate.frame=CGRectMake(0,100,430,55);
    CHECK(!NGIsAuxiliaryKeyboardBackground(geometryCandidate),"non-candidate keyboard background excluded");
    geometryCandidate.frame=CGRectMake(0,700,430,55); NGApplyAuxiliaryBackground(geometryCandidate);
    CHECK(State(geometryCandidate),"keyboard-band fallback applies system Light");
    NGKeyboardGlassEnabled=NO; NGApplyAuxiliaryBackground(geometryCandidate);
    CHECK(!State(geometryCandidate),"keyboard-band fallback restores on disable");
    NGKeyboardGlassEnabled=YES;
    UIKBBackdropView *main=[UIKBBackdropView new]; main.frame=CGRectMake(0,44,320,216); [candidate addSubview:main];
    NGApply(main); NGKeyboardBackdropState *mainState=State(main);
    CHECK(mainState && !NGIsAuxiliaryKeyboardBackground(main),"main has dedicated owner");
    NGApplyAuxiliaryBackground(main); CHECK(State(main)==mainState,"base hook cannot restore main state");
    TUICandidateView *nested=[TUICandidateView new]; [main.contentView addSubview:nested];
    [nested addSubview:bg];
    CHECK(!NGIsAuxiliaryKeyboardBackground(bg),"candidate inside main material cannot double blur");
    [assistant addSubview:bg]; NGApplyAuxiliaryBackground(bg); state=State(bg);
    CHECK(layoutRequests>0,"joining candidate background invalidates shared contour");
    NSUInteger requests=layoutRequests;
    for (NSUInteger i=0;i<40;i++) NGApplyAuxiliaryBackground(bg);
    CHECK(layoutRequests==requests,"steady layout cannot cause refresh ping-pong");
    [bg removeFromSuperview]; NGApplyAuxiliaryBackground(bg);
    CHECK(!State(bg) && bg.effect==nil,"detached candidate restores system effect");
    CHECK(layoutRequests>requests,"detached candidate refreshes remaining contour");
    NGRestoreKeyboardHosts(); CHECK(NGHosts.count==0,"global restore covers both types");
    NSLog(@"PASS: candidate/assistant shared material, foreground safety, cell/button exclusion, reparent/disable/detach and inherited main-hook isolation");
} return 0; }
'''

def harness():
    # Reuse production state, NGApply, NGRestoreBackdrop and NGRestoreKeyboardHosts.
    body=life.harness().replace(life.TESTS, '')
    start=S.index('static BOOL NGIsAuxiliaryKeyboardBackground(')
    end=S.index('\nstatic void NGCollect(',start)
    return body+EXTRA+S[start:end]+'\n'+life.function(S,'NGApplyAuxiliaryBackground')+TESTS

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__); p.add_argument('--syntax-only',type=Path); a=p.parse_args()
    with tempfile.TemporaryDirectory(prefix='candidate-material-') as t:
        src=Path(t)/'test.m'; src.write_text(harness())
        flags=['-fobjc-arc','-Wall','-Wextra','-Werror']
        if a.syntax_only:
            subprocess.run(['clang','-target','arm64e-apple-ios16.0','-isysroot',str(a.syntax_only),*flags,'-fsyntax-only',str(src)],check=True)
            print('SYNTAX ONLY: production candidate material harness; no runtime/UI claim')
        else:
            if not shutil.which('xcrun'): p.error('macOS xcrun required; use --syntax-only IOS_SDK locally')
            exe=Path(t)/'test'
            subprocess.run(['xcrun','--sdk','macosx','clang',*flags,'-framework','Foundation','-framework','CoreGraphics',str(src),'-o',str(exe)],check=True)
            subprocess.run([str(exe)],check=True)
