"""Build-only desktop frontend overlay. Do not touch the frozen upstream tree."""


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'Liquid Desktop optimization anchor changed: {old!r}')
    return text.replace(old, new)


def sources(upstream):
    folder = (upstream / 'Upstream/Folder/src/GFFolder.mm').read_text()
    # Keep recording the native values, even when the live replacement already
    # has the desired style. Unowned layers, restores and non-main-thread calls
    # keep the original setter behavior.
    for setter, native, desired, intact in (
        ('BackgroundColor', 'color', 'NULL', 'layer.backgroundColor == NULL'),
        ('CompositingFilter', 'filter', 'nil', 'layer.compositingFilter == nil'),
    ):
        typ = 'CGColorRef' if setter == 'BackgroundColor' else 'id'
        old = (
            f'        if (NSThread.isMainThread) binding.original{setter} = {native};\n'
            f'        ((void(*)(id,SEL,{typ}))GFOriginal{setter})(layer,command,{desired});'
        )
        new = (
            '        if (NSThread.isMainThread) {\n'
            f'            if (binding.original{setter} != {native}) binding.original{setter} = {native};\n'
            f'            if ({intact}) return; // already suppressed; leave backdrop clean\n'
            '        }\n'
            f'        ((void(*)(id,SEL,{typ}))GFOriginal{setter})(layer,command,{desired});'
        )
        folder = replace_once(folder, old, new)

    dock = (upstream / 'Upstream/Dock/src/NGDock.mm').read_text()
    dock = replace_once(
        dock,
        '            backdropLayer.cornerRadius = radius;\n'
        '            backdropLayer.cornerCurve = targetCurve;\n'
        '            backdropLayer.masksToBounds = YES;',
        '            // No optical changes: avoid forcing unchanged geometry into CA.\n'
        '            if (backdropLayer.cornerRadius != radius) backdropLayer.cornerRadius = radius;\n'
        '            if (![backdropLayer.cornerCurve isEqualToString:targetCurve]) backdropLayer.cornerCurve = targetCurve;\n'
        '            if (!backdropLayer.masksToBounds) backdropLayer.masksToBounds = YES;',
    )
    return {'I27LD_GFFolder.mm': folder, 'I27LD_NGDock.mm': dock}
