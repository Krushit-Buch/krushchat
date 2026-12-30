#!/usr/bin/env python3
"""Builds KrushChat's icon set from the "Two circles" mark.

Run from the repo root:  python3 tool/brand/make_icons.py
Needs Pillow. Writes iOS AppIcon (light, dark, tinted), Android legacy +
adaptive + monochrome launcher icons, the Android notification icon and the
store/master PNGs and the Play feature graphic in design/brand/. Geometry matches
lib/widgets/krush_logo.dart (the in-app logo and splash); change both together.
"""
import json
import os

from PIL import Image, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))

INK = (0x24, 0x47, 0x7A, 255)
MIST = (0xA9, 0xBF, 0xE3, 255)
WHITE = (255, 255, 255, 255)
NIGHT = (0x11, 0x11, 0x13, 255)
BLACK = (0, 0, 0, 255)

# Mark geometry on the 160-unit design grid.
A = (64, 68)            # front bubble ("you")
B = (96, 92)            # back bubble ("them")
R = 38
GAP = 3                 # ring cut around the front bubble
A_TAIL = [(40, 94), (28, 118), (56, 104)]
B_TAIL = [(120, 118), (132, 140), (104, 126)]
CENTER = (80, 85)       # optical centre of the mark
REACH = 76              # farthest point from CENTER (tip of B's tail)

SS = 4                  # supersampling factor


def _mark(img, cx, cy, reach_px, front, back, gap):
    k = reach_px / REACH
    d = ImageDraw.Draw(img)

    def p(pt):
        return (cx + (pt[0] - CENTER[0]) * k, cy + (pt[1] - CENTER[1]) * k)

    def circle(c, r, fill):
        x, y = p(c)
        d.ellipse([x - r * k, y - r * k, x + r * k, y + r * k], fill=fill)

    circle(B, R, back)
    d.polygon([p(q) for q in B_TAIL], fill=back)
    circle(A, R + GAP, gap)
    circle(A, R, front)
    d.polygon([p(q) for q in A_TAIL], fill=front)


def render(size, front, back, *, bg=None, reach=0.42, corner=0.0, rgb=False):
    """reach: mark radius as a fraction of the canvas; corner: tile radius
    as a fraction of the canvas (0 = square tile)."""
    s = size * SS
    clear = (front[0], front[1], front[2], 0)  # no dark fringe on resize
    img = Image.new('RGBA', (s, s), clear)
    if bg is not None:
        d = ImageDraw.Draw(img)
        if corner:
            d.rounded_rectangle([0, 0, s - 1, s - 1], radius=corner * s, fill=bg)
        else:
            d.rectangle([0, 0, s, s], fill=bg)
    _mark(img, s / 2, s / 2, reach * s, front, back, bg if bg else clear)
    img = img.resize((size, size), Image.LANCZOS)
    return img.convert('RGB') if rgb else img


def save(img, *parts):
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)
    return path


def ios():
    folder = ('ios', 'Runner', 'Assets.xcassets', 'AppIcon.appiconset')
    for name in os.listdir(os.path.join(ROOT, *folder)):
        if name.endswith('.png'):
            os.remove(os.path.join(ROOT, *folder, name))
    variants = [
        ('Icon-1024.png', None, render(1024, WHITE, MIST, bg=INK, rgb=True)),
        ('Icon-1024-dark.png', 'dark', render(1024, WHITE, MIST, bg=NIGHT, rgb=True)),
        ('Icon-1024-tinted.png', 'tinted',
         render(1024, WHITE, (150, 150, 150, 255), bg=BLACK, rgb=True)),
    ]
    images = []
    for filename, appearance, img in variants:
        save(img, *folder, filename)
        entry = {'filename': filename, 'idiom': 'universal',
                 'platform': 'ios', 'size': '1024x1024'}
        if appearance:
            entry['appearances'] = [{'appearance': 'luminosity', 'value': appearance}]
        images.append(entry)
    contents = {'images': images, 'info': {'author': 'xcode', 'version': 1}}
    with open(os.path.join(ROOT, *folder, 'Contents.json'), 'w') as f:
        json.dump(contents, f, indent=2)
        f.write('\n')


DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}


