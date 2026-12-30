#!/bin/bash
# The checks of the workflows, one place for GitHub and for a computer of one's own: tools/ci.sh build [target ...] | test | engine | arm | windows | playback | lint | panel | page | web | browser | site
# RIFE_JOBS: processes at a time. RIFE_BUILD: the build folder, which the tests read too. The caller brings the tools, as the workflows do.
set -euo pipefail
cd "$(dirname "$0")/.."
jobs=${RIFE_JOBS:-4} build=${RIFE_BUILD:-build}

configure() {
  cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DRIFE_TESTS=ON -DRIFE_BENCH=ON -DRIFE_OPPONENTS=ON -DRIFE_VAPOURSYNTH=ON \
    -DRIFE_VAPOURSYNTH_INCLUDE="$(uv run vapoursynth get-include | tr '\\' '/')" "$@"
}

case ${1:?part} in
  build)
    configure
    cmake --build "$build" --config Release --parallel "$jobs" ${2:+--target "${@:2}"}
    ;;
  test)
    uv run pytest -q -ra -n "$jobs" -m "not engine and not playback and not screen" --durations=12
    ;;
  engine) # every kernel set and size: on a GPU (RIFE_GPU), or on Mesa's Vulkan for the CPU with many processors. Not on GitHub
    LP_NUM_THREADS=${LP_NUM_THREADS:-1} OMP_NUM_THREADS=1 uv run pytest -q -ra -n "$jobs" -m engine --durations=12
    ;;
  arm) # Linux on ARM: the network on the processor, and a few pictures on Mesa's Vulkan. On GitHub too, as nobody has such a computer at hand
    LP_NUM_THREADS=1 OMP_NUM_THREADS=1 uv run pytest -q -ra -n "$jobs" -m engine --durations=6 tests/test_engine.py \
      -k "cpu or (16 and (every_case or planes_of_a_video) and not fp32 and not rows and not columns)"
    ;;
  windows) # the engine, the program and the plugin for Windows, compiled with zig on Linux: what MSVC would refuse shows here mostly
    cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$PWD/cmake/zig.cmake" -DRIFE_TARGET=x86_64-windows-gnu -DRIFE_TESTS=ON \
      -DRIFE_BENCH=ON -DRIFE_OPPONENTS=ON -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE="$(uv run vapoursynth get-include)" -DRIFE_CUDA=ON
    cmake --build "$build" --parallel "$jobs"
    ;;
  playback) # real time: nothing else should keep the processors busy
    uv run pytest -q -ra -n "$jobs" --durations=6 tests/test_films.py
    uv run pytest -q -ra --durations=6 tests/test_mpv.py tests/test_sync.py # need the time to themselves
    ;;
  lint)
    uv run ruff check .
    uv run ruff format --check .
    uvx clang-format==20.1.8 --dry-run --Werror $(git ls-files '*.c' '*.cpp' '*.h')
    configure -DRIFE_CUDA=ON -DRIFE_NVCC=nvcc # which is not run
    # Every file once, not once for each library that it is part of: with the most definitions
    uv run python - "$build/compile_commands.json" <<'END'
import json, sys
once = {}
for command in sorted(json.load(open(sys.argv[1])), key=lambda c: c['command'].count(' -D')):
    once[command['file']] = command
json.dump(list(once.values()), open(sys.argv[1], 'w'))
END
    # these need the SDKs of Android, of Windows and of a Snapdragon's DSP, Emscripten, and a processor of ARM
    git ls-files 'src/*.cpp' 'cli/*.cpp' 'vapoursynth/*.cpp' 'tests/*.cpp' 'bench/*.cpp' |
      grep -vE 'bench/app/|bench/lab/|hexagon/(hexagon|network).cpp|vulkan/(android|direct3d).cpp|bench/screen/|bench/(buffers|direct3d).cpp|engine/webgpu/|cpu/neon.cpp' |
      xargs -P "$jobs" -n 1 uvx clang-tidy==23.1.8 -p "$build" --quiet
    ;;
  panel) # Linux: needs Flutter, GTK 3 and xvfb. RIFE_REPORTS_ADDRESS: where RIFE Kit sends reports (docs/release.md); without it, it sends none
    cd app
    flutter pub get
    dart format --output=none --set-exit-if-changed lib/src lib/*.dart test integration_test
    flutter analyze --fatal-infos
    flutter test
    xvfb-run -a flutter test integration_test -d linux
    flutter build linux --release --dart-define=REPORTS="${RIFE_REPORTS_ADDRESS:-}"
    ;;
  page) # RIFE Kit as a web page, without the engine: Flutter and Chrome
    cd app
    flutter pub get
    flutter test --platform chrome test/web
    flutter build web --release --wasm --no-web-resources-cdn
    ;;
  web) # needs Node 22 and what web/README.md names; the tests of the network are part of `engine`
    cd web
    npm ci
    npx prettier --check .
    npm run build
    npm run package
    npm test
    node webview/build.mjs "$(mktemp -d)"
    ;;
  browser) # what every engine computes, in Chrome (RIFE_CHROME) on the processor, after `web`
    uv run pytest -q -ra -m engine --durations=6 tests/test_web.py -k every_case
    ;;
  site) # the product page, with packages that are empty; Node 22.23 or later. All of the site: site/build.mjs
    files=$(mktemp -d) && mkdir "$files/kit-v0.0.0"
    for end in setup.exe portable.zip; do echo > "$files/kit-v0.0.0/RIFE-Kit-0.0.0-windows-x64-$end"; done
    cd site
    npm ci
    npm run check
    RIFE_FILES=$files npm run build
    RIFE_FILES=$(mktemp -d) npm run build # as before the first release of RIFE Kit
    ;;
  *)
    echo "ci.sh: no part $1" >&2
    exit 2
    ;;
esac
