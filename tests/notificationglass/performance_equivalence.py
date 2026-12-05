#!/usr/bin/env python3
"""Compare production edge pixels with exact vertical-column reuse and fallback."""
from pathlib import Path
import hashlib
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2] / 'iOS27Animations/NotificationGlass'
root = ROOT
src = (root / 'NPGGlassPlatterView.m').read_text()

def function(name, result_type):
    match = re.search(r'^static ' + re.escape(result_type) + r' ' + re.escape(name) + r'\([^)]*\) \{', src, re.M)
    if not match:
        raise AssertionError('production function missing: ' + name)
    start = match.start()
    brace = src.index('{', match.start())
    depth = 0
    for pos in range(brace, len(src)):
        depth += (src[pos] == '{') - (src[pos] == '}')
        if depth == 0:
            return src[start:pos + 1]
    raise AssertionError('unterminated production function: ' + name)

pixel = function('NPGMakeEdgePixel', 'NPGEdgePixel')
fingerprint = hashlib.sha256(pixel.encode()).hexdigest()
assert fingerprint == 'e5be56c158ccfbd4e45f7da424fa3c3d34b8457693c760ed75dfaf7602e4e31b', fingerprint
coverage = function('NPGCoverage', 'CGFloat')
column = function('NPGMakeColumnEdgePixel', 'NPGEdgePixel')
edge_type = src[src.index('typedef struct {\n    uint8_t shadeAlpha;'):src.index('\n} NPGEdgePixel;') + len('\n} NPGEdgePixel;')]
column_type = src[src.index('typedef struct {\n    NPGEdgePixel pixel;'):src.index('\n} NPGColumnEdgeSample;') + len('\n} NPGColumnEdgeSample;')]
assert src.count('NPGMakeColumnEdgePixel(columnSamples, x, dx, dy, qx, qy,') == 2
assert 'free(columnSamples);' in src

harness = r'''#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef double CGFloat;
typedef int BOOL;
#define YES 1
#define NO 0
typedef long NSInteger;
#define MAX(a,b) ((a) > (b) ? (a) : (b))
#define MIN(a,b) ((a) < (b) ? (a) : (b))
static const CGFloat kEdgeRimIntensity = 2.00;
__EDGE_TYPES__
__PRODUCTION_FUNCTIONS__
static unsigned rng = 0x7a319e2du;
static unsigned next_random(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
static int same(NPGEdgePixel a, NPGEdgePixel b) {
    return a.shadeAlpha == b.shadeAlpha && a.glowValue == b.glowValue;
}
int main(void) {
    static const CGFloat darkProfile[] = {53,38,25,10,8,7,6,5,4,4,3,3,2,2,2,1,1};
    static const CGFloat lightProfile[] = {43,30,17,6,4,3,2,2,1,1};
    unsigned long samples = 0, eligible = 0, reused = 0;
    for (unsigned c = 0; c < 144; ++c) {
        int w = 18 + (int)(next_random() % 88), h = 18 + (int)(next_random() % 124);
        CGFloat cx = w * 0.5 + ((int)(next_random() % 601) - 300) / 1000.0;
        CGFloat cy = h * 0.5 + ((int)(next_random() % 601) - 300) / 1000.0;
        CGFloat halfW = w * 0.5 - 0.5 - (next_random() % 300) / 1000.0;
        CGFloat halfH = h * 0.5 - 0.5 - (next_random() % 300) / 1000.0;
        CGFloat radius = fmin(halfW, halfH) * ((next_random() % 501) / 1000.0);
        CGFloat widthScale = 0.50 + ((c * 37u) % 101u) / 100.0;
        CGFloat brightness = ((c * 29u) % 101u) / 100.0;
        int dark = (c / 1) & 1, aa = (c / 2) & 1;
        const CGFloat *profile = dark ? darkProfile : lightProfile;
        NSInteger profileCount = dark ? 17 : 10;
        NPGColumnEdgeSample *columns = calloc((size_t)w, sizeof(*columns));
        if (!columns) return 2;
        CGFloat straightHalfWidth = halfW - radius, straightHalfHeight = halfH - radius;
        for (int y = 0; y < h; ++y) {
            CGFloat dy = y + 0.5 - cy;
            CGFloat qy = fabs(dy) - straightHalfHeight;
            for (int x = 0; x < w; ++x) {
                CGFloat dx = x + 0.5 - cx;
                CGFloat qx = fabs(dx) - straightHalfWidth;
                NPGEdgePixel expected = NPGMakeEdgePixel(dx, dy, qx, qy, radius, widthScale,
                    brightness, dark, aa, profile, profileCount);
                int canReuse = qy <= 0 && qx > 0;
                if (canReuse) {
                    ++eligible;
                    if (columns[x].valid) ++reused;
                }
                NPGEdgePixel actual = NPGMakeColumnEdgePixel(columns, x, dx, dy, qx, qy,
                    radius, widthScale, brightness, dark, aa, profile, profileCount);
                NPGEdgePixel fallback = NPGMakeColumnEdgePixel(NULL, x, dx, dy, qx, qy,
                    radius, widthScale, brightness, dark, aa, profile, profileCount);
                if (!same(expected, actual) || !same(expected, fallback)) {
                    fprintf(stderr, "pixel mismatch c=%u x=%d y=%d dark=%d aa=%d\n", c, x, y, dark, aa);
                    return 3;
                }
                ++samples;
            }
        }
        free(columns);
    }
    if (!eligible || !reused) return 4;
    printf("exact pixel comparisons passed: %lu; reusable vertical samples: %lu; column-cache hits in grid: %lu; original formula SHA256 unchanged\n",
        samples, eligible, reused);
    return 0;
}
'''
with tempfile.TemporaryDirectory(prefix='npg-edge-equivalence-') as tmp:
    source = Path(tmp) / 'equivalence.c'
    binary = Path(tmp) / 'equivalence'
    funcs = '\n'.join((coverage, pixel, column))
    source.write_text(harness.replace('__EDGE_TYPES__', edge_type + '\n' + column_type)
                      .replace('__PRODUCTION_FUNCTIONS__', funcs))
    subprocess.run(['cc', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
                    str(source), '-lm', '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
