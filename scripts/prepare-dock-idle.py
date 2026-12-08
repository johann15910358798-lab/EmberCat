#!/usr/bin/env python3
"""Derive the resting Dock cat and gaze layers from the redrawn artwork.

Offline and deterministic; requires Pillow.
The original artwork is never modified.
"""

from pathlib import Path
from collections import deque
import hashlib
import json
from statistics import median

from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Artwork/DockIdleCat/black-cat-resting-sunburst.png"
REFERENCE = ROOT / "Artwork/DockIdleCat/black-cat-original.png"
PORTRAIT = ROOT / "Sources/EmberCat/Resources/DockIdleCat/CatIdle.png"
SIZE = 1024


def placement(source):
    # Ignore nearly transparent export specks when centering the illustration.
    bounds = source.getchannel("A").point(lambda alpha: 255 if alpha >= 8 else 0).getbbox()
    if bounds is None:
        raise ValueError("The cat artwork is fully transparent")
    left, top, right, bottom = bounds
    bounds = (max(0, left - 4), max(0, top - 4),
              min(source.width, right + 4), min(source.height, bottom + 4))
    cat = source.crop(bounds)
    cat.thumbnail((880, 880), Image.Resampling.LANCZOS)
    solid = cat.getchannel("A").point(lambda alpha: 255 if alpha >= 128 else 0).getbbox()
    # Register the chin and paws to the same ground line used by DockOrbitPath.
    position = ((SIZE - cat.width) // 2, 887 - solid[3])
    return bounds, cat.size, position


def place_layer(layer, geometry):
    bounds, size, position = geometry
    result = Image.new("RGBA", (SIZE, SIZE))
    result.alpha_composite(layer.crop(bounds).resize(size, Image.Resampling.LANCZOS), position)
    return result


def convex_hull(points):
    points = sorted(set(points))

    def cross(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    halves = []
    for sequence in (points, reversed(points)):
        half = []
        for point in sequence:
            while len(half) > 1 and cross(half[-2], half[-1], point) <= 0:
                half.pop()
            half.append(point)
        halves.extend(half[:-1])
    return halves


def eye_layers(source):
    """Lift the original pupils, including highlights; repair only their old footprint."""
    base = source.copy()
    pupils = []
    both_eyes = Image.new("L", source.size)
    pixels = source.load()
    for box, seed in [((535, 495, 743, 690), (656, 585)),
                      ((887, 484, 1090, 679), (970, 574))]:
        left, top, right, bottom = box
        amber = {}
        for y in range(top, bottom):
            for x in range(left, right):
                r, g, b, a = pixels[x, y]
                if a > 128 and r > 160 and g > 70 and b < 140 and r > g * 1.1 and g > b * 1.25:
                    amber[x, y] = (r, g, b)
        if len(amber) < 100:
            raise ValueError("Could not locate the amber eye in the supplied artwork")
        aperture = Image.new("L", source.size)
        ImageDraw.Draw(aperture).polygon(convex_hull(amber), fill=255)
        inside = aperture.load()
        pupil = Image.new("L", source.size)
        component = pupil.load()
        queue = deque([seed])
        seen = {seed}
        while queue:
            x, y = queue.popleft()
            if not inside[x, y] or (x, y) in amber:
                continue
            component[x, y] = 255
            for p in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if left <= p[0] < right and top <= p[1] < bottom and p not in seen:
                    queue.append(p)
                    seen.add(p)
        if pupil.getbbox() is None:
            raise ValueError("Could not isolate the original pupil")

        rows = {}
        for (x, y), rgb in amber.items():
            rows.setdefault(y, []).append(rgb)
        palette = {y: tuple(round(median(values)) for values in zip(*samples))
                   for y, samples in rows.items()}
        fill = source.copy()
        draw = ImageDraw.Draw(fill)
        for y in range(top, bottom):
            nearest = min(palette, key=lambda row: abs(row - y))
            draw.line((left, y, right - 1, y), fill=(*palette[nearest], 255))
        fill = fill.filter(ImageFilter.GaussianBlur(2))
        fill.putalpha(source.getchannel("A"))
        repair = ImageChops.multiply(pupil.filter(ImageFilter.MaxFilter(5))
                                    .filter(ImageFilter.GaussianBlur(0.5)), aperture)
        base = Image.composite(fill, base, repair)
        lifted = source.copy()
        lifted.putalpha(ImageChops.multiply(source.getchannel("A"),
                                           pupil.filter(ImageFilter.GaussianBlur(0.4))))
        # Neutral eyes face forward; both later move in the same cursor direction.
        eye_bounds, pupil_bounds = aperture.getbbox(), pupil.getbbox()
        dx = round((eye_bounds[0]+eye_bounds[2]-pupil_bounds[0]-pupil_bounds[2])/2)
        dy = round((eye_bounds[1]+eye_bounds[3]-pupil_bounds[1]-pupil_bounds[3])/2)
        centered = Image.new("RGBA", source.size)
        centered.alpha_composite(lifted, (dx, dy))
        pupils.append(centered)
        both_eyes = ImageChops.lighter(both_eyes, aperture.filter(ImageFilter.GaussianBlur(0.35)))
    mask = Image.new("RGBA", source.size, (255, 255, 255, 0))
    mask.putalpha(both_eyes)
    return base, pupils, mask


def main():
    PORTRAIT.parent.mkdir(parents=True, exist_ok=True)
    source = Image.open(SOURCE).convert("RGBA")
    geometry = placement(source)
    base, pupils, mask = eye_layers(source)
    layers = {"CatIdleBase.png": place_layer(base, geometry),
              "CatPupilLeft.png": place_layer(pupils[0], geometry),
              "CatPupilRight.png": place_layer(pupils[1], geometry),
              "CatEyesMask.png": place_layer(mask, geometry)}
    for name, image in layers.items():
        image.save(PORTRAIT.parent / name, optimize=True)
    original = layers["CatIdleBase.png"].copy()
    for name in ["CatPupilLeft.png", "CatPupilRight.png"]:
        pupil = layers[name].copy()
        pupil.putalpha(ImageChops.multiply(pupil.getchannel("A"), layers["CatEyesMask.png"].getchannel("A")))
        original.alpha_composite(pupil)
    original.resize((256, 256), Image.Resampling.LANCZOS).save(PORTRAIT, optimize=True)
    manifest = {
        "source": str(SOURCE.relative_to(ROOT)),
        "sourceKind": "Resting pose redrawn from the user-supplied cat with the previously used image API",
        "sourceSha256": hashlib.sha256(SOURCE.read_bytes()).hexdigest(),
        "reference": str(REFERENCE.relative_to(ROOT)),
        "referenceSha256": hashlib.sha256(REFERENCE.read_bytes()).hexdigest(),
        "provider": "https://api.aimindsky.com/v1",
        "model": "gpt-image-2.5-sunburst",
        "generatedOn": "2026-12-08",
        "prompt": "Artwork/DockIdleCat/black-cat-resting.prompt.txt",
        "cropBounds": list(geometry[0]),
        "solidAlphaBounds": list(original.getchannel("A").point(lambda a: 255 if a >= 128 else 0).getbbox()),
        "generator": "scripts/prepare-dock-idle.py",
        "uses": ["resting cat at the center of the Dock at every output speed", "mouse-following pupils"],
        "eyeLayers": "Pupils and highlights lifted and centered in their fixed apertures; amber repaired underneath",
        "outputs": {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                    for path in [PORTRAIT] + [PORTRAIT.parent / name for name in layers]},
    }
    (SOURCE.parent / "provenance.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
