#import "CandidateControls.h"
#import "CandidateHighlight.h"

static void NGInstallCandidateHooks(void) {
    if(!NGSystemKeyboardMode())return;
    NGInstallCandidateHighlightHooks();
    static BOOL candidateInstalled=NO, arrowInstalled=NO;
    if (candidateInstalled && arrowInstalled) return;
    typedef void (*CandidateHook)(Class,SEL,IMP,IMP *);
    CandidateHook hook=(CandidateHook)dlsym(RTLD_DEFAULT,"MSHookMessageEx");
    if (!hook) return;
    SEL selector=@selector(layoutSubviews);
    Class candidateClass=NSClassFromString(@"TUICandidateView");
    Class arrowClass=NSClassFromString(@"TUICandidateArrowButton");
    if (!candidateInstalled && candidateClass && [candidateClass isSubclassOfClass:UIView.class] && NGHasVoidMethod(candidateClass,selector,NO)) {
        candidateInstalled=YES;
        hook(candidateClass,selector,(IMP)NGCandidateLayout,(IMP *)&NGOriginalCandidateLayout);
    }
    if (!arrowInstalled && arrowClass && [arrowClass isSubclassOfClass:UIView.class] && NGHasVoidMethod(arrowClass,selector,NO)) {
        arrowInstalled=YES;
        hook(arrowClass,selector,(IMP)NGArrowLayout,(IMP *)&NGOriginalArrowLayout);
    }
}
