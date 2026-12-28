#!/usr/bin/env bash
# The package for phones that are far away (README.md): build.sh <build directory for the phone> <folder> <out.apk>
# The folder has model.gguf and the clips that cases.txt names; cases.txt, search.txt and prove.txt of this folder go along unless it has its own.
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
find "$work/classes" -name '*.class' -exec java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --lib "$android" --min-api 29 --output "$work/apk" {} +
cp -r "$here"/{*.txt,*.html} "$data"/* "$work/apk/assets/"
for program in bench probe buffers facts rife; do # Android unpacks only names like these
  "${ANDROID_NDK:?}"/toolchains/llvm/prebuilt/*/bin/llvm-strip -o "$work/apk/lib/arm64-v8a/lib$program.so" "$build/$program"
done
"$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android29-clang -shared -fPIC -O2 -Wall -Wextra -s -o "$work/apk/lib/arm64-v8a/libguard.so" "$here/guard.c"
"$tools/aapt2" link -o "$work/app.apk" --manifest "$here/AndroidManifest.xml" -I "$android"
(cd "$work/apk" && zip -qr ../app.apk .)
"$tools/zipalign" -f 4 "$work/app.apk" "$work/aligned.apk"
key=$(dirname "$out")/rifelab.keystore
[ -f "$key" ] || keytool -genkeypair -keystore "$key" -storepass rifelab -alias rifelab -keyalg RSA -validity 10000 -dname CN=rifelab 2> /dev/null
"$tools/apksigner" sign --ks "$key" --ks-pass pass:rifelab --out "$out" "$work/aligned.apk"
