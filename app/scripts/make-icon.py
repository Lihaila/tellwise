"""Build the Tellwise app icon in Apple's layered format (macOS 26 Liquid Glass).

    .venv/bin/python -I app/scripts/make-icon.py

Writes app/Resources/AppIcon.icon (icon.json + layer PNGs): a white speech
bubble and an indigo pointer as separate glass layers over an indigo-to-blue
fill. The system clips it to its icon shape and renders Light, Dark, Clear and
Tinted styles. bundle.sh compiles it with actool into Assets.car plus a legacy
AppIcon.icns for macOS 14 and 15. Also renders assets/tellwise-logo.png with
ictool for the README and the in-app mark.
"""
import json
import shutil
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ICON = ROOT / "app/Resources/AppIcon.icon"
ICTOOL = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
S = 4  # supersampling
N = 1024


def layer(draw_fn) -> Image.Image:
    img = Image.new("RGBA", (N * S, N * S), (0, 0, 0, 0))
    draw_fn(ImageDraw.Draw(img))
    return img.resize((N, N), Image.LANCZOS)


def bubble(d: ImageDraw.ImageDraw) -> None:
    # Full-bleed canvas: keep the glyph inside the central ~70% the mask leaves.
    d.rounded_rectangle([200 * S, 250 * S, 824 * S, 718 * S], 168 * S, fill="white")
    d.polygon([(306 * S, 670 * S), (272 * S, 846 * S), (466 * S, 708 * S)], fill="white")
    for i, cx in enumerate((300, 362)):
        c = (129, 140, 248) if i == 0 else (99, 102, 241)
        d.ellipse([(cx - 24) * S, (482 - 24) * S, (cx + 24) * S, (482 + 24) * S], fill=c)


def pointer(d: ImageDraw.ImageDraw) -> None:
    k, ox, oy = 11.6, 430, 312
    pts = [(0, 0), (0, 28), (7, 21.5), (11.5, 31.5), (16, 29.5), (11.6, 19.8), (21, 19.8)]
    d.polygon([((ox + x * k) * S, (oy + y * k) * S) for x, y in pts], fill=(49, 46, 129))


def main() -> None:
    if ICON.exists():
        shutil.rmtree(ICON)
    (ICON / "Assets").mkdir(parents=True)
    layer(bubble).save(ICON / "Assets/bubble.png")
    layer(pointer).save(ICON / "Assets/pointer.png")
    glass = {"shadow": {"kind": "neutral", "opacity": 0.5}, "translucency": {"enabled": True, "value": 0.4}}
    doc = {
        "fill": {"linear-gradient": ["srgb:0.54510,0.57647,0.97647,1.00000",
                                     "srgb:0.18431,0.37255,0.90980,1.00000"]},
        "groups": [
            {"layers": [{"image-name": "pointer.png", "name": "pointer"}], **glass},
            {"layers": [{"image-name": "bubble.png", "name": "bubble"}], **glass},
        ],
        "supported-platforms": {"squares": ["macOS"]},
    }
    (ICON / "icon.json").write_text(json.dumps(doc, indent=2) + "\n")
    out = ROOT / "assets/tellwise-logo.png"
    subprocess.run([ICTOOL, str(ICON), "--export-image", "--output-file", str(out), "--platform", "macOS",
                    "--rendition", "Default", "--width", "512", "--height", "512", "--scale", "2"], check=True)
    print("wrote", ICON, "and", out)


if __name__ == "__main__":
    main()
