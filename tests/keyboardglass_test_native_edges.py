#!/usr/bin/env python3
"""Frozen NPG oracle vs production C math + native-only source contracts.

Run before replacing the main implementation:
  python3 tests/keyboardglass_test_native_edges.py --source /var/minis/workspace/keyboard-native-new.m
After replacement, omit --source. Requires only Python 3 and a C11 compiler.
Optional --reference /tmp/npgsrc/NPGGlassPlatterView.m verifies fixture provenance.
Only temporary C executables are built. No app build, UIKit execution, simulator,
CoreGraphics/image-compositing, device visual, or allocation-of-UIImage claim.
"""
from pathlib import Path
import argparse
import hashlib
import os
import re
import shlex
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = ROOT / "iOS27Animations/KeyboardGlass/KeyboardBackground.m"
HEADER = ROOT / "iOS27Animations/KeyboardGlass/GlassPlatterEdges.h"
TOKENS = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|@?"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')


def definition(source, name):
    """Balanced definition; skip prototypes and braces in comments/literals."""
    match = re.search(r"static\s+[\w\s*]+\b" + re.escape(name) + r"\s*\([^;{]*\)\s*\{", source)
    if not match:
        raise AssertionError("Missing production definition: " + name)
    depth = 0
    for token in TOKENS.finditer(source, source.index("{", match.start())):
        if token.group() == "{":
            depth += 1
        elif token.group() == "}":
            depth -= 1
            if depth == 0:
                return source[match.start():token.end()]
    raise AssertionError("Unbalanced definition: " + name)


def without_comments(source):
    return re.sub(r'//[^\n]*|/\*[\s\S]*?\*/|@?"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',
                  lambda m: " " if m[0].startswith(("//", "/*")) else m[0], source)


# FROZEN TEST FIXTURE, NOT GENERATED FROM THE NEW PRODUCTION IMPLEMENTATION.
# Attribution: Ning, ning682/NotificationPlatterGlass, NPGGlassPlatterView.m,
# stable 0.2.2 (commit recorded by the port: 54d9429c49c245fe32b87a99e428184171f26789).
# 0.2.3 uses the same pixel formulas. Fixture copied verbatim from supplied
# /tmp/npgsrc/NPGGlassPlatterView.m (control: Version 0.2.2); full supplied file
# SHA256 4fbe9f20c8a77ed7bf6dd2c525974d83dc12250626300ed408c8741992e32dc8.
# Only the two functions, struct, intensity constant and profiles are retained.
# Upstream has no separate license file in the supplied tree: preserve attribution;
# inclusion here does not assert a new/relicensed license for upstream code.
REFERENCE = r'''
static const CGFloat kEdgeRimIntensity = 2.00;
static CGFloat NPGCoverage(CGFloat distance, CGFloat nx, CGFloat ny) {
    CGFloat major = MAX(fabs(nx), fabs(ny)), minor = MIN(fabs(nx), fabs(ny));
    CGFloat outer = (major + minor) / 2.0, off = fabs(distance);
    if (off >= outer) return distance < 0 ? 1 : 0;
    if (off <= (major - minor) / 2.0 || minor < 0.0001) return MIN(MAX(0.5 - distance / major, 0), 1);
    CGFloat tail = outer - off, area = tail * tail / (2.0 * major * minor);
    return distance < 0 ? 1 - area : area;
}

typedef struct {
    uint8_t shadeAlpha;
    uint8_t glowValue;
} NPGEdgePixel;

static NPGEdgePixel NPGMakeEdgePixel(CGFloat dx, CGFloat dy, CGFloat qx, CGFloat qy,
                                     CGFloat radius, CGFloat widthScale, CGFloat lightScale,
                                     BOOL dark, BOOL antialias, const CGFloat *profile,
                                     NSInteger profileCount) {
    CGFloat ox = MAX(qx, 0), oy = MAX(qy, 0), len = sqrt(ox * ox + oy * oy);
    CGFloat dist = len + MIN(MAX(qx, qy), 0) - radius;
    CGFloat nx = 0, ny = dy < 0 ? -1 : 1;
    if (len > 0.0001) { nx = (dx < 0 ? -1 : 1) * ox / len; ny = (dy < 0 ? -1 : 1) * oy / len; }
    else if (qx > qy) { nx = dx < 0 ? -1 : 1; ny = 0; }
    CGFloat side = pow(nx * nx, 3), vertical = pow(ny * ny, 0.8), shade = 0, glow = 0;
    if (antialias) {
        CGFloat inside = NPGCoverage(dist, nx, ny);
        CGFloat near = NPGCoverage(dist - widthScale, nx, ny);
        CGFloat far = NPGCoverage(dist - 2.0 * widthScale, nx, ny);
        CGFloat firstBand = dark ? (0.70 * side) : (0.12 + 0.23 * side);
        CGFloat secondBand = dark ? (0.34 * side) : (0.06 + 0.11 * side);
        shade = (near - inside) * firstBand + (far - near) * secondBand;
        if (inside > 0) {
            CGFloat depth = MAX(-dist, 0), p = depth / MAX(widthScale, 0.1) - 0.5, gl = 0;
            if (p < profileCount - 1) {
                if (p <= 0) gl = profile[0];
                else { NSInteger i = (NSInteger)p; CGFloat f = p - i; gl = profile[i] + (profile[i + 1] - profile[i]) * f; }
            }
            glow = gl * vertical * inside * lightScale * kEdgeRimIntensity;
            if (ny < 0) shade += 0.016 * exp(-pow((depth - 33 * widthScale) / (18 * widthScale), 2)) * ny * ny * inside;
            shade += 0.021 * exp(-pow(depth / (35 * widthScale), 2)) * nx * nx * inside;
        }
    }
    NPGEdgePixel pixel;
    pixel.shadeAlpha = (uint8_t)(MIN(MAX(shade * lightScale * 1.15, 0), 1) * 255);
    pixel.glowValue = (uint8_t)(MIN(MAX(glow, 0), 255));
    return pixel;
}
static const CGFloat darkProfile[] = {53,38,25,10,8,7,6,5,4,4,3,3,2,2,2,1,1};
static const CGFloat lightProfile[] = {43,30,17,6,4,3,2,2,1,1};
'''


