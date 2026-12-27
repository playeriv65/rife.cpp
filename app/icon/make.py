# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow", "resvg-py"]
# ///
"""Makes the icons of Windows, Linux, macOS, Android and the browser extension from icon.svg: uv run icon/make.py"""

import io
from pathlib import Path

import resvg_py
from PIL import Image

app = Path(__file__).resolve().parent.parent


drawing = (app / 'icon/icon.svg').read_text()
# The button of the browser extension on a page without new frames: both greys are seen on a light and on a dark toolbar
grey = drawing.replace('#77858F', '#9C9C9C').replace('#2B74F0', '#757575')


def render(size: int, svg: str = drawing) -> Image.Image:
    return Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=svg, width=size, height=size))))


sizes = [256, 128, 64, 48, 40, 32, 24, 20, 16]
images = [render(size) for size in sizes]  # each drawn at its size, not scaled down
images[0].save(app / 'windows/runner/resources/app_icon.ico', sizes=[(s, s) for s in sizes], append_images=images[1:])
images[0].save(app / 'linux/share/icons/hicolor/256x256/apps/com.playeriv65.rife_kit.png')
extension = app.parent / 'web/extension/icons'
extension.mkdir(exist_ok=True)
for size in 16, 32, 48, 128:
    render(size).save(extension / f'{size}.png')
    render(size, grey).save(extension / f'{size}_off.png')
# Android cuts the edges off as it likes, but keeps a circle of 66 in the middle of 108: a square of 46 fits in
for density, scale in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}.items():
    folder = app / f'android/app/src/main/res/mipmap-{density}'
    folder.mkdir(parents=True, exist_ok=True)
    render(round(48 * scale)).save(folder / 'ic_launcher.png')
    whole = Image.new('RGBA', (round(108 * scale),) * 2)
    inner = render(round(46 * scale))
    whole.paste(inner, (round(31 * scale),) * 2)
    whole.save(folder / 'ic_launcher_foreground.png')
# macOS draws no shape around an icon, but expects one: a plate of 824 in 1024 with round corners, for which the drawing has no room of its own
plate = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><defs><linearGradient id="g" x2="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#ECEFF2"/>
</linearGradient></defs><rect x="100" y="100" width="824" height="824" rx="185" fill="url(#g)"/><svg x="288" y="288" width="448" height="448" {drawing.split('<svg', 1)[1]}</svg>"""
for size in 16, 32, 64, 128, 256, 512, 1024:
    render(size, plate).save(app / f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png')
