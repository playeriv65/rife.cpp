#!/usr/bin/env bash
# bench as an app: build.sh <build directory for the phone> <model.gguf> <clip.bin> <out.apk>. Then
#   adb install out.apk && adb shell am start -n rifecpp.bench/.Bench --es options "--play 24 --seconds 10"
#   adb shell run-as rifecpp.bench cat files/bench.log
# ANDROID_SDK (with platforms/android-36 and build-tools) and JAVA_HOME: .env.example. The key is made for this and kept beside the APK
set -euo pipefail
build=$1 model=$2 clip=$3 out=$(realpath "$4") here=$(cd "$(dirname "$0")" && pwd)
: "${ANDROID_SDK:?}" "${JAVA_HOME:?}"
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
android=$(ls "$ANDROID_SDK"/platforms/*/android.jar | tail -1) tools=$(dirname "$(ls "$ANDROID_SDK"/build-tools/*/aapt2 | tail -1)")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{classes,apk/assets,apk/lib/arm64-v8a}
javac -d "$work/classes" -classpath "$android" "$here/Bench.java"
find "$work/classes" -name '*.class' -exec java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --lib "$android" --min-api 34 --output "$work/apk" {} +
cp "$model" "$work/apk/assets/model.gguf" && cp "$clip" "$work/apk/assets/clip.bin"
cp "$build/librifetest.so" "$build"/librife_dsp_v*.so "$work/apk/lib/arm64-v8a/"
"$tools/aapt2" link -o "$work/app.apk" --manifest "$here/AndroidManifest.xml" -I "$android"
(cd "$work/apk" && zip -qr ../app.apk .)
"$tools/zipalign" -f 4 "$work/app.apk" "$work/aligned.apk"
key=$(dirname "$out")/rifetest.keystore
[ -f "$key" ] || keytool -genkeypair -keystore "$key" -storepass rifetest -alias rifetest -keyalg RSA -validity 10000 -dname CN=rifetest 2> /dev/null
"$tools/apksigner" sign --ks "$key" --ks-pass pass:rifetest --out "$out" "$work/aligned.apk"