def native_contract(source):
    """Conservative source guard, not an ObjC alias-analysis/runtime proof.

    All material setters are rejected, even on aliases, except our own named
    overlay layers. Additional class targets/selectors/imports fail closed.
    """
    text = without_comments(source)
    # Candidate visibility is a separately audited, explicitly restored feature.
    # It may not leak back into the material/outer-perimeter implementation.
    text = text.replace('#import "CandidateFeatures.h"', '')
    for restored in ("NGHideCandidateControls", "NGHideCandidateHighlight", "NGRefreshCandidateControls",
                     "NGRefreshCandidateHighlight", "NGInstallCandidateHooks",
                     "HideCandidateControls", "HideCandidateHighlight"):
        text = text.replace(restored, "RestoredVisibilityFeature")
    # Only these two runtime-availability-gated UIKit trait APIs are allowed;
    # arbitrary selector strings and dynamic native-property writes still fail.
    for selector in ('registerForTraitChanges:withHandler:', 'unregisterForTraitChanges:'):
        text = text.replace('NSSelectorFromString(@"' + selector + '")', 'AllowedTraitSelector')
    errors = []
    imports = re.findall(r'^\s*#\s*(?:import|include)\s*[<"]([^>"\n]+)[>"]', text, re.M)
    allowed = {"UIKit/UIKit.h", "QuartzCore/QuartzCore.h", "objc/runtime.h", "dlfcn.h",
               "GlassPreferences.h", "GlassPlatterEdges.h", "KeyboardContourMath.h",
               "KeyboardContour.h", "KeyboardRegion.h", "KeyboardInputPolicy.h", "CandidateFeatures.h", "objc/message.h"}
    if set(imports) - allowed:
        errors.append("legacy/unapproved import: " + repr(sorted(set(imports) - allowed)))
    if "GlassPlatterEdges.h" not in imports:
        errors.append("missing production edge-math import")
    banned = r'\b(?:UIBlurEffect\w*|UIVibrancyEffect\w*|_?UIBackdropView\w*|CABackdropLayer|CAFilter|NGGlassRaster\w*|NGGlassRenderer\w*|NGMaterial\w*|NGApplyAuxiliaryBackground|NGIsAuxiliaryKeyboardBackground|NGSystemAlpha)\b|\b\w*(?:Candidate|InputAssistant)\w*\b'
    if re.search(banned, text):
        errors.append("replacement material, candidate/assistant hook or legacy owner present")
    if re.search(r'\b(?:setValue|setValuesForKeysWithDictionary|performSelector|NSSelectorFromString|method_setImplementation|class_replaceMethod|MSHookFunction)\b', text):
        errors.append("dynamic mutation/hook escape hatch")
    # Reads are legal. Writes to any receiver, including aliases, are not.
    props = ("effect|alpha|opacity|mask|maskView|filters|backgroundFilters|compositingFilter|"
             "backgroundColor|backgroundContents|opaque|clipsToBounds|masksToBounds|"
             "cornerRadius|cornerCurve|frame|bounds|hidden|userInteractionEnabled|transform|sublayerTransform")
    code = re.sub(r'@?"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', '""', text)
    assignment = r'(?:=(?!=)|[+*/&|^-]=|\+\+|--)'
    owned_write = r'\b(?:state|active)\s*\.\s*(?:root|shade|glow|shadow)\s*\.\s*(?:' + props + r')\s*' + assignment
    remaining_writes = re.sub(owned_write, '[ownedWrite]', code)
    for m in re.finditer(r'\.\s*(' + props + r')\s*' + assignment, remaining_writes):
        errors.append("native property write: " + m[0])
    protected = {"set" + prop[0].upper() + prop[1:] for prop in props.split("|")}
    # Remove only explicitly owned setters, then reject every remaining material
    # setter token. This also catches [[host layer] setMask:...] / cast receivers.
    setters = re.sub(r'\[\s*(?:state|active)\s*\.\s*(?:root|shade|glow|shadow)\s+_?set[A-Z]\w*\s*:', '[owned:', code)
    for m in re.finditer(r'\b(_?set[A-Z]\w*)\s*:', setters):
        if m[1].lstrip("_") in protected:
            errors.append("native setter: " + m[0])
    filter_writes = re.findall(r'\[\s*([^\[\]\n]+?)\s+setCompositingFilter\s*:\s*([^\]]+)\]', text)
    if filter_writes != [("state.glow", '@"plusL"')]:
        errors.append("only owned glow plusL compositing is allowed")
    targets = re.findall(r'NSClassFromString\s*\(\s*@"([^"]+)"\s*\)', text)
    if targets != ["UIInputSetHostView", "UIKBBackdropView"]:
        errors.append("only the outer input host and backdrop observer may be hook targets")
    selectors = re.findall(r'@selector\s*\(\s*([^)]*?)\s*\)', text)
    permitted = {"layoutSubviews", "didMoveToWindow", "didMoveToSuperview", "traitCollectionDidChange:"}
    if set(selectors) != permitted or any(selectors.count(s) != 1 for s in permitted):
        errors.append("hook selectors must be four explicitly validated lifecycle methods")
    if re.findall(r'\bhook\s*\(([^;]+)\);', text) != ["cls,selectors[j],replacements[i][j],slot"]:
        errors.append("hook installation differs from two-class observed-host contract")
    for needle in ("isSubclassOfClass:UIView.class", "method_getNumberOfArguments(method)!=(trait?3u:2u)",
                   'strcmp(type,"v")==0', "method_copyArgumentType(method,2)", "arg[0]=='@'",
                   "NGFindHost(host)!=host", "done[i][j]=YES;hook(",
                   "[state.root removeFromSuperlayer]", "state.appliedKey isEqual:key",
                   "objc_setAssociatedObject(host,NGEdgeStateKey,nil", "active.generation!=generation",
                   "objc_getAssociatedObject(current,NGEdgeStateKey)!=active", "!current.window"):
        if re.sub(r'\s+', '', needle) not in re.sub(r'\s+', '', text):
            errors.append("missing ownership/lifecycle guard: " + needle)
    # Source contracts complement (not replace) the executable lifecycle stand-ins.
    apply = without_comments(definition(source, "NGApply"))
    observe = without_comments(definition(source, "NGObserveView"))
    request = without_comments(definition(source, "NGRequestEdges"))
    if "NGFindHost(host)!=host" not in apply.replace(" ", ""):
        errors.append("edge owner must be the outer input host, never a local backdrop")
    if "NGApply(view)" in observe.replace(" ", "") or "NGEdgeStateKey" in observe:
        errors.append("backdrop observer must not own or render an independent perimeter")
    if re.search(r'(?:shade|glow)\s*\.\s*hidden\s*=\s*YES|\.contents\s*=\s*(?:nil|NULL)', request):
        errors.append("in-flight refresh must preserve the last complete image pair")
    if "state.root.hidden=NO" not in apply or "state.root.hidden=host.hidden" in apply:
        errors.append("root visibility must inherit native visibility without latching")
    for needle in ("host.layer.sublayers.lastObject!=state.root", "active.appliedKey=key",
                   "active.failures<3", "active.retryAfter=CACurrentMediaTime()+1",
                   "NGApply(current);", "NGOriginalTrait[N](self,cmd,previous);NGObserveView(self)"):
        if needle not in text:
            errors.append("missing whole-keyboard/color-recovery contract: " + needle)
    prefs = re.findall(r'NGCopyPreference\s*\(\s*@"([^"]+)"', text)
    if prefs.count("KeyboardGlassEnabled") != 1 or set(prefs) - {"KeyboardGlassEnabled", "EdgeBrightnessPercent", "EdgeThicknessPercent", "RestoredVisibilityFeature"}:
        errors.append("only enable/edge and the two restored visibility preferences may be read")
    for interface in re.finditer(r'@interface\s+(\w+)[\s\S]*?@end', text):
        names = [re.search(r'(\w+)\s*;\s*$', p)[1]
                 for p in re.findall(r'@property\b[^;]+;', interface[0])]
        if len(names) != len(set(names)):
            errors.append("duplicate ObjC property declaration in " + interface[1])
    for needle in ("!NGSystemKeyboardMode()", "NGVisibleKeyboardRegion(host,&rect)", "state.root.frame=rect;",
                   "state.region=rect;", "CGRectMake(0,0,rect.size.width,rect.size.height)"):
        if needle not in apply.replace(" ", ""):
            errors.append("missing verified visible keyboard region: " + needle)
    if "state.root.frame=host.bounds" in apply.replace(" ", "") or "NGApplyContour(" in apply:
        errors.append("full-screen host frame/mask must never define keyboard geometry")
    return errors


