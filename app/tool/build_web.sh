#!/bin/bash
# RIFE Kit as a web page: build_web.sh <folder with the files that models/models.json names, and the demo> <folder to write>
# Needs Flutter, Node, uv, and web/dist (web/README.md). The page takes nothing from other sites: no script, no font, no model.
set -euo pipefail
from=$(realpath "$1") to=$(realpath -m "$2")
cd "$(dirname "$0")/.."
[ -f ../web/dist/kit.js ] || { echo "build web/dist first: web/README.md" >&2; exit 1; }

flutter build web --release --wasm --no-web-resources-cdn
rm -rf "$to" && mkdir -p "$to" && cp -r build/web/. "$to"
find "$to/canvaskit" -name '*.symbols' -delete
rm -rf "$to"/canvaskit/{wimp,skwasm_heavy}.* "$to/canvaskit/webparagraph" # Flutter's other ways to draw, which are off

mkdir "$to/engine" && cp ../web/dist/{kit,player,rife,plan,kernels,rates,device,screen,sound,store,timing}.js ../web/dist/plan.wasm "$to/engine/"
cp icon/icon.svg "$to/"
mkdir "$to/models"
node - "$from" "$to/models" <<'JS'
// The models whose files are there. GitHub lets no page read the files of a release, so they lie beside the page
const { copyFileSync, existsSync, readFileSync, writeFileSync } = require('node:fs');
const { basename, join } = require('node:path');
const [from, to] = process.argv.slice(2);
const list = JSON.parse(readFileSync('../models/models.json'));
list.models = list.models.filter(({ url, size }) => {
  const file = join(from, basename(url));
  if (!existsSync(file)) return false;
  if (readFileSync(file).length !== size) throw new Error(`${file} is not the one of models/models.json`);
  copyFileSync(file, join(to, basename(url)));
  return true;
});
if (!list.models.some(({ tags }) => tags.includes('recommended'))) throw new Error(`no recommended model in ${from}`);
writeFileSync(join(to, 'models.json'), JSON.stringify(list));
JS
if [ -f "$from/tears-of-steel.mp4" ]; then mkdir "$to/demo" && cp "$from/tears-of-steel.mp4" "$to/demo/"; fi

# Flutter draws letters itself. Those of the texts of the app are in one small font, which is there before the first text (lib/start_web.dart)
kept=build/web-fonts noto=https://raw.githubusercontent.com/notofonts/noto-cjk
mkdir -p "$kept" "$to/fonts"
[ -f "$kept/NotoSansSC.otf" ] || curl -sSf -o "$kept/NotoSansSC.otf" "$noto/Sans2.004/Sans/SubsetOTF/SC/NotoSansSC-Regular.otf"
[ -f "$kept/OFL.txt" ] || curl -sSf -o "$kept/OFL.txt" "$noto/main/Sans/LICENSE"
cat lib/l10n/*.arb "$to/models/models.json" $(find lib/src -name '*.dart') > build/letters.txt
uvx --from 'fonttools[woff]==4.60.1' pyftsubset "$kept/NotoSansSC.otf" --text-file=build/letters.txt --layout-features='' \
  --flavor=woff2 --output-file="$to/fonts/texts.woff2"
cp "$kept/OFL.txt" "$to/fonts/"
# Flutter's page has Roboto in one weight only and would thicken it for the others
for weight in Medium Bold; do
  uvx --from 'fonttools[woff]==4.60.1' pyftsubset "$(dirname "$(which flutter)")/cache/artifacts/material_fonts/Roboto-$weight.ttf" \
    --unicodes='U+20-17F,U+370-52F,U+2010-2026,U+2212' --layout-features='kern,tnum' --flavor=woff2 --output-file="$to/fonts/Roboto-$weight.woff2"
done
# For others, in names of files, it asks for pieces of fonts with some 100 letters each
list=$(dirname "$(which flutter)")/cache/flutter_web_sdk/lib/_engine/engine/font_fallback_data.dart
grep -oE "'(notosans(sc|tc|hk|jp|kr|symbols2?|math))/[^']+woff2'" "$list" | tr -d "'" | while read -r font; do
  [ -f "$kept/$font" ] || echo "$font"
done | xargs -r -P 8 -I{} curl -sSf --create-dirs -o "$kept/{}" "https://fonts.gstatic.com/s/{}"
cp -r "$kept"/notosans* "$to/fonts/"
chmod -R a+rX "$to"
du -sh "$to"
