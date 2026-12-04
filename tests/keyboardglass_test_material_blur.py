"""Source contract for the native Light blur and rounded contour. No UIKit runtime claim."""
from pathlib import Path
import plistlib
P=Path(__file__).resolve().parents[1]
s=(P/'iOS27Animations/KeyboardGlass/KeyboardBackground.m').read_text()
assert 'UIBlurEffectStyleLight' in s and 'gaussianBlur' not in s
assert '[host.contentView insertSubview:state.lightOverlay atIndex:0];' in s
assert 'state.lightOverlay.alpha=NGSystemAlpha' in s
assert 'state.tintOverlay.backgroundColor=[UIColor colorWithWhite:0.88 alpha:0.10]' in s
assert 'state.lightOverlay.userInteractionEnabled=NO;' in s
assert 'state.tintOverlay.userInteractionEnabled=NO;' in s
assert 'state.lightOverlay removeFromSuperview' in s
assert 'if (old && fabs(old.alpha)<0.0001) old.alpha=state.nativeBackdropAlpha;' in s
assert 'if (backdrop && fabs(backdrop.alpha)<0.0001) backdrop.alpha=state.nativeBackdropAlpha;' in s
assert 'NGDrawOutline(values)' in s and 'NGApplyContour(host,state.lightOverlay.layer,state);' in s
assert 'host.opaque=NO;' in s and 'host.contentView.opaque=NO;' in s
assert 'gaussianBlur' not in s and 'inputRadius' not in s and 'CAFilter' not in s
assert 'CornerRadius' in s and 'CornerShape' in s
apply=s.split('static void NGApply(UIVisualEffectView *host) {',1)[1].split('\nstatic void (*NGOriginalLayout)',1)[0]
assert apply.index('UIBlurEffectStyleLight') < apply.index('host.backgroundColor=UIColor.clearColor;')
assert 'NGKeyboardBackdrop(host)' not in apply
assert 'if (!backdropLayer) return;' not in apply
assert 'static void NGHostMoved(' in s and 'didMoveToWindow' in s and 'didMoveToSuperview' in s
assert 'state.nativeContent!=host.contentView' in s
root=plistlib.loads((P/'iOS27Animations/Prefs/Resources/KeyboardGlass.plist').read_bytes())['items']
assert not any(x.get('key')=='GaussianBlurStrength' for x in root)
assert [x['key'] for x in root if x.get('cell')=='PSSliderCell']==['SystemAlpha','CornerRadius','CornerShape']
assert next(x for x in root if x.get('key')=='SystemAlpha')['default']==1.0
assert not (P/'iOS27Animations/KeyboardGlass/BackgroundBlur.h').exists()
print('PASS: system Light blur, ownership-aware restore, native rounded contour, opacity/radius/shape controls; no custom Gaussian filter')
