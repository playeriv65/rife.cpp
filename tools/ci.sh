#!/bin/bash
# The checks of the workflows, one place for GitHub and for a computer of one's own: tools/ci.sh build [target ...] | test | sanitize | engine | arm | windows | playback | lint | web | browser | site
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
  sanitize) # the tests without a GPU, and the engine on the processor, with AddressSanitizer and UndefinedBehaviorSanitizer; Linux with clang
    dir=$build-sanitize
    runtime=$(clang++ -print-file-name=libclang_rt.asan-x86_64.so)
    flags="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -shared-libasan"
    # libatomic: clang calls it where GCC does without
    build=$dir configure -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_FLAGS_RELEASE="$flags" -DCMAKE_CXX_FLAGS_RELEASE="$flags" \
      -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath,$(dirname "$runtime")" -DCMAKE_CXX_STANDARD_LIBRARIES=-latomic
    cmake --build "$dir" --parallel "$jobs"
    python=$(uv run python -c 'import sys; print(sys.executable)')
    # Python is not built with the sanitizers, so their runtime has to come first, and libstdc++ with it, for the exceptions. It never frees what it has at its end
    export RIFE_BUILD=$dir ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=print_stacktrace=1
    sanitized=(env LD_PRELOAD="$runtime $(clang++ -print-file-name=libstdc++.so.6)" "$python")
    for wrong in past_the_end:heap-buffer-overflow too_large:"signed integer overflow"; do
      if "${sanitized[@]}" -c "import ctypes; ctypes.CDLL('$(realpath "$dir")/librife_core.so').${wrong%:*}(1)" 2> "$dir/wrong.log"; then
        echo "ci.sh: ${wrong%:*} went unnoticed" >&2
        exit 1
      fi
      grep -m1 "${wrong#*:}" "$dir/wrong.log"
    done
    # Not the two files about what is released, which such a build is not, nor the test that reads the names in an object file, among which are the sanitizers'
    "${sanitized[@]}" -m pytest -q -ra -n "$jobs" -m "not engine and not playback and not screen" --durations=12 \
      --ignore=tests/test_release.py --ignore=tests/test_library.py \
      --deselect=tests/test_processor.py::test_nothing_of_the_file_for_one_kind_of_processor_can_be_taken_by_others
    OMP_NUM_THREADS=1 "${sanitized[@]}" -m pytest -q -ra -n "$jobs" -m engine --durations=6 tests/test_engine.py -k cpu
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
    # and the library for Linux, as the release has it: zig's linker knows fewer options
    cmake -S . -B "$build-linux" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$PWD/cmake/zig.cmake" -DRIFE_TARGET=x86_64-linux-gnu.2.28
    cmake --build "$build-linux" --parallel "$jobs" --target librife.so
    ;;
  playback) # real time: nothing else should keep the processors busy
    uv run pytest -q -ra -n "$jobs" --durations=6 tests/test_films.py
    uv run pytest -q -ra --durations=6 tests/test_mpv.py tests/test_sync.py # need the time to themselves
    ;;
  lint)
    uv run ruff check .
    uv run ruff format --check .
    python3 tools/package.py check
    MYPYPATH=python uv run --with mypy==1.19.1 mypy --strict python/rife tests/python_types.py
    uvx clang-format==20.1.8 --dry-run --Werror $(git ls-files '*.c' '*.cpp' '*.h')
    configure -DRIFE_CUDA=ON -DRIFE_NVCC=nvcc # which is not run
    cmake --build "$build" --parallel "$jobs" --target rife_spirv
    uv run python bench/spirv.py "$build/rife_spirv" "$jobs"
    # Every file once, not once for each library that it is part of: with the most definitions
    uv run python - "$build/compile_commands.json" <<'END'
import json, sys
once = {}
for command in sorted(json.load(open(sys.argv[1])), key=lambda c: c['command'].count(' -D')):
    once[command['file']] = command
json.dump(list(once.values()), open(sys.argv[1], 'w'))
END
    # these need the SDKs of Android and of Windows, FastRPC, Emscripten, and a processor of ARM
    git ls-files 'src/*.cpp' 'cli/*.cpp' 'vapoursynth/*.cpp' 'tests/*.cpp' 'bench/*.cpp' |
      grep -vE 'bench/app/|bench/lab/|hexagon/(hexagon|network).cpp|vulkan/(android|direct3d).cpp|bench/screen/|bench/(buffers|direct3d).cpp|engine/webgpu/|cpu/neon.cpp' |
      xargs -P "$jobs" -n 1 uvx clang-tidy==23.1.8 -p "$build" --quiet
    ;;
  web) # needs Node 22 and what web/README.md names; the tests of the network are part of `engine`
    cd web
    npm ci
    npx prettier --check .
    npm run build
    npm run package
    npm test
    ;;
  browser) # what every engine computes, in Chrome (RIFE_CHROME) on the processor, after `web`
    uv run pytest -q -ra -m engine --durations=6 tests/test_web.py -k every_case
    ;;
  site) # the product page, with packages that are empty; Node 22.23 or later. All of the site: site/build.mjs
    files=$(mktemp -d) && mkdir "$files/kit-v0.0.0"
    export RIFE_KIT_NOTES=$files.md
    printf '## What changed\n\nNothing.\n\n---\n\n## 变化\n\n没有。\n' > "$RIFE_KIT_NOTES"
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
