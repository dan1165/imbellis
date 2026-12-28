#!/usr/bin/env python3
"""Generate Imbellis's app icon: a pure white betta fish on pure black.

The mark is drawn procedurally with Pillow on a 2048x2048 supersampled
canvas and downsampled to 1024x1024. No external artwork is used.
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
S = 2048
FINAL = 1024
WHITE = (255, 255, 255, 255)
BLACK = (0, 0, 0, 255)


def catmull_rom_closed(points: list[tuple[float, float]], samples: int = 18) -> list[tuple[float, float]]:
    """Smooth closed curve through polygon control points."""
    n = len(points)
    out: list[tuple[float, float]] = []
    for i in range(n):
        p0 = points[(i - 1) % n]
        p1 = points[i]
        p2 = points[(i + 1) % n]
        p3 = points[(i + 2) % n]
        for s in range(samples):
            t = s / samples
            t2 = t * t
            t3 = t2 * t
            x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t
                       + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2
                       + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
            y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t
                       + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2
                       + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
            out.append((x, y))
    return out


def part_mask(points: list[tuple[float, float]], blur: float = 1.0) -> Image.Image:
    mask = Image.new("L", (S, S), 0)
    smoothed = catmull_rom_closed(points)
    ImageDraw.Draw(mask).polygon(smoothed, fill=255)
    if blur > 0:
        mask = mask.filter(ImageFilter.GaussianBlur(blur))
    return mask


def apply_mask_alpha(mask: Image.Image, alpha: int) -> Image.Image:
    return mask.point(lambda v: int(v * alpha / 255))


def draw_fish() -> Image.Image:
    """White betta fish facing left with flowing veil fins and black detail lines."""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    tail_pts = [
        (1218, 1010), (1320, 890), (1430, 760), (1528, 700), (1588, 748),
        (1552, 870), (1508, 968), (1478, 1048), (1522, 1150), (1580, 1260),
        (1560, 1328), (1472, 1338), (1372, 1268), (1262, 1150), (1214, 1088),
    ]
    dorsal_pts = [
        (860, 930), (900, 790), (1010, 690), (1150, 626), (1290, 650),
        (1348, 730), (1300, 800), (1180, 838), (1050, 880), (930, 930),
    ]
    anal_pts = [
        (900, 1150), (960, 1270), (1070, 1368), (1200, 1420), (1308, 1396),
        (1328, 1310), (1250, 1238), (1120, 1178), (1000, 1140),
    ]
    ventral_a = [(770, 1168), (748, 1230), (770, 1310), (822, 1248), (842, 1180)]
    ventral_b = [(840, 1178), (836, 1260), (870, 1330), (902, 1256), (900, 1188)]
    body_pts = [
        (628, 1036), (670, 944), (760, 874), (880, 846), (1000, 864),
        (1098, 908), (1172, 968), (1232, 1012), (1254, 1038), (1252, 1066),
        (1222, 1088), (1148, 1128), (1040, 1176), (910, 1208), (790, 1196),
        (700, 1144), (646, 1088),
    ]
    pectoral_pts = [(812, 1060), (900, 1072), (986, 1136), (948, 1170), (862, 1140), (806, 1096)]

    tail_mask = part_mask(tail_pts)
    dorsal_mask = part_mask(dorsal_pts)
    anal_mask = part_mask(anal_pts)
    ventral_a_mask = part_mask(ventral_a)
    ventral_b_mask = part_mask(ventral_b)
    body_mask = part_mask(body_pts)
    pectoral_mask = part_mask(pectoral_pts)

    def fill(mask: Image.Image, colour: tuple[int, int, int, int], opacity: int = 255) -> Image.Image:
        part = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        solid = Image.new("RGBA", (S, S), colour)
        part.paste(solid, (0, 0), apply_mask_alpha(mask, opacity))
        return part

    def rays(lines: list[tuple[tuple[int, int], tuple[int, int]]], mask: Image.Image,
             colour: tuple[int, int, int, int], width: int = 6) -> Image.Image:
        overlay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        od = ImageDraw.Draw(overlay)
        for a, b in lines:
            od.line([a, b], fill=colour, width=width)
        overlay.putalpha(ImageChops.multiply(overlay.split()[3], mask))
        return overlay

    tail_rays = [
        ((1248, 1048), (1310, 892)), ((1250, 1048), (1416, 772)), ((1252, 1048), (1500, 712)),
        ((1254, 1048), (1568, 760)), ((1252, 1048), (1528, 880)), ((1250, 1048), (1478, 1010)),
        ((1248, 1052), (1482, 1100)), ((1250, 1050), (1540, 1210)), ((1250, 1052), (1562, 1300)),
        ((1246, 1054), (1466, 1320)), ((1244, 1054), (1368, 1248)),
    ]
    dorsal_rays = [
        ((890, 900), (960, 760)), ((930, 890), (1060, 680)), ((980, 882), (1160, 642)),
        ((1030, 878), (1248, 672)), ((1080, 872), (1300, 760)),
    ]
    anal_rays = [
        ((940, 1190), (1010, 1310)), ((990, 1176), (1100, 1368)), ((1050, 1168), (1200, 1400)),
        ((1110, 1170), (1274, 1378)), ((1160, 1184), (1300, 1318)),
    ]

    # Fins behind the body.
    layer = Image.alpha_composite(layer, fill(tail_mask, WHITE))
    layer = Image.alpha_composite(layer, rays(tail_rays, tail_mask, (0, 0, 0, 150), 7))
    layer = Image.alpha_composite(layer, fill(dorsal_mask, WHITE))
    layer = Image.alpha_composite(layer, rays(dorsal_rays, dorsal_mask, (0, 0, 0, 140), 7))
    layer = Image.alpha_composite(layer, fill(anal_mask, WHITE))
    layer = Image.alpha_composite(layer, rays(anal_rays, anal_mask, (0, 0, 0, 140), 7))
    layer = Image.alpha_composite(layer, fill(ventral_a_mask, WHITE))
    layer = Image.alpha_composite(layer, fill(ventral_b_mask, WHITE))

    # Body.
    layer = Image.alpha_composite(layer, fill(body_mask, WHITE))

    # Subtle gray flank curve to separate the body from the fins while staying monochrome.
    body_detail = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(body_detail)
    gill = catmull_rom_closed([(790, 956), (764, 1002), (756, 1058), (772, 1104), (788, 1060), (800, 1004)])
    bd.line(gill + [gill[0]], fill=(0, 0, 0, 190), width=10)
    bd.arc((616, 1024, 700, 1102), 25, 150, fill=(0, 0, 0, 210), width=10)
    body_detail.putalpha(ImageChops.multiply(body_detail.split()[3], body_mask))
    layer = Image.alpha_composite(layer, body_detail)

    # Pectoral fin over the body, separated by black contour and rays.
    layer = Image.alpha_composite(layer, fill(pectoral_mask, WHITE))
    outline = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    od = ImageDraw.Draw(outline)
    pec_curve = catmull_rom_closed(pectoral_pts)
    od.line(pec_curve + [pec_curve[0]], fill=(0, 0, 0, 190), width=8)
    outline.putalpha(ImageChops.multiply(outline.split()[3], pectoral_mask))
    layer = Image.alpha_composite(layer, outline)
    pec_rays = rays([
        ((830, 1072), (968, 1128)), ((826, 1080), (934, 1152)), ((820, 1086), (888, 1146)),
    ], pectoral_mask, (0, 0, 0, 150), 6)
    layer = Image.alpha_composite(layer, pec_rays)

    # Eye: black pupil with a small white highlight.
    ex, ey = 712, 996
    eye = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ed = ImageDraw.Draw(eye)
    ed.ellipse((ex - 38, ey - 38, ex + 38, ey + 38), fill=BLACK)
    ed.ellipse((ex - 20, ey - 24, ex - 4, ey - 8), fill=WHITE)
    layer = Image.alpha_composite(layer, eye)

    return layer


def base_icon() -> Image.Image:
    fish = draw_fish()
    scale = 1.08
    scaled_size = int(round(S * scale))
    scaled = fish.resize((scaled_size, scaled_size), Image.LANCZOS)
    left = (scaled_size - S) // 2
    top = (scaled_size - S) // 2
    cropped = scaled.crop((left, top, left + S, top + S))
    canvas = Image.new("RGBA", (S, S), BLACK)
    bbox = cropped.getchannel("A").getbbox()
    if bbox is not None:
        dx = (S - (bbox[2] - bbox[0])) // 2 - bbox[0]
        dy = (S - (bbox[3] - bbox[1])) // 2 - bbox[1]
        canvas.paste(cropped, (dx, dy), cropped)
    return canvas


def main() -> None:
    icon = base_icon().convert("RGB").resize((FINAL, FINAL), Image.LANCZOS)
    out = ROOT / "icon.png"
    icon.save(out, optimize=True)
    print(f"Wrote {out} ({FINAL}x{FINAL})")


if __name__ == "__main__":
    main()
