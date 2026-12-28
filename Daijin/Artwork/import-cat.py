#!/usr/bin/env python3
"""Puts the cat's drawings into the asset catalog, at the size the app shows them.

    import-cat.py ART_FOLDER        needs Pillow

ART_FOLDER has poses/, scenes/, stamps/ and animations/<name>/ as 2048-pixel PNGs with
transparency. Only what CatArt.swift names is taken. The size of the cat stays
the same from pose to pose, and all drawings of an animation share one frame. The
other app icons are made here too, from drawings that are there already.
"""
import glob, json, os, re, shutil, sys
from concurrent.futures import ThreadPoolExecutor
from PIL import Image, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
CATALOG = os.path.join(HERE, '..', 'Resources', 'Assets.xcassets', 'Cat')
CODE = open(os.path.join(HERE, '..', 'DesignSystem', 'CatArt.swift')).read()
SITTING = (264, 502, 1772, 1758)
ROOM = 8


def union(boxes):
    a, b, c, d = zip(*boxes)
    return (min(a), min(b), max(c), max(d))


def solid(image):
    # Faint specks are not part of the drawing.
    return image.getchannel('A').point(lambda v: 255 if v > 40 else 0).getbbox()


CREAM = (248, 241, 233)


def even(image):
    """One cream for every cat: each drawing's own comes out a little different."""
    counts = image.convert('RGB').resize((256, 256), Image.NEAREST).getcolors(65536)
    light = [(n, c) for n, c in counts if min(c) > 215]
    if not light:
        return image
    own = max(light)[1]
    r, g, b, alpha = image.split()
    near = [channel.point(lambda v, o=o: 255 if abs(v - o) <= 9 else 0) for channel, o in zip((r, g, b), own)]
    mask = ImageChops.multiply(ImageChops.multiply(near[0], near[1]), near[2])
    done = Image.composite(Image.new('RGB', image.size, CREAM), image.convert('RGB'), mask)
    done.putalpha(alpha)
    return done


def save(image, box, name, scale, is_template=False):
    box = (max(box[0] - ROOM, 0), max(box[1] - ROOM, 0), min(box[2] + ROOM, image.width), min(box[3] + ROOM, image.height))
    cut = image.crop(box) if is_template else even(image).crop(box)
    cut = cut.convert('RGBa').resize((round(cut.width * scale), round(cut.height * scale)), Image.LANCZOS).convert('RGBA')
    folder = os.path.join(CATALOG, name + '.imageset')
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    # Five flat colors: a palette loses nothing and is a fraction of the size.
    cut.quantize(128, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE).save(os.path.join(folder, name + '.png'), optimize=True)
    with open(os.path.join(folder, 'Contents.json'), 'w') as file:
        contents = {'images': [{'idiom': 'universal', 'filename': name + '.png'}], 'info': {'author': 'xcode', 'version': 1}}
        if is_template:
            contents['properties'] = {'template-rendering-intent': 'template'}
        json.dump(contents, file, indent=2)


art, missing = sys.argv[1], []
for old in glob.glob(CATALOG + '/*.imageset'):
    if not re.match('(sit|peek)(-blink)?.imageset$', os.path.basename(old)):
        shutil.rmtree(old)


def drawing(name):
    path = os.path.join(art, name.split('-')[0] + 's', name + '.png')
    if not os.path.exists(path):
        return name
    image = Image.open(path).convert('RGBA')
    if name.startswith('pose'):
        save(image, union([solid(image), SITTING]), name, 0.36)
    elif name.startswith('scene'):
        save(image, solid(image), name, 0.72)
    else:
        save(image, solid(image), name, 0.36, is_template=True)


def animation(name):
    frames = sorted(glob.glob(os.path.join(art, 'animations', name, name + '-*.png')))
    expected = 8 if name == 'walk' else 6
    if len(frames) != expected:
        return f'{name} ({len(frames)} of {expected})'
    images = [Image.open(f).convert('RGBA') for f in frames]
    box = union([solid(i) for i in images])
    for number, image in enumerate(images, 1):
        save(image, box, f'{name}-{number:02d}', 0.32)


clips = CODE[CODE.index('enum Clip'):CODE.index('var frames')]
names = [quoted or re.sub('([A-Z])', r'-\1', plain).lower() for plain, quoted in re.findall(r'(\w+)(?: = "([a-z-]+)")?(?=,|\n)', re.sub(r'enum.*|case ', '', clips))]
# Pillow lets go of Python's lock while it works, and three at once stay small in memory.
with ThreadPoolExecutor(3) as pool:
    missing += [m for m in pool.map(drawing, sorted(set(re.findall(r'"((?:pose|scene|stamp)-[a-z-]+)"', CODE)))) if m]
    missing += [m for m in pool.map(animation, names) if m]

