"""Source contract for the native Light blur and rounded contour. No UIKit runtime claim."""
from pathlib import Path
import plistlib
P=Path(__file__).resolve().parents[1]
s=(P/'iOS27Animations/KeyboardGlass/KeyboardBackground.m').read_text()
assert 'UIBlurEffectStyleLight' in s
assert 'gaussianBlur' not in s and 'inputRadius' not in s and 'CAFilter' not in s
assert 'host.effect=light;' in s and 'state.appliedEffect=host.effect;' in s
assert 'host.effect=state.nativeEffect;' in s and 'if (layer.mask && layer.mask!=state.contourMask) return;' in s
assert 'NGDrawOutline(values)' in s and 'NGApplyContour(host,layer,state);' in s
assert 'CornerRadius' in s and 'CornerShape' in s
apply=s.split('static void NGApply(UIVisualEffectView *host) {',1)[1].split('\nstatic void (*NGOriginalLayout)',1)[0]
assert apply.index('host.effect=light;') < apply.index('if (!layer) return;')
assert 'if (!state.appliedEffect)' in apply
assert 'layer=NGKeyboardBackdrop(host);' in apply
assert 'if (host && state.appliedEffect && host.effect==state.appliedEffect) host.effect=state.nativeEffect;' in s
root=plistlib.loads((P/'iOS27Animations/Prefs/Resources/KeyboardGlass.plist').read_bytes())['items']
assert not any(x.get('key')=='GaussianBlurStrength' for x in root)
assert [x['key'] for x in root if x.get('cell')=='PSSliderCell']==['SystemAlpha','CornerRadius','CornerShape']
assert next(x for x in root if x.get('key')=='SystemAlpha')['default']==1.0
assert not (P/'iOS27Animations/KeyboardGlass/BackgroundBlur.h').exists()
print('PASS: system Light blur, ownership-aware restore, native rounded contour, opacity/radius/shape controls; no custom Gaussian filter')