def android():
    res = ('android', 'app', 'src', 'main', 'res')
    for dpi, m in DENSITIES.items():
        # Legacy launcher icon (Android 7 and older): rounded ink tile.
        save(render(round(48 * m), WHITE, MIST, bg=INK, reach=0.36, corner=0.2),
             *res, f'mipmap-{dpi}', 'ic_launcher.png')
        # Adaptive layers (108 dp; the system masks to the central 72 dp,
        # 66 dp is always visible): mark inside the 66 dp circle.
        save(render(round(108 * m), WHITE, MIST, reach=0.30),
             *res, f'mipmap-{dpi}', 'ic_launcher_foreground.png')
        save(render(round(108 * m), WHITE, (255, 255, 255, 140), reach=0.30),
             *res, f'mipmap-{dpi}', 'ic_launcher_monochrome.png')
        # Status-bar notification icon: white on transparent, 24 dp.
        save(render(round(24 * m), WHITE, (255, 255, 255, 150), reach=0.44),
             *res, f'drawable-{dpi}', 'ic_notification.png')


def store():
    save(render(1024, WHITE, MIST, bg=INK, rgb=True), 'design', 'brand', 'icon-1024.png')
    # Play listing icon: 512 x 512, 32-bit PNG with alpha (Play requirement,
    # checked 2026-12-23), full square (Play applies its own mask). Opaque.
    save(render(512, WHITE, MIST, bg=INK), 'design', 'brand', 'play-store-512.png')


CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'


def feature_graphic():
    """Play feature graphic: renders design/brand/feature-graphic.html with
    headless Chrome at 2x, downscales to 1024 x 500, 24-bit PNG, no alpha."""
    import subprocess
    import tempfile
    if not os.path.exists(CHROME):
        print('skipped feature graphic: Google Chrome not found')
        return
    src = os.path.join(ROOT, 'design', 'brand', 'feature-graphic.html')
    with tempfile.TemporaryDirectory() as tmp:
        shot = os.path.join(tmp, 'fg.png')
        subprocess.run([CHROME, '--headless=new', '--hide-scrollbars',
                        '--force-device-scale-factor=2', '--window-size=1024,500',
                        f'--screenshot={shot}', 'file://' + src],
                       check=True, capture_output=True)
        img = Image.open(shot).convert('RGB').resize((1024, 500), Image.LANCZOS)
    save(img, 'design', 'brand', 'play-feature-graphic.png')


# Play phone screenshots: (raw capture, caption, subline). Order = listing order.
STORE_SHOTS = [
    ('01-chats.png', 'Chats for your small circles', 'Every message end-to-end encrypted'),
    ('02-group.png', 'Plan the trip in one group', 'Expenses show up right in the chat'),
    ('03-expenses.png', 'See who owes what', 'A shared ledger in every chat'),
    ('04-split.png', 'Split it your way', 'Equally, by amount or by percent'),
    ('05-chat-dark.png', 'Reply, react and format', 'Lists, bold and quotes, light or dark'),
]


def store_screenshots():
    """Play phone screenshots: design/brand/store-screenshot.html with each raw
    capture and caption, headless Chrome at 2x, downscaled to 1080 x 1920,
    24-bit PNG, no alpha. Output: design/brand/store/play-NN-*.png."""
    import subprocess
    import tempfile
    from urllib.parse import urlencode
    if not os.path.exists(CHROME):
        print('skipped store screenshots: Google Chrome not found')
        return
    src = os.path.join(ROOT, 'design', 'brand', 'store-screenshot.html')
    with tempfile.TemporaryDirectory() as tmp:
        for raw, title, sub in STORE_SHOTS:
            if not os.path.exists(os.path.join(ROOT, 'design', 'brand', 'store', 'raw', raw)):
                print(f'skipped {raw}: raw capture missing')
                continue
            shot = os.path.join(tmp, raw)
            query = urlencode({'shot': 'raw/' + raw, 'title': title, 'sub': sub})
            subprocess.run([CHROME, '--headless=new', '--hide-scrollbars',
                            '--allow-file-access-from-files',
                            '--force-device-scale-factor=2', '--window-size=1080,1920',
                            '--virtual-time-budget=2000',
                            f'--screenshot={shot}', f'file://{src}?{query}'],
                           check=True, capture_output=True)
            img = Image.open(shot).convert('RGB').resize((1080, 1920), Image.LANCZOS)
            save(img, 'design', 'brand', 'store', 'play-' + raw)


if __name__ == '__main__':
    ios()
    android()
    store()
    feature_graphic()
    store_screenshots()
    print('icons written')