# The other app icons: the cat on plain white, and on black in the dark. One flat
# size, filled to the edge: iOS cuts the corners itself.
# The number is how much wider than the icon the cat is.
ICONS = {
    'CatAwake': (os.path.join(HERE, 'cat-sit.png'), 1.36),
    'CatAsleep': (os.path.join(art, 'poses', 'pose-sleep-loaf.png'), 1.27),
    'CatPeeking': (os.path.join(HERE, 'cat-peek.png'), 'ledge'),
}


def write(folder, contents, images):
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    for name, image in images.items():
        image.quantize(128, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(os.path.join(folder, name), optimize=True)
    with open(os.path.join(folder, 'Contents.json'), 'w') as file:
        json.dump({'images': contents, 'info': {'author': 'xcode', 'version': 1}}, file, indent=2)


def without_specks(image):
    image = image.copy()
    image.putalpha(image.getchannel('A').point(lambda v: v if v > 40 else 0))
    return image.crop(image.getbbox())


def icon(drawing, stands, dark, side=1024):
    """The cat as large as a small icon needs. On black its dark outline goes with the page, and the cream stands."""
    page = Image.new('RGBA', (side, side), (0, 0, 0, 255) if dark else (255, 255, 255, 255))
    cat = even(drawing)
    if stands == 'ledge':
        # The ledge it looks over runs across the whole icon.
        width = round(side * 1.04)
        cat = cat.resize((width, round(cat.height * width / cat.width)), Image.LANCZOS)
        page.alpha_composite(cat.crop((round(side * 0.02), 0, round(side * 0.02) + side, cat.height)), (0, round(side * 0.80) - cat.height))
    else:
        # Close up, off the bottom edge: whole, its face is a few pixels on the Home Screen.
        width = round(side * stands)
        cat = cat.resize((width, round(cat.height * width / cat.width)), Image.LANCZOS)
        # The head in the middle, and the tail off the side.
        left = round(width * 0.465) - side // 2
        page.alpha_composite(cat.crop((left, 0, left + side, min(cat.height, round(side * 0.8)))), (0, round(side * 0.2)))
    return page.convert('RGB')


ASSETS = os.path.join(CATALOG, '..')
for name, (path, stands) in ICONS.items():
    if not os.path.exists(path):
        missing.append(name)
        continue
    drawing = without_specks(Image.open(path).convert('RGBA'))
    dark = [{'appearance': 'luminosity', 'value': 'dark'}]
    large = {'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}
    light_icon, dark_icon = icon(drawing, stands, False), icon(drawing, stands, True)
    write(os.path.join(ASSETS, name + '.appiconset'), [
        {**large, 'filename': name + '.png'}, {**large, 'filename': name + '-Dark.png', 'appearances': dark},
    ], {name + '.png': light_icon, name + '-Dark.png': dark_icon})
    # An app can't read its own icons, so the row in Settings has small copies.
    small = {'idiom': 'universal'}
    write(os.path.join(ASSETS, 'Icons', name + 'Preview.imageset'), [
        {**small, 'filename': name + '.png'}, {**small, 'filename': name + '-Dark.png', 'appearances': dark},
    ], {name + '.png': light_icon.resize((216, 216), Image.LANCZOS), name + '-Dark.png': dark_icon.resize((216, 216), Image.LANCZOS)})

usual = [Image.open(os.path.join(ASSETS, 'AppIcon.appiconset', file)).convert('RGB').resize((216, 216), Image.LANCZOS) for file in ('AppIcon.png', 'AppIcon-Dark.png')]
write(os.path.join(ASSETS, 'Icons', 'UsualPreview.imageset'), [
    {'idiom': 'universal', 'filename': 'Usual.png'},
    {'idiom': 'universal', 'filename': 'Usual-Dark.png', 'appearances': [{'appearance': 'luminosity', 'value': 'dark'}]},
], {'Usual.png': usual[0], 'Usual-Dark.png': usual[1]})

size = sum(os.path.getsize(f) for f in glob.glob(CATALOG + '/*/*.png'))
print(f'{len(glob.glob(CATALOG + "/*.imageset"))} drawings, {size / 1e6:.1f} MB. Missing: {", ".join(missing) or "none"}')
