#!/usr/bin/env python3
"""Draw the Chew Box driver icons (sunset tile with the CHEW. mark's dot).

Writes control4/chewbox/icons/device_{sm,lg,70,90,300,512}.png. Pillow only, so
the repo keeps no design-tool binaries; re-run to regenerate.
"""
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(HERE), "chewbox", "icons")

SKY = [(0.0, (23, 33, 63)), (0.35, (46, 42, 85)), (0.55, (108, 47, 85)),
       (0.72, (178, 58, 52)), (0.86, (224, 90, 34)), (1.0, (243, 155, 67))]


def lerp(stops, t):
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t <= t1:
            f = (t - t0) / (t1 - t0) if t1 > t0 else 0
            return tuple(int(a + (b - a) * f) for a, b in zip(c0, c1))
    return stops[-1][1]


def draw(size):
    s = size * 4
    sky = Image.new("RGBA", (s, s))
    px = ImageDraw.Draw(sky)
    for y in range(s):
        px.line([(0, y), (s, y)], fill=lerp(SKY, y / (s - 1)) + (255,))
    d = ImageDraw.Draw(sky)
    # sun
    r = int(s * 0.17)
    cx, cy = int(s * 0.64), int(s * 0.48)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(248, 236, 210, 255))
    # dunes
    d.polygon([(0, int(s * .74)), (s * .35, int(s * .68)), (s * .7, int(s * .75)), (s, int(s * .70)), (s, s), (0, s)],
              fill=(154, 58, 34, 255))
    d.polygon([(0, int(s * .86)), (s * .45, int(s * .80)), (s, int(s * .87)), (s, s), (0, s)], fill=(44, 26, 18, 255))
    # rounded mask
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=255)
    out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    out.paste(sky, (0, 0), mask)
    return out.resize((size, size), Image.LANCZOS)


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, size in [("sm", 16), ("lg", 32), ("70", 70), ("90", 90), ("300", 300), ("512", 512)]:
        draw(size).save(os.path.join(OUT, "device_%s.png" % name))
    print("wrote icons to", OUT)


if __name__ == "__main__":
    main()
