# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow", "resvg-py"]
# ///
"""Makes the icons of Windows, Linux, Android and the browser extension from icon.svg: uv run icon/make.py"""

import io
from pathlib import Path

import resvg_py
from PIL import Image

app = Path(__file__).resolve().parent.parent


def render(size: int) -> Image.Image:
    return Image.open(
        io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_path=str(app / 'icon/icon.svg'), width=size, height=size)))
    )


sizes = [256, 128, 64, 48, 40, 32, 24, 20, 16]
images = [render(size) for size in sizes]  # each drawn at its size, not scaled down
images[0].save(app / 'windows/runner/resources/app_icon.ico', sizes=[(s, s) for s in sizes], append_images=images[1:])
images[0].save(app / 'linux/share/icons/hicolor/256x256/apps/com.playeriv65.rife_kit.png')
extension = app.parent / 'web/extension/icons'
extension.mkdir(exist_ok=True)
for size in 16, 32, 48, 128:
    render(size).save(extension / f'{size}.png')
# Android cuts the edges off as it likes: the drawing is in the middle two thirds, on the colour of its own edge
for density, scale in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}.items():
    folder = app / f'android/app/src/main/res/mipmap-{density}'
    folder.mkdir(parents=True, exist_ok=True)
    render(round(48 * scale)).save(folder / 'ic_launcher.png')
    whole = Image.new('RGBA', (round(108 * scale),) * 2)
    inner = render(round(72 * scale))
    whole.paste(inner, (round(18 * scale),) * 2)
    whole.save(folder / 'ic_launcher_foreground.png')
