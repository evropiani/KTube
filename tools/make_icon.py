#!/usr/bin/env python3
"""
Draws KTube's logo: the K of the other K apps (Kultr, Kinema, KultrDL), an
outline with round ends, whose stem stands on YouTube's play button (a
rounded rectangle with a play triangle in it).

    pip install shapely pillow
    python3 tools/make_icon.py            # writes the app icons and docs/logo.png

Geometry is in a 1024 square; the outline is 48 wide, like Kultr's K.
"""
import math, os, sys
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import unary_union
from shapely import affinity
from PIL import Image, ImageDraw

STROKE = 48
R = 82  # half-width of the K's strokes (to the middle of the outline)

def capsule(a, b, r):
    return LineString([a, b]).buffer(r, quad_segs=64)

def rounded_rect(cx, cy, w, h, rad):
    return box(cx - w / 2 + rad, cy - h / 2 + rad, cx + w / 2 - rad, cy + h / 2 - rad).buffer(rad, quad_segs=64)

def glyph(jy=470, btop=615, bcx=339, bw=330, bh=232, brad=72, gap=22, tri=0.46):
    """The K (arms meeting at height jy) and the play button its stem stands on."""
    sx = 339
    j = (500, jy)
    bcy = btop + bh / 2
    parts = [
        capsule((sx, jy - 182), (sx, bcy), R),
        capsule((684, jy - 184), j, R),
        capsule((684, jy + 184), j, R),
        Polygon([(sx + 82, jy - 42), j, (sx + 82, jy + 42), (sx, jy)]),
    ]
    # Round the inside corners where strokes meet, as in Kultr's K.
    shape = unary_union(parts).buffer(26, quad_segs=32).buffer(-26, quad_segs=32)
    k = shape.buffer(STROKE / 2, quad_segs=64).difference(shape.buffer(-STROKE / 2, quad_segs=64))
    # YouTube's button: solid, with the play triangle cut out, and a little
    # space around it so the K's lines stop short of it.
    button = rounded_rect(bcx, bcy, bw, bh, brad)
    h = bh * tri
    w = h * 0.94
    cx = bcx + w * 0.08
    triangle = Polygon([(cx - w / 2, bcy - h / 2), (cx + w / 2, bcy), (cx - w / 2, bcy + h / 2)]).buffer(-12).buffer(12, quad_segs=32)
    g = unary_union([k.difference(button.buffer(gap, quad_segs=64)), button.difference(triangle)])
    # Fit it in the same space as the other K icons (about 600 of 1024).
    minx, miny, maxx, maxy = g.bounds
    s = 600 / max(maxx - minx, maxy - miny)
    return affinity.scale(g, s, s, origin=(512, 512))

def render(geom, bg, fg, size=1024, scale=4, offset=(0, 0)):
    big = size * scale
    im = Image.new("RGB", (big, big), bg)
    d = ImageDraw.Draw(im)
    geoms = getattr(geom, "geoms", [geom])
    for g in geoms:
        ext = [((x + offset[0]) * scale * size / 1024, (y + offset[1]) * scale * size / 1024) for x, y in g.exterior.coords]
        d.polygon(ext, fill=fg)
        for hole in g.interiors:
            pts = [((x + offset[0]) * scale * size / 1024, (y + offset[1]) * scale * size / 1024) for x, y in hole.coords]
            d.polygon(pts, fill=bg)
    return im.resize((size, size), Image.LANCZOS)

def centered(geom):
    minx, miny, maxx, maxy = geom.bounds
    return (512 - (minx + maxx) / 2, 512 - (miny + maxy) / 2)

PALETTES = {
    "AppIcon": ((246, 240, 229), (232, 89, 12)),          # Cream
    "AppIcon-Ember": ((232, 89, 12), (246, 240, 229)),    # Ember
    "AppIcon-Night": ((20, 20, 20), (255, 122, 61)),      # Night
    "AppIcon-Classic": ((37, 37, 37), (50, 73, 122)),     # Classic
}

if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if len(sys.argv) > 1 and sys.argv[1] == "preview":
        out = sys.argv[2]
        g = glyph()
        sheet = Image.new("RGB", (512 * len(PALETTES), 512), (255, 255, 255))
        for i, (bg, fg) in enumerate(PALETTES.values()):
            sheet.paste(render(g, bg, fg, size=512, offset=centered(g)), (512 * i, 0))
        sheet.save(out)
        sys.exit(0)
    g = glyph()
    off = centered(g)
    assets = os.path.join(root, "KTube", "Assets.xcassets")
    for name, (bg, fg) in PALETTES.items():
        im = render(g, bg, fg, offset=off)
        folder = os.path.join(assets, f"{name}.appiconset")
        os.makedirs(folder, exist_ok=True)
        im.save(os.path.join(folder, f"{name}.png"))
        preview = name.replace("AppIcon-", "IconPreview").replace("AppIcon", "IconPreviewCream")
        pfolder = os.path.join(assets, f"{preview}.imageset")
        os.makedirs(pfolder, exist_ok=True)
        im.resize((180, 180), Image.LANCZOS).save(os.path.join(pfolder, f"{preview}.png"))
    # The logo on a transparent background, for the app's own screens and the README.
    big = render(g, (246, 240, 229), (232, 89, 12), offset=off)
    mask = render(g, (0, 0, 0), (255, 255, 255), offset=off).convert("L")
    logo = Image.new("RGBA", (1024, 1024), (232, 89, 12, 0))
    logo.paste(Image.new("RGBA", (1024, 1024), (232, 89, 12, 255)), (0, 0), mask)
    lf = os.path.join(assets, "KTubeLogo.imageset")
    os.makedirs(lf, exist_ok=True)
    logo.save(os.path.join(lf, "KTubeLogo.png"))
    os.makedirs(os.path.join(root, "docs"), exist_ok=True)
    # docs/logo.png: the icon with iOS's rounded corners.
    rounded = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    m = Image.new("L", (4096, 4096), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, 4095, 4095), radius=920, fill=255)
    rounded.paste(big, (0, 0), m.resize((1024, 1024), Image.LANCZOS))
    rounded.save(os.path.join(root, "docs", "logo.png"))
    big.save(os.path.join(root, "docs", "icon.png"))
    print("icons written")
