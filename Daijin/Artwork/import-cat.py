#!/usr/bin/env python3
"""Puts the cat's drawings into the asset catalog, at the size the app shows them.

    import-cat.py ART_FOLDER        needs Pillow

ART_FOLDER has poses/, scenes/, stamps/ and animations/<name>/ as 2048-pixel PNGs with
transparency. Only what CatArt.swift names is taken. The size of the cat stays
the same from pose to pose, and all drawings of an animation share one frame.
"""
import glob, json, os, re, shutil, sys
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
for name in sorted(set(re.findall(r'"((?:pose|scene|stamp)-[a-z-]+)"', CODE))):
    path = os.path.join(art, name.split('-')[0] + 's', name + '.png')
    if not os.path.exists(path):
        missing.append(name)
        continue
    image = Image.open(path).convert('RGBA')
    if name.startswith('pose'):
        save(image, union([solid(image), SITTING]), name, 0.36)
    elif name.startswith('scene'):
        save(image, solid(image), name, 0.72)
    else:
        save(image, solid(image), name, 0.36, is_template=True)

clips = CODE[CODE.index('enum Clip'):CODE.index('var frames')]
names = [quoted or re.sub('([A-Z])', r'-\1', plain).lower() for plain, quoted in re.findall(r'(\w+)(?: = "([a-z-]+)")?(?=,|\n)', re.sub(r'enum.*|case ', '', clips))]
for name in names:
    frames = sorted(glob.glob(os.path.join(art, 'animations', name, name + '-*.png')))
    expected = 8 if name == 'walk' else 6
    if len(frames) != expected:
        missing.append(f'{name} ({len(frames)} of {expected})')
        continue
    images = [Image.open(f).convert('RGBA') for f in frames]
    box = union([solid(i) for i in images])
    for number, image in enumerate(images, 1):
        save(image, box, f'{name}-{number:02d}', 0.32)

size = sum(os.path.getsize(f) for f in glob.glob(CATALOG + '/*/*.png'))
print(f'{len(glob.glob(CATALOG + "/*.imageset"))} drawings, {size / 1e6:.1f} MB. Missing: {", ".join(missing) or "none"}')
