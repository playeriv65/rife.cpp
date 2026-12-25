#!/bin/bash
# RIFE Kit as a web page: build_web.sh <releases> <folder to write> [address of the release page, if it is on another site]
# <releases> has the files of models/models.json, and the demo, in folders named like their releases on GitHub: models-20261223/...
# Writes kit/, the page, and files/, the models with their catalog. A server may give out the folder as it is; site/build.mjs adds the release page.
# RIFE_REPORTS_ADDRESS: where reports go (docs/release.md); without it the page sends none.
# Needs Flutter, uv, and web/dist (web/README.md). The page takes nothing from other sites: no script, no font.
set -euo pipefail
from=$(realpath "$1") out=$(realpath -m "$2") home=${3:-../../}
cd "$(dirname "$0")/.."
[ -f ../web/dist/kit.js ] || { echo "build web/dist first: web/README.md" >&2; exit 1; }

rm -rf "$out" && mkdir -p "$out/files" "$out/kit/new"
python3 - "$from" <<'PY' | while read -r sum file; do
import json, pathlib, sys
demo = pathlib.Path(sys.argv[1]).glob('models-*/tears-of-steel.mp4')
for m in json.load(open('../models/models.json'))['models']:
    print(m['sha256'], m['url'].split('/releases/download/')[1])
for file in demo:
    print('-', file.relative_to(sys.argv[1]))
PY
  [ "$sum" = - ] || echo "$sum  $from/$file" | sha256sum --check --quiet
  install -Dm644 "$from/$file" "$out/files/$file"
done
cp ../models/models.json "$out/files/"

to=$out/kit/new
flutter build web --release --wasm --no-web-resources-cdn --dart-define=REPORTS="${RIFE_REPORTS_ADDRESS:-}"
cp -r build/web/. "$to" && rm -f "$to/.last_build_id" "$to/flutter_service_worker.js"
find "$to/canvaskit" -name '*.symbols' -delete
rm -rf "$to"/canvaskit/{wimp,skwasm_heavy}.* "$to/canvaskit/webparagraph" # Flutter's other ways to draw, which are off

mkdir "$to/engine" && cp ../web/dist/{convert,device,extras,film,kernels,kit,mediabunny,new_rate,opponents,plan,player,rates,rife,screen,sound,store,stretch,timing,tools,work}.js ../web/dist/{plan.wasm,mediabunny-LICENSE.txt} "$to/engine/"
cp icon/icon.svg "$to/"
# Flutter draws letters itself. Those of the texts of the app are in one small font, which is there before the first text (lib/start_web.dart)
kept=build/web-fonts noto=https://raw.githubusercontent.com/notofonts/noto-cjk
mkdir -p "$kept" "$to/fonts"
[ -f "$kept/NotoSansSC.otf" ] || curl -sSf -o "$kept/NotoSansSC.otf" "$noto/Sans2.004/Sans/SubsetOTF/SC/NotoSansSC-Regular.otf"
[ -f "$kept/OFL.txt" ] || curl -sSf -o "$kept/OFL.txt" "$noto/main/Sans/LICENSE"
cat lib/l10n/*.arb ../models/models.json $(find lib/src -name '*.dart') > build/letters.txt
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

# All but index.html lies in a folder named by its content, which browsers may keep for good
hash=$(cd "$to" && find . -type f ! -name index.html -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-12)
sed "s|<link rel=\"home\" href=\"[^\"]*\">|<link rel=\"home\" href=\"$home\">|; s|<head>|<head>\n  <base href=\"$hash/\">|" "$to/index.html" > "$out/kit/index.html"
rm "$to/index.html" && mv "$to" "$out/kit/$hash"
chmod -R a+rX "$out"
du -sh "$out"/*