C_PREFIX = r'''
#include <math.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
typedef double CGFloat;
typedef int BOOL;
typedef long NSInteger;
#define YES 1
#define NO 0
#define MAX(a,b) ((a)>(b)?(a):(b))
#define MIN(a,b) ((a)<(b)?(a):(b))
#include "GlassPlatterEdges.h"
#include "KeyboardContourMath.h"
_Static_assert(sizeof(NGGlassPlatterEdgePixel)==2,"edge pixel layout");
static unsigned long long checks, pixels, bytes, mismatches;
static int failures;
#define CHECK(c) do { checks++; if(!(c)){fprintf(stderr,"FAIL C line %d: %s\n",__LINE__,#c);failures++;} } while(0)
static void *required(size_t n){void *p=malloc(n);if(!p){fputs("test harness OOM\n",stderr);exit(2);}return p;}
static uint32_t seed=0x022023;
static double random01(void){seed=1664525u*seed+1013904223u;return seed/4294967296.;}
'''

C_TESTS = r'''
static void coverage_checks(void){
    for(int a=0;a<360;a++){
        double angle=a*3.14159265358979323846/180.,nx=cos(angle),ny=sin(angle);
        double major=MAX(fabs(nx),fabs(ny)),minor=MIN(fabs(nx),fabs(ny));
        double edge=(major+minor)/2.,join=(major-minor)/2.;
        double ds[]={-2,-1,-edge,nextafter(-edge,-INFINITY),nextafter(-edge,INFINITY),
            -join,nextafter(-join,-INFINITY),nextafter(-join,INFINITY),-0.0,0.0,
            join,nextafter(join,-INFINITY),nextafter(join,INFINITY),edge,
            nextafter(edge,-INFINITY),nextafter(edge,INFINITY),1,2};
        for(size_t i=0;i<sizeof(ds)/sizeof(*ds);i++){
            double p=NGGlassPlatterCoverage(ds[i],nx,ny),r=NPGCoverage(ds[i],nx,ny);
            CHECK(memcmp(&p,&r,sizeof p)==0);CHECK(isfinite(p)&&p>=0&&p<=1);
        }
    }
    // Branch near-zero normals explicitly, including the all-zero guard.
    double normals[]={0,0.00001,0.00009999,0.0001,0.00010001,0.6,0.8,1};
    for(size_t i=0;i<8;i++)for(size_t j=0;j<8;j++)for(int d=-20;d<=20;d++){
        double p=NGGlassPlatterCoverage(d/20.,normals[i],normals[j]);
        double r=NPGCoverage(d/20.,normals[i],normals[j]);
        CHECK(memcmp(&p,&r,sizeof p)==0);
    }
}
static void pixel_check(double dx,double dy,double qx,double qy,double radius,
                        double width,double light,int dark){
    const double *profile=dark?darkProfile:lightProfile;NSInteger count=dark?17:10;
    NGGlassPlatterEdgePixel p=NGGlassPlatterMakeEdgePixel(dx,dy,qx,qy,radius,width,light,dark,profile,count);
    NPGEdgePixel r=NPGMakeEdgePixel(dx,dy,qx,qy,radius,width,light,dark,YES,profile,count);
    CHECK(p.shadeAlpha==r.shadeAlpha);CHECK(p.glowValue==r.glowValue);
    CHECK(memcmp(&p,&r,2)==0);
}
static void pixel_checks(void){
    const double thresholds[]={-80,-60,-35,-33,-17.5,-16.5,-9.5,-1.5,-0.5,
        -0.00010001,-0.0001,-0.00009999,0,0.00009999,0.0001,0.00010001,0.5,1,2};
    const double rs[]={0,14,40};
    for(int dark=0;dark<2;dark++)for(int ri=0;ri<3;ri++)
        for(size_t i=0;i<sizeof(thresholds)/sizeof(*thresholds);i++)
            for(size_t j=0;j<sizeof(thresholds)/sizeof(*thresholds);j++){
                double qx=thresholds[i],qy=thresholds[j],radius=rs[ri];
                pixel_check(qx,qy,qx,qy,radius,1,1,dark);
                pixel_check(-qx,-qy,qx,qy,radius,1,1,dark);
            }
    // Fixed-seed inputs independently vary width, intensity, normal and radius.
    const double ws[]={0.1,0.5,1,1.5,2};
    const double ls[]={0,0.25,1,1.75};
    for(int n=0;n<24000;n++){
        double dx=(random01()-.5)*400,dy=(random01()-.5)*400,radius=random01()*120;
        pixel_check(dx,dy,fabs(dx)-random01()*150,fabs(dy)-random01()*150,
                    radius,ws[n%5],ls[n%4],n%2);
    }
}
static void compare_image(double width,double height,double radius,double scale,
                          int dark,double shiftX,double shiftY,double bandWidth,double brightness){
    int w=(int)round((width+6)*scale),h=(int)round((height+6)*scale);
    double cx=(3+width/2)*scale+shiftX,cy=(3+height/2)*scale+shiftY;
    double hw=width*scale/2,hh=height*scale/2,r=MIN(radius,MIN(width,height)/2)*scale;
    size_t length=(size_t)w*(size_t)h*4;
    unsigned char *s=required(length+32),*g=required(length+32);
    unsigned char *rs=required(length),*rg=required(length);
    memset(s,0xa5,length+32);memset(g,0xa5,length+32);
    memset(s+16,0,length);memset(g+16,0,length);memset(rs,0,length);memset(rg,0,length);
    CHECK(NGGlassPlatterRender(w,h,cx,cy,hw,hh,r,bandWidth,brightness,dark,s+16,g+16)==YES);
    const double *profile=dark?darkProfile:lightProfile;NSInteger count=dark?17:10;
    // Deliberately naive oracle: no flat reuse, symmetry, zero-core or production writer.
    for(int y=0;y<h;y++)for(int x=0;x<w;x++){
        double dx=x+.5-cx,dy=y+.5-cy,qx=fabs(dx)-(hw-r),qy=fabs(dy)-(hh-r);
        NPGEdgePixel p=NPGMakeEdgePixel(dx,dy,qx,qy,r,bandWidth,brightness,dark,YES,profile,count);
        size_t off=((size_t)y*(size_t)w+(size_t)x)*4;
        rs[off+3]=p.shadeAlpha;
        rg[off]=p.glowValue;rg[off+1]=p.glowValue;rg[off+2]=p.glowValue;rg[off+3]=p.glowValue;
    }
    unsigned long long before=mismatches;
    for(size_t i=0;i<length;i++){
        if(s[16+i]!=rs[i] || g[16+i]!=rg[i]){
            if(mismatches-before<3)fprintf(stderr,
                "DIFF size=%.6gx%.6g radius=%g scale=%g dark=%d shift=%g,%g xy=%zu,%zu channel=%zu shade=%u/%u glow=%u/%u\n",
                width,height,radius,scale,dark,shiftX,shiftY,(i/4)%(size_t)w,(i/4)/(size_t)w,i%4,
                s[16+i],rs[i],g[16+i],rg[i]);
            mismatches++;
        }
    }
    CHECK(mismatches==before);
    for(int i=0;i<16;i++){
        CHECK(s[i]==0xa5 && g[i]==0xa5);
        CHECK(s[16+length+i]==0xa5 && g[16+length+i]==0xa5);
    }
    pixels+=(unsigned long long)w*(unsigned long long)h;bytes+=2*length;
    free(s);free(g);free(rs);free(rg);
}
static void render_checks(void){
    const double radii[]={0,14,40};
    const double sizes[][2]={{96,84},{161.25,97.625},{140.5,140.25}};
    int images=0;
    for(int dark=0;dark<2;dark++)for(int r=0;r<3;r++)for(int scale=1;scale<=3;scale++)
        for(int z=0;z<3;z++){
            compare_image(sizes[z][0],sizes[z][1],radii[r],scale,dark,0,0,1,1);images++;
        }
    // Deep zero core, non-central/asymmetric body, tiny allocation, odd width.
    for(int dark=0;dark<2;dark++){
        compare_image(320.125,224.25,0,3,dark,0,0,1,1);
        compare_image(320,224,40,1,dark,.3125,-.1875,1,1);
        compare_image(.25,.5,0,1,dark,0,0,1,1);
        compare_image(95,85,40,1,dark,0,0,1,1);images+=4;
        for(int band=0;band<2;band++)for(int light=0;light<3;light++){
            compare_image(161.25,97.625,40,3,dark,0,0,band?1.5:0.5,light/2.);images++;
        }
    }
    unsigned char s[8],g[8];memset(s,0x5a,sizeof s);memset(g,0x5a,sizeof g);
    CHECK(!NGGlassPlatterRender(0,1,0,0,0,0,0,1,1,NO,s,g));
    CHECK(!NGGlassPlatterRender(1,0,0,0,0,0,0,1,1,NO,s,g));
    CHECK(!NGGlassPlatterRender(-1,1,0,0,0,0,0,1,1,NO,s,g));
    CHECK(!NGGlassPlatterRender(1,-1,0,0,0,0,0,1,1,NO,s,g));
    CHECK(!NGGlassPlatterRender(1,1,0,0,0,0,0,1,1,NO,NULL,g));
    CHECK(!NGGlassPlatterRender(1,1,0,0,0,0,0,1,1,NO,s,NULL));
    for(int i=0;i<8;i++)CHECK(s[i]==0x5a && g[i]==0x5a);
    printf("RASTER: %d images, %llu pixels, %llu BGRA bytes, %llu mismatching byte positions\n",images,pixels,bytes,mismatches);
}
'''

