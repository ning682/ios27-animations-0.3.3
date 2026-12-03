from pathlib import Path
import subprocess,tempfile,plistlib
P=Path(__file__).resolve().parents[1]
code=r'''#include "MaterialBlurKernel.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
 uint8_t original[33*33*4], image[sizeof(original)];
 memset(original,0,sizeof(original));
 for(int c=0;c<4;c++) original[(16*33+16)*4+c]=255;
 memcpy(image,original,sizeof(image));
 assert(NGBlurRGBA(image,33,33,33*4,0));assert(memcmp(image,original,sizeof(image))==0);
 assert(NGBlurRGBA(image,33,33,33*4,2));
 int peak=image[(16*33+16)*4+3];assert(peak>0&&peak<255);
 assert(image[(16*33+15)*4+3]>0);
 for(int y=0;y<33;y++)for(int x=0;x<33;x++) {
  int o=(y*33+x)*4;assert(image[o]<=image[o+3]&&image[o+1]<=image[o+3]&&image[o+2]<=image[o+3]);
  assert(abs(image[o+3]-image[((32-y)*33+x)*4+3])<=1);
 }
 memcpy(image,original,sizeof(image));assert(NGBlurRGBA(image,33,33,132,4));assert(image[(16*33+16)*4+3]<peak);
 memset(image,80,sizeof(image));assert(NGBlurRGBA(image,33,33,132,2));
 for(unsigned i=0;i<sizeof(image);i++)assert(image[i]==80);
 assert(!NGBlurRGBA(image,33,33,131,2));assert(!NGBlurRGBA(image,33,33,132,NAN));
 puts("PASS: production Gaussian zero identity, impulse spreading, symmetry, premultiplied color, strength, uniform preservation and invalid input");return 0;
}
'''
with tempfile.TemporaryDirectory() as t:
 f=Path(t)/'blur.c';exe=Path(t)/'blur';f.write_text(code)
 subprocess.run(['cc','-O2','-Wall','-Wextra','-Werror','-I',str(P/'iOS27Animations/KeyboardGlass'),str(f),'-lm','-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)
s=(P/'iOS27Animations/KeyboardGlass/KeyboardBackground.m').read_text()
assert 'NGBlurMaterial(' not in s and 'UIImageView' not in s and 'host.effect=' not in s
assert 'NSClassFromString(@"CABackdropLayer")' in s and '@"gaussianBlur"' in s
assert 'layer.filters=@[filter]' in s and 'layer.filters=state.nativeFilters' in s
assert 'NGGaussianRadius=42.0*NGNumber(NGCopyPreference(@"GaussianBlurStrength")' in s
assert 'NGDrawOutline(values)' in s and 'NGDrawGlass(' not in s
assert 'if (layer.mask && layer.mask!=state.contourMask) return;' in s
assert 'layer.mask==state.contourMask) layer.mask=nil;' in s
assert 'NGApplyContour(host,layer,state);' in s
assert not (P/'iOS27Animations/KeyboardGlass/BackgroundBlur.h').exists()
assert 'static void NGInstallBackdropHook(void)' in s and s.count('NGInstallBackdropHook();')>=2
assert 'static BOOL installed=NO' in s
assert s.index('static void NGInstallBackdropHook(void)')<s.index('__attribute__((constructor))')
mk=(P/'iOS27Animations/Makefile').read_text()
import os
expected_arch = 'arm64' if os.environ.get('PACKAGE_SCHEME') == 'rootless' else 'arm64e'
assert 'TARGET := iphone:clang:latest:16.0' in mk and f'ARCHS = {expected_arch}' in mk
assert 'NGApplyConfigAccessProfile("KeyboardGlass_ReadConfig")' in (P/'iOS27Animations/KeyboardGlass/GlassPreferences.h').read_text()
root=plistlib.loads((P/'iOS27Animations/Prefs/Resources/KeyboardGlass.plist').read_bytes())['items']
assert next(v for v in root if v.get('key')=='GaussianBlurStrength')['default'] == 50
assert not any(v.get('key') in ('BlurEnabled','BlurStrength','Skin','MaterialBlurEnabled','MaterialBlurStrength') for v in root)
print('PASS: existing compositor backdrop Gaussian, no skin rendering; iOS16 minimum, distinct rootless/RootHide architecture, paths and read policies. Device behavior not yet verified.')
