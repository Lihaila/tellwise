"""Draw the Tellwise app icon: a speech bubble holding a pointer.

    .venv/bin/python app/scripts/make-icon.py

Writes app/Resources/AppIcon.icns and assets/tellwise-logo.png (1024 px).
Needs Pillow (already a brain dependency) and iconutil (Command Line Tools).
"""
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
S = 4  # supersampling
N = 1024 * S


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def draw() -> Image.Image:
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    # macOS icon grid: 824 px tile centred in 1024, corner radius ~185.
    m, r = 100 * S, 185 * S
    top, bottom = (99, 102, 241), (37, 99, 235)  # indigo-500 -> blue-600
    grad = Image.new("RGB", (N, N))
    gd = ImageDraw.Draw(grad)
    for y in range(N):
        gd.line([(0, y), (N, y)], fill=lerp(top, bottom, y / N))
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle([m, m, N - m, N - m], r, fill=255)
    # soft drop shadow under the tile
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([m, m + 14 * S, N - m, N - m + 14 * S], r, fill=(15, 23, 42, 90))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(18 * S)))
    tile = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    tile.paste(grad, (0, 0), mask)
    img.alpha_composite(tile)

    d = ImageDraw.Draw(img)
    # speech bubble with a tail at lower left
    bx0, by0, bx1, by1 = 232 * S, 262 * S, 792 * S, 682 * S
    d.rounded_rectangle([bx0, by0, bx1, by1], 150 * S, fill="white")
    d.polygon([(330 * S, 640 * S), (300 * S, 800 * S), (470 * S, 676 * S)], fill="white")

    # pointer cursor inside the bubble
    def P(x, y, ox=440, oy=318, k=10.5):
        return ((ox + x * k) * S, (oy + y * k) * S)
    arrow = [P(0, 0), P(0, 28), P(7, 21.5), P(11.5, 31.5), P(16, 29.5), P(11.6, 19.8), P(21, 19.8)]
    ink = (49, 46, 129)  # indigo-900
    d.polygon(arrow, fill=ink)
    # two "voice" dots to the left of the pointer
    for i, cx in enumerate((316, 372)):
        d.ellipse([(cx - 22) * S, (472 - 22) * S, (cx + 22) * S, (472 + 22) * S], fill=(99, 102, 241) if i else (129, 140, 248))
    return img.resize((1024, 1024), Image.LANCZOS)


def main() -> None:
    icon = draw()
    (ROOT / "assets").mkdir(exist_ok=True)
    icon.save(ROOT / "assets/tellwise-logo.png")
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "AppIcon.iconset"
        iconset.mkdir()
        for px in (16, 32, 128, 256, 512):
            icon.resize((px, px), Image.LANCZOS).save(iconset / f"icon_{px}x{px}.png")
            icon.resize((px * 2, px * 2), Image.LANCZOS).save(iconset / f"icon_{px}x{px}@2x.png")
        out = ROOT / "app/Resources/AppIcon.icns"
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out)], check=True)
    print("wrote", out, "and assets/tellwise-logo.png")


if __name__ == "__main__":
    shutil.which("iconutil") or SystemExit("iconutil missing: xcode-select --install")
    main()
