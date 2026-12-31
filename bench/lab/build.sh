#!/usr/bin/env bash
# The package for phones that are far away (README.md): build.sh <build directory for the phone> <folder> <out.apk>
# The folder has model.gguf and the clips that cases.txt names; cases.txt, search.txt and prove.txt of this folder go along unless it has its own.
# For a borrowed phone: build.sh build-phone data soak.apk --soak (RIFE_HEXAGON=ON, model.gguf, hd360.bin and hd720.bin).
# ANDROID_NDK, ANDROID_SDK (with platforms/android-36 and build-tools) and JAVA_HOME: .env.example. The key is made for this and kept beside the APK
set -euo pipefail
build=$1 data=$2 out=$(realpath "$3") here=$(cd "$(dirname "$0")" && pwd)
: "${ANDROID_SDK:?}" "${JAVA_HOME:?}"
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
android=$ANDROID_SDK/platforms/android-36/android.jar tools=$(dirname "$(ls "$ANDROID_SDK"/build-tools/*/aapt2 | tail -1)")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{classes,apk/assets,apk/lib/arm64-v8a}
javac -d "$work/classes" -classpath "$android" "$here"/*.java
find "$work/classes" -name '*.class' -exec java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --lib "$android" --min-api 28 --output "$work/apk" {} +
assets=$work/apk/assets
programs=(bench)
manifest=()
if [[ ${4:-} == --soak ]]; then
  manifest=(--rename-manifest-package rifecpp.soak)
  cp "$data"/{model.gguf,hd360.bin,hd720.bin} "$assets/"
  cp "$build"/librife_dsp_v*.so "$work/apk/lib/arm64-v8a/"
  {
    for level in 360-4 720-4 720-5; do
      echo "gpu_$level | 145 | 0 | | bench model.gguf hd${level%-*}.bin --plain --gpu-only --level $level --soak 120"
    done
    echo "dsp_360-4 | 145 | 0 | | bench model.gguf hd360.bin --plain --level 360-4 --soak 120"
    for n in {01..60}; do
      echo "start_$n | 5 | 0 | | bench model.gguf hd360.bin --plain --gpu-only --level 360-4 --soak -10"
    done
  } > "$assets/cases.txt"
else
  programs+=(probe buffers facts rife)
  cp -r "$here"/{*.txt,*.html} "$data"/* "$assets/"
fi
for program in "${programs[@]}"; do # Android unpacks only names like these
  "${ANDROID_NDK:?}"/toolchains/llvm/prebuilt/*/bin/llvm-strip -o "$work/apk/lib/arm64-v8a/lib$program.so" "$build/$program"
done
"$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android28-clang -shared -fPIC -O2 -Wall -Wextra -s -o "$work/apk/lib/arm64-v8a/libguard.so" "$here/guard.c"
"$tools/aapt2" link -o "$work/app.apk" --manifest "$here/AndroidManifest.xml" "${manifest[@]}" -I "$android"
(cd "$work/apk" && zip -qr ../app.apk .)
"$tools/zipalign" -f 4 "$work/app.apk" "$work/aligned.apk"
key=$(dirname "$out")/rifelab.keystore
[ -f "$key" ] || keytool -genkeypair -keystore "$key" -storepass rifelab -alias rifelab -keyalg RSA -validity 10000 -dname CN=rifelab 2> /dev/null
"$tools/apksigner" sign --ks "$key" --ks-pass pass:rifelab --out "$out" "$work/aligned.apk"
