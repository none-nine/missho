#!/bin/bash
# アプリ（Missho:A）を組み立てる。Android Studio に入っている道具と ../lib/ の部品だけを使い、何もダウンロードしない。
#   ./build.sh          組み立てるだけ
#   ./build.sh install  組み立てて、USB でつないだスマホに入れる
#   ./build.sh test     「いつ試すか」の決まり（Pace.kt）の試験。スマホは要らない
#   ./build.sh release  配る用（build/release/missho-版.apk）。make_key.sh で作った鍵で署名し、パスワードをその場で聞く
#   ./build.sh debug    仮想スマホの試験用（build/debug/missho.apk。設定の中身を外から読めるので、実機に入れない）
set -euo pipefail
cd "$(dirname "$0")"
studio="/Applications/Android Studio.app/Contents"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
tools="$sdk/build-tools/35.0.0"
platform="$sdk/platforms/android-35/android.jar"
kotlin="$studio/plugins/Kotlin/kotlinc"
zxing=../lib/zxing-core-3.5.3.jar # QR コードを読む部品
export JAVA_HOME="$studio/jbr/Contents/Home"
export PATH="$JAVA_HOME/bin:$PATH"
if [ "${1:-}" = test ]; then
    mkdir -p build/test
    bash "$kotlin/bin/kotlinc" -no-jdk -jvm-target 17 -classpath "$platform" -d build/test/test.jar src/Pace.kt test/PaceTest.kt
    exec java -cp "build/test/test.jar:$kotlin/lib/kotlin-stdlib.jar" io.github.none_nine.missho.PaceTestKt
fi
out=build; debug=()
key="${MISSHO_KEYSTORE:-$HOME/Library/Application Support/MisshoRelease/release.p12}"
if [ "${1:-}" = release ]; then
    if [ ! -f "$key" ]; then echo "先に ./android/app/make_key.sh で、署名の鍵を作ってください" >&2; exit 1; fi
    out=build/release
fi
if [ "${1:-}" = debug ]; then out=build/debug; debug=(--debug-mode); fi
mkdir -p "$out/dex" "$out/names"

"$tools/aapt2" compile --dir res -o $out/res.zip
"$tools/aapt2" link ${debug[@]+"${debug[@]}"} -o $out/base.apk -I "$platform" -A assets --java $out/names --manifest AndroidManifest.xml $out/res.zip
javac -nowarn --release 17 -d $out/names $out/names/io/github/none_nine/missho/R.java # 言語ファイルや絵の名札
bash "$kotlin/bin/kotlinc" -no-jdk -jvm-target 17 -classpath "$platform:$zxing:$out/names" -d $out/classes.jar src/*.kt
# Kotlin が d8 より新しいので、メタデータ（リフレクション用の情報）の警告が大量に出る。動きには関係しない
if ! "$tools/d8" --min-api 33 --lib "$platform" --output $out/dex \
    $out/classes.jar $out/names/io/github/none_nine/missho/*.class "$zxing" "$kotlin/lib/kotlin-stdlib.jar" > $out/d8.log 2>&1; then
    cat $out/d8.log; exit 1
fi
(cd $out/dex && zip -q ../base.apk classes*.dex)
"$tools/zipalign" -f 4 $out/base.apk $out/missho.apk
if [ "${1:-}" = release ]; then
    version="$(sed -n 's/.*android:versionName="\(.*\)".*/\1/p' AndroidManifest.xml)"
    "$tools/apksigner" sign --ks "$key" --ks-key-alias missho --v4-signing-enabled false --out "$out/missho-$version.apk" $out/missho.apk
    rm $out/missho.apk # 署名していないもの
    "$tools/apksigner" verify --print-certs "$out/missho-$version.apk" | grep -E 'DN|SHA-256'
    echo "できました: android/app/$out/missho-$version.apk"
    (cd $out && shasum -a 256 "missho-$version.apk")
    exit
fi
# 開発用の鍵（Android Studio が作る、パスワードが公開されている既定のもの）
"$tools/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android $out/missho.apk
"$tools/apksigner" verify $out/missho.apk
echo "できました: android/app/$out/missho.apk"
if [ "${1:-}" = install ]; then "$sdk/platform-tools/adb" install -r $out/missho.apk; fi