C_ALLOC = r'''
// Stand-ins for the extracted raw-buffer prefix ONLY, not for UIKit or CG.
typedef struct {CGFloat width,height;} CGSize;
static CGSize CGSizeMake(CGFloat w,CGFloat h){return (CGSize){w,h};}
static int allocation_calls,fail_at,live_buffers,free_calls;
static void *fault_calloc(size_t count,size_t length){
    allocation_calls++;if(allocation_calls==fail_at)return NULL;
    void *p=calloc(count,length);if(p)live_buffers++;return p;
}
static void fault_free(void *p){if(p){free_calls++;live_buffers--;free(p);}}
#define calloc fault_calloc
#define free fault_free
'''


def allocation_prefix(source):
    """Compile the actual allocation/validation/render prefix, not a rewritten model.

    ObjC return type/nil become BOOL/NO; CG image creation is deliberately outside
    this harness. Cleanup appended only for the successful raw-buffer path.
    """
    body = without_comments(definition(source, "NGMakeEdgeImages"))
    boundary = re.search(r'CGColorSpaceRef\s+space\s*=', body)
    if not boundary:
        raise AssertionError("Cannot locate raw buffer/CoreGraphics boundary")
    signature = body[:body.index("{")]
    argc = signature[signature.index("(")+1:signature.rindex(")")].count(",") + 1
    if argc not in (4, 6, 7):
        raise AssertionError("Unrecognized production raw-buffer signature")
    extra = ",1.0,0.5,2.0" if argc == 7 else ",1.0,0.5" if argc == 6 else ""
    adapter = ("static BOOL RawAllocationDefault(CGSize s,CGFloat r,CGFloat scale,BOOL dark){"
               "return RawAllocationPrefix(s,r,scale,dark" + extra + ");}\n")
    body = body[:boundary.start()]
    body, n = re.subn(r'static\s+NGKeyboardEdgeImages\s*\*\s*NGMakeEdgeImages',
                      'static BOOL RawAllocationPrefix', body, count=1)
    if n != 1 or "calloc" not in body or "NGKeyboardRenderEdges" not in body:
        raise AssertionError("Allocation harness must retain production allocation and render")
    body = re.sub(r'\bnil\b', "NO", body)
    return body + "free(shade);free(glow);return ok;\n}\n" + adapter


