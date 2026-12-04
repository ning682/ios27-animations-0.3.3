"""Source contract for the native Light blur and rounded contour. No UIKit runtime claim."""
from pathlib import Path
import plistlib
P=Path(__file__).resolve().parents[1]
s=(P/'iOS27Animations/KeyboardGlass/KeyboardBackground.m').read_text()
assert 'UIBlurEffectStyleLight' in s and 'gaussianBlur' not in s
assert 'host.effect=state.systemLightEffect;' in s
assert 'state.systemLightEffect=[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];' in s
assert 'state.lightOverlay' not in s and 'state.tintOverlay' not in s
assert 'colorWithWhite:0.88' not in s
assert 'host.effect=state.nativeEffect;' in s
assert 'CGFloat alpha=state.nativeBackdropAlpha*NGSystemAlpha;' in s
assert 'NGDrawOutline(values)' in s and 'NGApplyContour(host,child.layer,state);' in s
assert 'if (layer.mask && layer.mask!=state.contourMask) return;' in s
assert 'NGIsAuxiliaryKeyboardBackground(root)' in s
assert 'gaussianBlur' not in s and 'inputRadius' not in s and 'CAFilter' not in s
assert 'CornerRadius' in s and 'CornerShape' in s
apply=s.split('static void NGApply(UIVisualEffectView *host) {',1)[1].split('\nstatic void (*NGOriginalLayout)',1)[0]
assert 'host.effect=state.systemLightEffect;' in apply
assert 'host.backgroundColor=' not in apply and 'contentView.backgroundColor=' not in apply
assert 'UIBlurEffectStyleLight' in apply and 'NGApplyContour(host,child.layer,state);' in apply
assert 'NGKeyboardBackdrop(host)' not in apply
assert 'static void NGHostMoved(' in s and 'didMoveToWindow' in s and 'didMoveToSuperview' in s
assert 'static void NGApplyAuxiliaryBackground(' in s
assert 'Class cls=NSClassFromString(@"UIKBVisualEffectView");' in s
assert 'for (NSString *name in @[@"TUICandidateView",@"TUISystemInputAssistantView"])' in s
root=plistlib.loads((P/'iOS27Animations/Prefs/Resources/KeyboardGlass.plist').read_bytes())['items']
assert not any(x.get('key')=='GaussianBlurStrength' for x in root)
assert [x['key'] for x in root if x.get('cell')=='PSSliderCell']==['SystemAlpha','CornerRadius','CornerShape']
assert next(x for x in root if x.get('key')=='SystemAlpha')['default']==1.0
assert not (P/'iOS27Animations/KeyboardGlass/BackgroundBlur.h').exists()
print('PASS: system Light blur, ownership-aware restore, native rounded contour, opacity/radius/shape controls; no custom Gaussian filter')
