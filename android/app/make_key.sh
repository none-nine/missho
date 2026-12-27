#!/bin/bash
# 配る用の署名の鍵を作る（最初に1回だけ）。パスワードは、このターミナルで聞かれたときに自分で決めて入力する。
# この鍵をなくすと、配ったアプリを更新できなくなる。できたファイルとパスワードは、必ず別の場所にも控える。リポジトリには入れない
set -euo pipefail
key="${MISSHO_KEYSTORE:-$HOME/Library/Application Support/MisshoRelease/release.p12}"
if [ -e "$key" ]; then echo "もうあります。上書きしません: $key" >&2; exit 1; fi
mkdir -p "$(dirname "$key")"
chmod 700 "$(dirname "$key")"
"/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool" -genkeypair -storetype PKCS12 -keystore "$key" -alias missho \
    -keyalg RSA -keysize 4096 -validity 10950 -dname "CN=NoneNine"
chmod 600 "$key"
echo "できました: $key"
