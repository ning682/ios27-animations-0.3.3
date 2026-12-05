#!/usr/bin/env python3
"""Byte-exact 0.2.2 edge-render regression; Python stdlib + native C compiler.

Run: python3 tests/notificationglass/performance_pixels.py [--cc clang] [--require-columns]
     python3 tests/notificationglass/performance_pixels.py --smoke --require-columns
     # --write-fixture is upstream's maintainer-only baseline-git utility.

Only the native memory buffers are tested, not CoreGraphics/iOS composition or
FPS/temperature. Production helpers AND the entire production pixel loop are
extracted verbatim; only ObjC allocation/CG output plumbing is replaced. No
NumPy, UIKit, plugin build, git checkout, or mutation of production files.
"""
import argparse
import ctypes as C
import hashlib
import json
import math
import os
from pathlib import Path
import random
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1] / 'iOS27Animations/NotificationGlass'
SOURCE = ROOT / 'NPGGlassPlatterView.m'
FIXTURE = TESTS / 'fixtures/edge_022_reference.txt'
COMMIT = '54d9429c49c245fe32b87a99e428184171f26789'
BLOB = '1c3b6876992d1e285bed5f13e9052b966a66ec24'
SOURCE_SHA = '4fbe9f20c8a77ed7bf6dd2c525974d83dc12250626300ed408c8741992e32dc8'
# Pinned below after generating the source-only fixture; no live baseline needed.
FIXTURE_SHA = '8f3ed93c56ead6fb0dee33845c491b3e898d25db6bdc28c0e10abe9cab53fc03'


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def masked(text):
    pattern = r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\''
    return re.sub(pattern, lambda m: re.sub(r'[^\n]', ' ', m[0]), text)


def block(source, pattern):
    clean = masked(source)
    matches = list(re.finditer(pattern, clean, re.M))
    if len(matches) != 1:
        raise ValueError('Expected one production block: ' + pattern)
    match = matches[0]
    opening = clean.index('{', match.start(), match.end())
    depth = 0
    for end in range(opening, len(clean)):
        if clean[end] == '{':
            depth += 1
        elif clean[end] == '}':
            depth -= 1
            if depth == 0:
                return match.start(), end + 1, opening
    raise ValueError('Unbalanced production block')


def function(source, name):
    start, end, _ = block(source, r'^static[^;{}]*\b' + re.escape(name) + r'\s*\([^;{}]*\)\s*\{')
    return source[start:end]


def method(source):
    start, end, _ = block(source, r'^\+\s*\(BOOL\)npg_makeEdgeImages:[^\n]*\{')
    return source[start:end]


def snippets(source):
    """Retain actual needed C definitions, source order, and complete ObjC method."""
    ranges = []
    constant = re.search(r'^static const CGFloat kEdgeRimIntensity\s*=\s*[^;]+;', source, re.M)
    if not constant:
        raise ValueError('Missing production kEdgeRimIntensity')
    ranges.append((constant.start(), constant.end()))
    for name in ('NPGEdgePixel', 'NPGColumnEdgeSample'):
        found = list(re.finditer(r'typedef\s+struct\s*\{[^}]*\}\s*' + name + r'\s*;', masked(source)))
        if len(found) != (1 if name == 'NPGEdgePixel' else int(name in source)):
            raise ValueError('Unexpected struct definition: ' + name)
        ranges.extend((m.start(), m.end()) for m in found)
    names = ['NPGCoverage', 'NPGWriteEdgePixel', 'NPGFillFlatEdgeSpan', 'NPGMakeEdgePixel']
    if 'NPGMakeColumnEdgePixel' in source:
        names.append('NPGMakeColumnEdgePixel')
    for name in names:
        piece = function(source, name)
        start = source.index(piece)
        ranges.append((start, start + len(piece)))
    piece = method(source)
    start = source.index(piece)
    ranges.append((start, start + len(piece)))
    return '\n\n'.join(source[a:b] for a, b in sorted(ranges)) + '\n'