C_ALLOC_TESTS = r'''
#undef calloc
#undef free
static void allocation_checks(void){
    for(int failed=1;failed<=2;failed++){
        allocation_calls=free_calls=live_buffers=0;fail_at=failed;
        CHECK(!RawAllocationDefault(CGSizeMake(96,84),14,2,NO));
        CHECK(allocation_calls==2);CHECK(live_buffers==0);CHECK(free_calls==1);
    }
    fail_at=0;allocation_calls=free_calls=live_buffers=0;
    CHECK(RawAllocationDefault(CGSizeMake(96,84),14,2,YES));
    CHECK(allocation_calls==2 && free_calls==2 && live_buffers==0);
    const double invalid[][3]={{NAN,84,1},{96,INFINITY,1},{-100,84,1},{96,84,0},
        {96,84,-1},{96,84,NAN},{96,84,INFINITY},{9000,84,1},{4000,4000,1}};
    for(size_t i=0;i<sizeof(invalid)/sizeof(*invalid);i++){
        allocation_calls=free_calls=live_buffers=0;
        CHECK(!RawAllocationDefault(CGSizeMake(invalid[i][0],invalid[i][1]),14,invalid[i][2],NO));
        CHECK(allocation_calls==0 && free_calls==0 && live_buffers==0);
    }
    puts("ALLOC: real production C prefix; first/second calloc failure, cleanup, size/scale rejection (not UIKit)");
}
int main(void){
    coverage_checks();pixel_checks();render_checks();allocation_checks();
    printf("%s: %llu C checks, %d failures\n",failures?"FAIL":"PASS",checks,failures);
    return failures?1:0;
}
'''


