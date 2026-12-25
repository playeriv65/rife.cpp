#!/bin/bash
# RIFE Kit as a web page without the engine: build_page.sh writes build/page, for build_web.sh and web/extension/build.mjs.
# RIFE_REPORTS_ADDRESS: where reports go (docs/release.md); without it the page sends none.
# Needs Flutter and uv. The page takes nothing from other sites: no script, no font.
set -euo pipefail
cd "$(dirname "$0")/.."

to=$PWD/build/page
rm -rf "$to"
flutter build web --release --wasm --no-web-resources-cdn --dart-define=REPORTS="${RIFE_REPORTS_ADDRESS:-}"
cp -r build/web "$to" && rm -f "$to/.last_build_id" "$to/flutter_service_worker.js"
find "$to/canvaskit" -name '*.symbols' -delete
rm -rf "$to"/canvaskit/{wimp,skwasm_heavy}.* "$to/canvaskit/webparagraph" # Flutter's other ways to draw, which are off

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