def write_fixture():
    original = subprocess.check_output(['git', 'show', COMMIT + ':NPGGlassPlatterView.m'], cwd=ROOT).decode()
    if sha(original) != SOURCE_SHA:
        raise ValueError('Unexpected baseline source SHA256')
    payload = snippets(original)
    header = ('/* NPG edge 0.2.2 source-only regression fixture.\n'
              ' * Commit: ' + COMMIT + '\n'
              ' * Git blob: ' + BLOB + '\n'
              ' * Original path: NPGGlassPlatterView.m\n'
              ' * Original source SHA256: ' + SOURCE_SHA + '\n'
              ' * Extracted payload SHA256: ' + sha(payload) + '\n'
              ' * Only required helpers and original +npg_makeEdgeImages method;\n'
              ' * no reimplemented render loop. CG output is truncated at test time.\n'
              ' */\n')
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(header + payload)
    print('Fixture payload SHA256:', sha(payload))
    print('Fixture file SHA256:', sha(header + payload))


def baseline():
    frozen = FIXTURE.read_text()
    if sha(frozen) != FIXTURE_SHA:
        raise ValueError('Pinned baseline fixture SHA256 mismatch; do not silently rebaseline')
    payload = snippets(frozen)
    stated = re.search(r'Extracted payload SHA256: ([0-9a-f]{64})', frozen)
    if not stated or sha(payload) != stated[1]:
        raise ValueError('Fixture payload SHA256 mismatch')
    # Optional provenance cross-check. Works without git or history in shallow clones.
    try:
        result = subprocess.run(['git', 'show', COMMIT + ':NPGGlassPlatterView.m'], cwd=ROOT,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except FileNotFoundError:
        result = None
    if result is not None and result.returncode == 0:
        original = result.stdout.decode()
        if sha(original) != SOURCE_SHA or snippets(original) != payload:
            raise ValueError('Fixture differs from the required git baseline')
        provenance = 'fixture + git verified'
    else:
        provenance = 'pinned fixture (git history unavailable)'
    return payload, provenance


PRELUDE = r'''
#include <stdint.h>
#include <stddef.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
typedef double CGFloat;
typedef int BOOL;
typedef size_t NSUInteger;
typedef ptrdiff_t NSInteger;
typedef uint8_t *CGImageRef;
typedef struct { CGFloat width, height; } CGSize;
typedef struct { CGFloat x, y; } CGPoint;
typedef struct { CGPoint origin; CGSize size; } CGRect;
#define YES 1
#define NO 0
#define MIN(a,b) (((a) < (b)) ? (a) : (b))
#define MAX(a,b) (((a) > (b)) ? (a) : (b))
static CGFloat CGRectGetMidX(CGRect r) { return r.origin.x + r.size.width / 2; }
static CGFloat CGRectGetMidY(CGRect r) { return r.origin.y + r.size.height / 2; }
typedef struct {
    uint8_t *shade, *glow;
    size_t length;
    int width, height, symmetric, zero_core;
    uint64_t evaluations;
} TestResult;
static uint64_t test_evaluations;
'''
SIGNATURE = '''static BOOL test_render(CGSize size, CGRect body, CGFloat cornerRadius,
    CGFloat scale, BOOL dark, CGFloat brightness, CGFloat thickness, BOOL aa,
    CGImageRef *outShade, CGImageRef *outGlow, TestResult *result) {'''
BUFFER_ALLOC = '''    uint8_t *shadeBytes = calloc(1, length);
    uint8_t *glowBytes = calloc(1, length);
    if (!shadeBytes || !glowBytes) {
        free(shadeBytes); free(glowBytes); return NO;
    }
'''
TAIL = r'''
    *outShade = shadeBytes;
    *outGlow = glowBytes;
    result->length = length;
    result->width = w;
    result->height = h;
    result->symmetric = horizontalPixelSymmetry;
    result->zero_core = zeroCoreHalfWidth > 0 && zeroCoreHalfHeight > 0;
    return YES;
}
int render_case(double sw, double sh, double bx, double by, double bw, double bh,
                double radius, double scale, int dark, double brightness,
                double thickness, int aa, TestResult *result) {
    memset(result, 0, sizeof(*result));
    test_evaluations = 0;
    BOOL ok = test_render((CGSize){sw, sh}, (CGRect){{bx, by}, {bw, bh}},
        radius, scale, dark, brightness, thickness, aa,
        &result->shade, &result->glow, result);
    result->evaluations = test_evaluations;
    return ok;
}
void release_result(TestResult *result) {
    free(result->shade); free(result->glow);
    memset(result, 0, sizeof(*result));
}
'''


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError('Allocation/output adapter did not match exactly once: ' + old)
    return text.replace(old, new, 1)


def native_source(payload, fail_columns=False):
    """No loop reimplementation: source remains byte-for-byte except adapters/counter."""
    make = function(payload, 'NPGMakeEdgePixel')
    instrumented = make.replace('{', '{\n    ++test_evaluations;', 1)
    payload = replace_once(payload, make, instrumented)
    render = method(payload)
    helpers = payload[:payload.index(render)]
    body = render[render.index('{') + 1:]
    cut = re.search(r'^\s*size_t bytesPerRow\s*=', body, re.M)
    if not cut:
        raise ValueError('Cannot locate CoreGraphics output boundary')
    body = body[:cut.start()]
    color = ('    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);\n'
             '    if (!space) return NO;\n')
    body = replace_once(body, color, '')
    data = ('    NSMutableData *shadeData = [NSMutableData dataWithLength:length];\n'
            '    NSMutableData *glowData = [NSMutableData dataWithLength:length];\n'
            '    uint8_t *shadeBytes = shadeData.mutableBytes;\n'
            '    uint8_t *glowBytes = glowData.mutableBytes;\n')
    body = replace_once(body, data, BUFFER_ALLOC)
    if fail_columns:
        allocation = re.search(r'\bNPGColumnEdgeSample\s*\*\s*columnSamples\s*=\s*([^;]+);', body)
        if not allocation or len(re.findall(r'\bcalloc\s*\(', allocation[1])) != 1:
            raise ValueError('Cannot identify unique production columns calloc')
        body = body[:allocation.start(1)] + 'NULL' + body[allocation.end(1):]
    if re.search(r'\b(?:NSMutableData|CGColorSpace|CGContext)\b|\[[A-Za-z]', masked(body)):
        raise ValueError('Unadapted ObjC/CoreGraphics in production method')
    return PRELUDE + helpers + '\n' + SIGNATURE + body + TAIL


class Result(C.Structure):
    _fields_ = [('shade', C.c_void_p), ('glow', C.c_void_p), ('length', C.c_size_t),
                ('width', C.c_int), ('height', C.c_int), ('symmetric', C.c_int),
                ('zero_core', C.c_int), ('evaluations', C.c_uint64)]


def build(directory, name, code, compiler):
    source = directory / (name + '.c')
    library = directory / (name + '.so')
    source.write_text(code)
    command = compiler + ['-std=c11', '-O2', '-fno-fast-math', '-ffp-contract=off',
                          '-fPIC', '-shared', '-Wall', '-Wextra', '-Werror',
                          str(source), '-lm', '-o', str(library)]
    process = subprocess.run(command, text=True, capture_output=True)
    if process.returncode:
        raise RuntimeError('Native compilation failed:\n' + shlex.join(command) + '\n' + process.stderr)
    native = C.CDLL(str(library))
    native.render_case.argtypes = ([C.c_double] * 8 + [C.c_int] + [C.c_double] * 2 +
                                    [C.c_int, C.POINTER(Result)])
    native.render_case.restype = C.c_int
    native.release_result.argtypes = [C.POINTER(Result)]
    native.release_result.restype = None
    return native


def render(native, case):
    result = Result()
    try:
        ok = native.render_case(*case['args'], C.byref(result))
        buffers = None
        if ok:
            # Compare every byte of both complete buffers, including zeros,
            # mirrored pixels, skipped core, corners and all four channels.
            buffers = (C.string_at(result.shade, result.length),
                       C.string_at(result.glow, result.length))
        return dict(ok=ok, buffers=buffers, length=result.length,
                    width=result.width, height=result.height,
                    symmetric=result.symmetric, zero_core=result.zero_core,
                    evaluations=result.evaluations)
    finally:
        native.release_result(C.byref(result))


SCALES = (0.75, 1.0, 1.25, 2.0, 2.625, 3.0)


def cases():
    result = []

    def add(name, sw, sh, bx, by, bw, bh, radius, scale, dark,
            brightness, thickness, aa=1, valid=True):
        result.append(dict(name=name, args=(sw, sh, bx, by, bw, bh, radius,
                                           scale, dark, brightness, thickness, aa),
                           valid=valid))

    # (name, frame width/height, body x/y/width/height, corner radius).
    geometries = (
        ('one-pixel', 1, 1, 0, 0, 1, 1, 0),
        ('tiny-odd', 3, 5, .125, .25, 2.75, 4.5, 1.75),
        ('small', 17, 13, 1, 1, 15, 11, 3.5),
        ('capsule', 102, 34, 1, 1, 100, 32, 999),
        ('notification', 390, 96, 5/3, 5/3, 390-10/3, 96-10/3, 24),
        ('expanded', 390, 240, 5/3, 5/3, 390-10/3, 240-10/3, 29),
        ('summary', 430, 320, 1, 1, 428, 318, 32),
        ('swipe-wide', 780, 74, -31.125, 1.375, 793.5, 70.25, 27),
        ('tall', 180, 390, 1, 1, 178, 388, 38),
        ('zero-core', 204, 184, 2, 2, 200, 180, 8),
        ('fractional', 83.25, 57.75, .23, 1.125, 80.4, 54.7, 7.125),
        ('clipped-offset', 64, 51, -12.75, -8.125, 83.5, 71.25, 14.25),
    )
    levels = tuple((b, t) for b in (0.0, 0.5, 1.0) for t in (0.0, 0.5, 1.0))
    for label, sw, sh, bx, by, bw, bh, radius in geometries:
        for scale in SCALES:
            for dark in (0, 1):
                for brightness, thickness in levels:
                    add(label, sw, sh, bx, by, bw, bh, radius, scale,
                        dark, brightness, thickness)
                # The real aa=NO path must stay transparent; do not bypass it.
                add(label + '/aa-off', sw, sh, bx, by, bw, bh, radius,
                    scale, dark, 1.0, .37, aa=0)

    # Pixel-center ties, odd/even mirror bases, next-to-tie offsets, radius
    # zero/caps and centers just outside the frame. Preserve production ceil,
    # floor and round instead of computing alternate integer spans in Python.
    epsilon = math.ldexp(1.0, -38)
    for scale in SCALES:
        for width in (15, 16, 63, 64):
            height = width + 17
            for delta in (-epsilon, 0.0, epsilon):
                for dark in (0, 1):
                    bw, bh = (width - 2) / scale, (height - 2) / scale
                    radius = (0, 2.5, 1000)[width % 3] / scale
                    add('floor-ceil-mirror-tie', width/scale, height/scale,
                        1/scale + delta, 1/scale - delta, bw, bh, radius,
                        scale, dark, .999, .001)

    # Exactly on / one ULP either side of the 60*widthScale zero-core cutoff.
    for thickness in (0.0, .25, .5, .75, 1.0):
        half = 5 + 60 * (.5 + thickness)
        for h in (math.nextafter(half, 0), half, math.nextafter(half, math.inf)):
            for dark in (0, 1):
                add('zero-core-ulp', 2*h+4, 2*h+24, 2, 2, 2*h, 2*h+20,
                    5, 1, dark, 1.0, thickness)

    rng = random.Random(0x022)
    for index in range(160):
        scale = rng.choice(SCALES + (1.5, 2.75))
        sw = rng.uniform(2, 440)
        sh = rng.uniform(2, 270)
        bw = max(.25, sw - rng.uniform(-12, 12))
        bh = max(.25, sh - rng.uniform(-12, 12))
        bx, by = (sw-bw)/2, (sh-bh)/2
        if index % 3:
            bx += rng.uniform(-9, 9)
            by += rng.uniform(-9, 9)
        radius = rng.choice((0, rng.uniform(.01, 48), max(bw, bh)))
        brightness = rng.choice((.01, .25, .75, .99, rng.random()))
        thickness = rng.choice((.01, .25, .75, .99, rng.random()))
        add('seeded-random-' + str(index), sw, sh, bx, by, bw, bh,
            radius, scale, index % 2, brightness, thickness, aa=int(index % 11 != 0))

    for label, sw, sh, scale in (
        ('scale-zero', 10, 10, 0), ('scale-negative', 10, 10, -1),
        ('scale-nan', 10, 10, math.nan), ('scale-inf', 10, 10, math.inf),
        ('width-zero', 0, 10, 1), ('height-zero', 10, 0, 1),
        ('round-to-zero', .49, 10, 1), ('round-half-up', .5, 10, 1),
        ('width-negative', -1, 10, 1), ('height-negative', 10, -1, 1),
        ('width-nan', math.nan, 10, 1), ('height-inf', 10, math.inf, 1),
        ('int-overflow', 2147483648, 1, 1),
        ('product-overflow', 2147483647, 2147483647, 3),
    ):
        add(label, sw, sh, 0, 0, 10, 10, 2, scale, 0, 1, .5,
            valid=(label == 'round-half-up'))
    return result


def compare(expected, actual, case, index, variant):
    meta = ('ok', 'length', 'width', 'height', 'symmetric', 'zero_core')
    if any(expected[k] != actual[k] for k in meta):
        raise AssertionError('Metadata mismatch at case %d %s %s: %s vs %s' %
                             (index, case['name'], variant,
                              {k: expected[k] for k in meta}, {k: actual[k] for k in meta}))
    if not expected['ok']:
        return
    for name, old, new in zip(('shade', 'glow'), expected['buffers'], actual['buffers']):
        if old != new:
            offset = next(i for i, pair in enumerate(zip(old, new)) if pair[0] != pair[1])
            pixel, channel = divmod(offset, 4)
            y, x = divmod(pixel, expected['width'])
            details = json.dumps(case, ensure_ascii=False)
            raise AssertionError('%s %s mismatch case=%d x=%d y=%d byte-channel=%d '
                                 'offset=%d baseline=%d current=%d\n%s' %
                                 (variant, name, index, x, y, channel, offset,
                                  old[offset], new[offset], details))


def tokens(source):
    return re.sub(r'\s+', '', masked(source))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cc', default=os.environ.get('CC', 'cc'), help='native C compiler command')
    parser.add_argument('--require-columns', action='store_true',
                        help='fail if production has not received the column optimization')
    parser.add_argument('--write-fixture', action='store_true',
                        help='freeze only helpers + method from the pinned git commit')
    options = parser.parse_args()
    if options.write_fixture:
        write_fixture()
        return 0
    compiler = shlex.split(options.cc)
    if not compiler or not shutil.which(compiler[0]):
        raise ValueError('Native C compiler missing: ' + options.cc)
    reference, provenance = baseline()
    # One snapshot prevents mixed helpers/method if another agent is editing.
    current_text = SOURCE.read_text()
    current = snippets(current_text)
    for name in ('NPGMakeEdgePixel', 'NPGCoverage'):
        if tokens(function(reference, name)) != tokens(function(current, name)):
            raise AssertionError(name + ' formula changed from required 0.2.2 baseline')
    has_columns = 'NPGMakeColumnEdgePixel' in current
    if options.require_columns and not has_columns:
        raise AssertionError('Column optimization is not present; refusing a baseline-only pass')
    if has_columns:
        if len(re.findall(r'\bNPGMakeColumnEdgePixel\s*\(columnSamples, x, dx, dy, qx, qy,', method(current))) != 2:
            raise AssertionError('Expected two actual production loop calls to NPGMakeColumnEdgePixel')
        if not re.search(r'\bfree\s*\(\s*columnSamples\s*\)', method(current)):
            raise AssertionError('Production column cache is not released before CG image creation')
    print('Baseline:', COMMIT, '(' + provenance + ')', flush=True)
    print('Current source SHA256:', sha(current_text), flush=True)
    print('Compiler:', options.cc, '| -O2 -fno-fast-math -ffp-contract=off', flush=True)
    print('Column optimization:', 'present; forced-NULL fallback enabled' if has_columns else
          'not yet present; equality only (use --require-columns for final gate)', flush=True)
    matrix = cases()
    totals = dict(baseline=0, current=0, fallback=0)
    compared = valid = symmetric = asymmetric = zero_core = aa_off = reduced = 0
    by_group = {}
    with tempfile.TemporaryDirectory(prefix='npg-edge-pixels-') as temporary:
        directory = Path(temporary)
        variants = {'baseline': build(directory, 'baseline', native_source(reference), compiler),
                    'current': build(directory, 'current', native_source(current), compiler)}
        if has_columns:
            variants['fallback'] = build(directory, 'fallback', native_source(current, True), compiler)
        for index, case in enumerate(matrix):
            old = render(variants['baseline'], case)
            if bool(old['ok']) != case['valid']:
                raise AssertionError('Unexpected baseline success for ' + json.dumps(case))
            totals['baseline'] += old['evaluations']
            if old['ok']:
                valid += 1
                symmetric += bool(old['symmetric'])
                asymmetric += not old['symmetric']
                zero_core += bool(old['zero_core'])
                aa_off += not case['args'][-1]
                if not case['args'][-1] and any(any(buf) for buf in old['buffers']):
                    raise AssertionError('Baseline aa=NO is not transparent')
            for name in ('current', 'fallback'):
                if name not in variants:
                    continue
                new = render(variants[name], case)
                compare(old, new, case, index, name)
                totals[name] += new['evaluations']
                compared += 2 * old['length']
                if new['evaluations'] > old['evaluations']:
                    raise AssertionError(name + ' increased expensive evaluations: ' + json.dumps(case))
                if name == 'fallback' and new['evaluations'] != old['evaluations']:
                    raise AssertionError('NULL fallback did not use original evaluation path')
                if name == 'current':
                    reduced += new['evaluations'] < old['evaluations']
                    group = case['name'].split('/')[0]
                    pair = by_group.setdefault(group, [0, 0])
                    pair[0] += old['evaluations']
                    pair[1] += new['evaluations']
            if (index + 1) % 250 == 0:
                print('  compared %d/%d cases' % (index + 1, len(matrix)), flush=True)
    if not (symmetric and asymmetric and zero_core and aa_off):
        raise AssertionError('Required mirror/core/aa coverage missing')
    if has_columns and not reduced:
        raise AssertionError('Column cache was present but no test case reused a pixel')
    saved = totals['baseline'] - totals['current']
    percent = 100 * saved / totals['baseline'] if totals['baseline'] else 0
    print('PASS: %d cases (%d valid, %d rejected), %d complete shade+glow bytes compared' %
          (len(matrix), valid, len(matrix)-valid, compared))
    print('Coverage: symmetric=%d asymmetric=%d zero-core-eligible=%d aa-off=%d' %
          (symmetric, asymmetric, zero_core, aa_off))
    print('Expensive NPGMakeEdgePixel evaluations: baseline=%d current=%d saved=%d (%.2f%%); '
          'reduced cases=%d' % (totals['baseline'], totals['current'], saved, percent, reduced))
    if has_columns:
        print('Forced columns calloc failure: PASS; fallback evaluations=%d (baseline-identical)' %
              totals['fallback'])
    for name in ('notification', 'expanded', 'summary', 'swipe-wide', 'zero-core'):
        before, after = by_group[name]
        print('  %s evaluations: %d -> %d (%.2f%% fewer)' %
              (name, before, after, 100*(before-after)/before if before else 0))
    print('Counts are algorithmic work only; Linux timing is NOT iOS FPS, power or thermal evidence.')
    return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        print('FAIL:', error, file=sys.stderr)
        raise SystemExit(1)
