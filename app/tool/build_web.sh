#!/bin/bash
# RIFE Kit as a web page: build_web.sh <releases> <folder to write> [address of the release page, if it is on another site]
# <releases> has the files of models/models.json, and the demo, in folders named like their releases on GitHub: models-20261223/...
# Writes kit/, the page, and files/, the models with their catalog. A server may give out the folder as it is; site/build.mjs adds the release page.
# RIFE_REPORTS_ADDRESS: where reports go (docs/release.md); without it the page sends none.
# Needs web/dist (web/README.md) and what build_page.sh needs.
set -euo pipefail
from=$(realpath "$1") out=$(realpath -m "$2") home=${3:-../../}
cd "$(dirname "$0")/.."
[ -f ../web/dist/kit.js ] || { echo "build web/dist first: web/README.md" >&2; exit 1; }

rm -rf "$out" && mkdir -p "$out/files" "$out/kit"
python3 - "$from" <<'PY' | while read -r sum file; do
import json, pathlib, sys
demo = pathlib.Path(sys.argv[1]).glob('models-*/tears-of-steel*.mp4')
for m in json.load(open('../models/models.json'))['models']:
    print(m['sha256'], m['url'].split('/releases/download/')[1])
for file in demo:
    print('-', file.relative_to(sys.argv[1]))
PY
  [ "$sum" = - ] || echo "$sum  $from/$file" | sha256sum --check --quiet
  install -Dm644 "$from/$file" "$out/files/$file"
done
cp ../models/models.json "$out/files/"

tool/build_page.sh
to=$out/kit/new
cp -r build/page "$to"
mkdir "$to/engine" && cp ../web/dist/{causes,choice,convert,device,drawing,extras,facts,film,gpu,hdr,kernels,kit,log,mediabunny,new_rate,opponents,plan,player,rates,rgb,rife,screen,sharing,sound,speed,store,stretch,timing,tools,wait,work}.js ../web/dist/{plan.wasm,mediabunny-LICENSE.txt} "$to/engine/"

# All but index.html lies in a folder named by its content, which browsers may keep for good
hash=$(cd "$to" && find . -type f ! -name index.html -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-12)
sed "s|<link rel=\"home\" href=\"[^\"]*\">|<link rel=\"home\" href=\"$home\">|; s|<head>|<head>\n  <base href=\"$hash/\">|" "$to/index.html" > "$out/kit/index.html"
rm "$to/index.html" && mv "$to" "$out/kit/$hash"
chmod -R a+rX "$out"
du -sh "$out"/*