class NativeEdgeRegression(unittest.TestCase):
    source_path = DEFAULT_SOURCE
    header_path = HEADER
    reference_path = None

    @classmethod
    def setUpClass(cls):
        cls.source = cls.source_path.read_text()
        if not cls.header_path.is_file():
            raise AssertionError("Missing production math header: " + str(cls.header_path))

    def test_frozen_reference(self):
        # The frozen fixture must not silently follow edits in production math.
        self.assertEqual(hashlib.sha256(REFERENCE.encode()).hexdigest(), REFERENCE_SHA256)
        if self.reference_path:
            original = self.reference_path.read_text()
            for name in ("NPGCoverage", "NPGMakeEdgePixel"):
                self.assertEqual(definition(REFERENCE, name), definition(original, name), name)
            for name in ("kEdgeRimIntensity", "darkProfile", "lightProfile"):
                pattern = r'static const CGFloat ' + name + r'(?:\[\])?\s*=\s*[^;]+;'
                self.assertEqual(re.search(pattern, REFERENCE)[0], re.search(pattern, original)[0], name)
            print("FIXTURE: verbatim original functions/profiles verified against", self.reference_path, flush=True)

    def test_native_only_contract(self):
        self.assertEqual(native_contract(self.source), [])

    def test_contract_rejects_regressions(self):
        # Compare diagnostic deltas: a real baseline failure must not make all
        # mutation checks pass vacuously. The baseline has its own test above.
        baseline = native_contract(self.source)
        mutations = [
            'host.effect = nil;', '[host setEffect:nil];', 'host.alpha = 0.2;',
            '[host setAlpha:0.2];', '[[host layer] setMask:nil];',
            '[(UIView *)alias setBackgroundColor:nil];', '(host).alpha = 0.3;',
            '[(id)host layer].mask = nil;', 'host.layer.opacity *= 0.3;',
            'host.layer.mask = state.root;', '[alias setMask:nil];',
            'child.backgroundColor = UIColor.clearColor;', '[child setBackgroundColor:nil];',
            'host.layer.filters = @[];', '[alias setFilters:nil];',
            'host.layer.compositingFilter = @"plusL";', 'host.clipsToBounds = NO;',
            'host.userInteractionEnabled=NO;', '[host setUserInteractionEnabled:NO];',
            'host.layer.cornerRadius = 14;', 'host.hidden = YES;',
            'UIBlurEffect *replacement;', '#import "Material.h"', '#import "GlassRenderer.h"',
            '#import "CandidateControls.h"', 'Class c=NSClassFromString(@"TUICandidateView");',
            'hook(cls,@selector(setAlpha:),(IMP)NGLayout,NULL);',
            '[host setValue:@0 forKey:@"alpha"];',
        ]
        for mutation in mutations:
            with self.subTest(mutation=mutation):
                changed = native_contract(self.source + "\n" + mutation)
                self.assertTrue(set(changed) - set(baseline), mutation)
        # Reads and comments are not writes; preserve the native inspection path.
        for benign in ('CGFloat a=host.alpha;', 'id m=host.layer.mask;',
                       '// host.effect=nil; UIBlurEffect; CandidateControls.h\n',
                       '/* child.backgroundColor=nil; */'):
            with self.subTest(benign=benign):
                self.assertEqual(native_contract(self.source + "\n" + benign), baseline)

    def test_whole_keyboard_contract_rejects_old_behavior(self):
        baseline = set(native_contract(self.source))
        mutants = [
            ("if(NGFindHost(host)!=host)return;", ""),
            ("!NGSystemKeyboardMode() || !host.window", "!host.window"),
            ("!NGVisibleKeyboardRegion(host,&rect)", "NO"),
            ("state.root.frame=rect;", "state.root.frame=host.bounds;"),
            ("state.root.hidden=NO;", "state.root.hidden=host.hidden;"),
            ("    state.inFlight=YES;", "    state.inFlight=YES;state.shade.hidden=YES;"),
            ("active.appliedKey=key;", "active.key=key;"),
            ("host.layer.sublayers.lastObject!=state.root", "NO"),
            ("NGOriginalTrait[N](self,cmd,previous);NGObserveView(self)",
             "NGOriginalTrait[N](self,cmd,previous)"),
        ]
        for old, new in mutants:
            with self.subTest(old=old):
                self.assertEqual(self.source.count(old), 1)
                self.assertTrue(set(native_contract(self.source.replace(old, new))) - baseline)

    def test_region_headers_are_read_only(self):
        for name in ('KeyboardRegion.h', 'KeyboardContour.h', 'KeyboardInputPolicy.h', 'ApplicationHookScope.h'):
            header = (DEFAULT_SOURCE.parent / name).read_text()
            code = without_comments(header)
            self.assertNotRegex(code, r'\.(?:mask|cornerRadius|alpha|hidden|userInteractionEnabled|frame|bounds)\s*=(?!=)')
            self.assertNotRegex(code, r'\b(?:setMask|setUserInteractionEnabled|addSubview|insertSubview|hitTest|pointInside)\s*:')
        region = (DEFAULT_SOURCE.parent / 'KeyboardRegion.h').read_text()
        for guard in ('NGBackdropClass', 'view.hidden', 'ancestor.hidden', 'CGRectIsNull(backgrounds)',
                      'viewport.size.height*0.75', 'CGRectGetMaxY(screen)>CGRectGetMaxY(viewport)+1'):
            self.assertIn(guard, region)

    def test_third_party_isolation_contract(self):
        source = self.source
        for function in ('NGApply', 'NGObserveView', 'NGDiscoverHosts', 'NGInstallBackdropHook'):
            self.assertIn('NGSystemKeyboardMode()', definition(source, function))
        startup = definition(source, 'NGInstall')
        self.assertLess(startup.index('if(!NGAllowsApplicationHooks())return;'),
                        startup.index('CFNotificationCenterAddObserver'))
        self.assertIn('UITextInputCurrentInputModeDidChangeNotification', startup)
        self.assertIn('NGInputModeChanging=YES;NGRestoreKeyboardHosts();', startup)
        self.assertIn('NGInputModeChanging=NO;', startup)
        policy = (DEFAULT_SOURCE.parent / 'KeyboardInputPolicy.h').read_text()
        for key in ('sharedInputModeController', 'currentInputMode', 'isExtensionInputMode',
                    'method_getNumberOfArguments(method)!=2', 'strcmp(type,@encode(BOOL))',
                    'if(!mode)return NO', '@catch'):
            self.assertIn(key, policy)
        scope = (DEFAULT_SOURCE.parent / 'ApplicationHookScope.h').read_text()
        for key in ('appex', 'NSExtension', 'com.tencent.wetype', 'if(!identifier.length)return NO'):
            self.assertIn(key, scope)
        switch = (ROOT / 'iOS27Animations/SwitchFeature/src/Tweak.m').read_text()
        startup_switch = switch[switch.index('static void NGInitialize(void)'):]
        self.assertLess(startup_switch.index('if(!NGAllowsApplicationHooks())return;'),
                        startup_switch.index('CFNotificationCenterAddObserver'))
        for name, function in (('CandidateFeatures.h', 'NGInstallCandidateHooks'),
                               ('CandidateHighlight.h', 'NGInstallCandidateHighlightHooks'),
                               ('CandidateControls.h', 'NGCandidateLayoutCore'),
                               ('CandidateControls.h', 'NGRefreshCandidateControls'),
                               ('CandidateHighlight.h', 'NGPaintCandidateCell'),
                               ('CandidateHighlight.h', 'NGApplySelectedRowHighlight'),
                               ('CandidateHighlight.h', 'NGRefreshCandidateHighlight')):
            header = (DEFAULT_SOURCE.parent / name).read_text()
            self.assertIn('NGSystemKeyboardMode()', definition(header, function))

    def test_compiled_production_math_and_allocations(self):
        program = C_PREFIX + REFERENCE + C_TESTS + C_ALLOC + allocation_prefix(self.source) + C_ALLOC_TESTS
        with tempfile.TemporaryDirectory(prefix="native-edge-regression-") as directory:
            path = Path(directory)
            # Copy the requested header only into the temporary include directory.
            # This also permits testing a mutant header without touching production.
            (path / "GlassPlatterEdges.h").write_bytes(self.header_path.read_bytes())
            (path / "KeyboardContourMath.h").write_bytes((DEFAULT_SOURCE.parent / "KeyboardContourMath.h").read_bytes())
            src, exe = path / "compare.c", path / "compare"
            src.write_text(program)
            command = shlex.split(os.environ.get("CC", "cc")) + [
                "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror", "-fno-fast-math",
                "-ffp-contract=off", str(src), "-lm", "-o", str(exe)]
            compiled = subprocess.run(command, text=True, capture_output=True, timeout=180)
            self.assertEqual(compiled.returncode, 0, compiled.stdout + compiled.stderr)
            ran = subprocess.run([str(exe)], text=True, capture_output=True, timeout=300)
            print(ran.stdout, end="", flush=True)
            self.assertEqual(ran.returncode, 0, ran.stdout + ran.stderr)


# Set once when freezing the attributed fixture, not calculated at test time.
REFERENCE_SHA256 = "109c2908b7454a00c9522e1da6582de419d8b11320b374e1227091de1f91c356"

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE,
                        help="native-only .m implementation; accepts the pre-replacement draft")
    parser.add_argument("--math-header", type=Path, default=HEADER,
                        help="production math header (override also enables mutation checks)")
    parser.add_argument("--reference", type=Path,
                        help="optional upstream .m to verify the embedded fixture verbatim")
    args = parser.parse_args()
    NativeEdgeRegression.source_path = args.source.resolve()
    NativeEdgeRegression.header_path = args.math_header.resolve()
    NativeEdgeRegression.reference_path = args.reference.resolve() if args.reference else None
    print("SOURCE:", NativeEdgeRegression.source_path, flush=True)
    print("MATH:", NativeEdgeRegression.header_path, flush=True)
    print("SCOPE: Linux C/raw BGRA and static contracts only; NOT UIKit/device validation", flush=True)
    unittest.main(argv=[__file__], verbosity=2)
